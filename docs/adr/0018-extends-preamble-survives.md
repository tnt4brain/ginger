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
- Jinja's own regression tests `test_block_set_with_extends` and
  `test_scopes_and_include`: the block *form* of `{% set %}`, and a
  `{% set %}` after `{% extends %}` being visible to a template the
  base pulls in via `{% include %}`.
- `test_inheritance.py::TestBugFix.test_fixed_macro_scoping_bug`: a
  three-level extends chain with the same macro name defined
  independently at two levels, doubly-nested blocks, and indented
  `{% extends %}` tags - the one upstream case covering all of this
  ADR's moving parts (and both ordering bugs below) at once.

Ginger's `ParseExtends`/`CollectBlocks` discarded all of these
outright, so none of them worked - a real gap for the Flask-style
templating this project aims to support, where base-layout-plus-
shared-macros is close to the default way templates are organized.

## Decision
A template's own top-level (not nested inside `if`/`for`/`with`)
`{% macro %}`, `{% import %}`, `{% from import %}`, and `{% set %}`
(either form) nodes now survive `{% extends %}` as a **preamble**,
run against the live `Ctx` before the resolved base template renders.
Everything else a child puts outside a block (plain text, output,
`{% include %}`, and anything nested inside `if`/`for`/`with`) is
still discarded exactly as ADR-0007 decided; this amends that
decision only for the four binding-producing top-level node kinds.

Preambles run **nearest-wins**, mirroring how a block override is
already resolved: when a three-level `a extends b extends c` chain
resolves, `c`'s own preamble runs first (the recursive call into the
parent happens before anything renders), then `b`'s, with `a`'s - the
actual child - running last, immediately before that resolved base
template's body renders. A name `b` and `a` both bind therefore ends
up as `a`'s value, not `b`'s. This corrects the ADR's first draft,
which ran preambles child-first; that order is backwards, since every
level writes into the same `Ctx` frame and child-first leaves the
*farthest* ancestor's binding standing instead of the nearest
template's (`TestNearestLevelsPreambleBindingWinsOverAnAncestors`
exercises this directly: `mid.txt` and `child.txt` each define their
own `btn()` macro; the child's block must see its own, not mid's).
The `active_page` trick still works under nearest-wins, since every
preamble - nearest included - still finishes before the eventual base
template's body renders.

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
  `TGingerTplFromImport`/`TGingerTplSet` nodes (either set form) out
  of the child's parsed body and into `Ext.Preamble`, nilling the
  moved slots so the remaining tree can still be freed safely. Runs
  in `ParseExtends` *after* `CollectBlocks`, not before - the first
  draft ran it first, which was a real bug: a block-form `{% set %}`
  can itself have a `{% block %}` nested in its own body (e.g.
  `{% set wrapper %}[...{% block inner %}...{% endblock %}...]
  {% endset %}`, ADR-0012/0013's shape), and moving the whole set
  node into the preamble before `CollectBlocks` ever saw it would
  both drop that nested block from the override chain *and* render
  the block's content away during the preamble pass. Running
  `ExtractPreamble` after `CollectBlocks` means any such nested block
  has already been moved out (its slot nilled in place, the
  surrounding set node and its remaining literal content otherwise
  untouched) before the set node itself is moved - safe either way.
- `ResolveExtendsChain` (`src/GingerRender.pas`) *collects* each
  level's `Ext.Preamble` into a flat `Preambles` array - appended
  after the recursive call, so nearest-last ordering holds - but does
  **not** render anything itself. `GingerRenderTemplate` renders the
  whole collected list once, discarding the returned text (same as
  `{% import %}` keeps only a module's bindings), *after*
  `RegisterOwnBlocks` has finished and *before* the resolved
  template's own body renders. Rendering a preamble any earlier (the
  first draft did this inside `ResolveExtendsChain` itself) was a real
  bug: a block-form `{% set %}` with a `{% block %}` nested in its own
  body still has that block *node* sitting in the set's body after
  `CollectBlocks` runs - `CollectBlocks` moves the block's own content
  out and nils the block node's `Body`, but leaves the block node
  itself in place - so rendering that set node as a preamble walks
  straight into `RenderBody`'s ordinary block/`super()` handling,
  against an `Overrides` that is still missing every ancestor further
  up the chain and the base template's own fallback link (which
  `RegisterOwnBlocks` hasn't registered yet at that point). A
  `super()` call reaching the end of that still-incomplete chain would
  raise "no parent block" for an otherwise-valid template.
- `TGingerEnvironment.RenderTemplate` (`src/GingerLoader.pas`) now
  pushes/pops its own render-scoped frame around the whole render -
  this amendment surfaced a latent bug that predates this ADR (see
  ADR-0016's amendment): without a frame scoped to one render, every
  top-level binding, preamble bindings included, landed in `Ctx`'s
  permanent frame 0 and outlived the call.
- A leading **whitespace-only** text node before `{% extends %}` is
  now also accepted (real Jinja allows this - the tag commonly sits
  on its own source line); only genuinely non-whitespace content
  before it is still a parse error, unchanged from ADR-0007.

## Test strategy
- `TestUpstreamFixedMacroScopingBug`: the real
  `test_fixed_macro_scoping_bug` port described above, compared
  word-by-word via a `SplitOnWhitespace` test helper (mirroring the
  upstream assertion's own `.split() == [...]`) since Ginger has no
  `trim_blocks`/`lstrip_blocks` equivalent to match the source
  template's indentation whitespace exactly.
- `TestChildsOwnMacroCallableFromBaseTemplateBody`: a Ginger-specific
  check (not a verbatim upstream port) that a child's own top-level
  macro exists and is callable at all once the base renders, including
  from a macro the base itself defines and invokes in its own
  top-level content.
- `TestUpstreamBlockFormSetSurvivesExtends` /
  `TestUpstreamSetAfterExtendsVisibleToAnIncludedTemplate`: ported
  from `test_regression.py`'s `test_block_set_with_extends` and
  `test_scopes_and_include`.
- `TestFromImportAfterExtendsUsableInsideBlock`: extend, then
  `{% from %} import`, then call the imported macro from inside a
  block override.
- `TestSetAfterExtendsVisibleToBaseTemplate`: the `active_page` trick,
  read by the base template's own top-level content (not a block).
- `TestNearestLevelsPreambleBindingWinsOverAnAncestors`: the
  nearest-wins ordering fix above.
- `TestBlockNestedInsideSetBlockFormOverriddenThroughExtends` (an
  existing ADR-0013 test) gained a `super()` call in its child
  override, which is exactly what the `ExtractPreamble`/`CollectBlocks`
  ordering bug above would have broken.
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
