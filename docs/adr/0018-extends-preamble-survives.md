# ADR-0018: a child's top-level macro/import/set survives `{% extends %}`

## Status
Accepted (2026-10-25)

## Context
ADR-0007 made `{% extends %}` discard everything in the child
template except `{% block %}` tags - reasoned about, at the time,
purely in terms of text/output nodes that would otherwise produce
stray content once a template extends something. That discard was
too broad: real Jinja templates routinely put a top-level
`{% macro %}`, `{% import %}`/`{% from import %}`, or `{% set %}`
right after `{% extends %}`, and expect those bindings to be visible
for the rest of the render:

- `{% extends "layout.html" %}{% from "forms.html" import field %}`,
  then calling `field(...)` from inside a block override - the
  standard way to share form-widget macros across a child template's
  blocks.
- `{% extends "layout.html" %}{% set active_page = "index" %}` -
  Jinja's own documented "Highlighting Active Menu Items" pattern,
  where the *base* template's own top-level content (not a block)
  reads `active_page`.
- Jinja's own regression test `test_fixed_macro_scoping_bug`: a
  child's own top-level macro, called from that same child's block
  override.

Ginger's `ParseExtends`/`CollectBlocks` discarded all three of these
outright, so none of them worked - a real gap for the Flask-style
templating this project aims to support, where base-layout-plus-
shared-macros is close to the default way templates are organized.

## Decision
A template's own top-level (not nested inside `if`/`for`/`with`)
`{% macro %}`, `{% import %}`, `{% from import %}`, and `{% set %}`
nodes now survive `{% extends %}` as a **preamble**, run against the
live `Ctx` - child-first - before the resolved base template renders.
Everything else a child puts outside a block (plain text, output,
`{% include %}`, and anything nested inside `if`/`for`/`with`) is
still discarded exactly as ADR-0007 decided; this amends that
decision only for the four binding-producing top-level node kinds.

"Child-first" means: when a three-level `a extends b extends c`
chain resolves, `b`'s preamble runs, then (recursing up)
`c`'s preamble runs if `c` also extends something, and so on, each
level's own preamble running before the chain moves one level closer
to the eventual, actually-rendered base template. A name a closer
child binds is therefore visible to everything above it in the
chain - including the base template's own top-level content, which is
what the `active_page` trick needs.

## Implementation
- `TGingerTplExtends` gains a `Preamble: TGingerTplNodeArray` field
  (`src/GingerTemplateAst.pas`), freed in its destructor; `ToSExpr`
  appends `(preamble (...))` only when non-empty, so every existing
  AST-shape test stays unchanged.
- `TplNodesReferenceName`'s `TGingerTplExtends` case also walks
  `Preamble`, for consistency with how it already walks
  `BlockBodies` (a macro defined in a preamble could itself reference
  `varargs`/`kwargs`/`caller`, however unlikely in practice).
- A new, non-recursive `ExtractPreamble` (`src/GingerTemplateParser.pas`)
  moves top-level `TGingerTplMacro`/`TGingerTplImport`/
  `TGingerTplFromImport`/`TGingerTplSet` nodes out of the child's
  parsed body and into `Ext.Preamble`, nilling the moved slots so the
  remaining tree can still be freed safely. Runs in `ParseExtends`
  *before* `CheckNoDuplicateBlockNames` and `CollectBlocks`, which
  both still only ever see block tags and the control-flow wrappers
  around them.
- `ResolveExtendsChain` (`src/GingerRender.pas`) renders
  `Ext.Preamble` against `Ctx` - discarding the returned text, the
  same way `{% import %}` already discards a module's rendered text
  and keeps only its bindings - right after merging that level's
  block overrides and before recursing into the parent template.
- A leading **whitespace-only** text node before `{% extends %}` is
  now also accepted (real Jinja allows this - the tag commonly sits
  on its own source line); only genuinely non-whitespace content
  before it is still a parse error, unchanged from ADR-0007.

## Test strategy
- `TestUpstreamMacroDefinedInChildCallableFromItsOwnBlock`: adapted
  from Jinja's `test_fixed_macro_scoping_bug` - a child's own
  top-level macro, called from a macro the base template defines and
  invokes in its own top-level content.
- `TestFromImportAfterExtendsUsableInsideBlock`: extend, then
  `{% from %} import`, then call the imported macro from inside a
  block override.
- `TestSetAfterExtendsVisibleToBaseTemplate`: the `active_page` trick,
  read by the base template's own top-level content (not a block).
- `TestWhitespaceOnlyTextBeforeExtendsIsAllowed`: a leading newline
  and indentation before `{% extends %}` no longer errors.

## Consequences
The standard "extend a layout, pull in some shared macros, maybe set
a flag the layout itself reads" template organization now works,
closing a gap that mattered more than `loop.*`/tuple-unpacking or
method calls for the stated Flask-style goal. `{% include %}`'d
templates, and anything nested inside `if`/`for`/`with` in a child
that extends something, remain discarded - unlike real Jinja's fully
lexical scoping, Ginger's dynamic-scoping design (ADR-0009) makes
"top-level only" the right boundary for now; broadening it further is
not something any of the motivating cases above require.
