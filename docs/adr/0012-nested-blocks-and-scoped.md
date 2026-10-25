# ADR-0012: Nested blocks and the `scoped` modifier

## Status
Accepted (2026-10-25)

## Context
Two related gaps were carried over from ADR-0008/0010: a `{% block %}`
nested inside another `{% block %}`'s own body (block-inside-block),
and Jinja's `{% block name scoped %}` syntax, which the parser
currently rejects outright (`ParseBlock`'s "block modifiers like
scoped are not supported yet"). Checking what already works before
writing anything: `RenderBody`'s `TGingerTplBlock` case looks up an
override by name regardless of nesting, so a two-level `{% extends %}`
with a block nested inside another block already renders correctly -
the real gap is `ParseExtends`'s `CollectBlocks`, which explicitly does
not descend into a block's own body, so a *three-level* chain (a
middle template that both `{% extends %}`s something and has a block
nested inside one of its own block bodies) cannot make that nested
block separately overridable - it never gets collected into the middle
template's own `Ext.BlockNames` at all.

## Decisions

1. **`CollectBlocks` now also descends into a `TGingerTplBlock`'s own
   `Body`**, exactly like it already does for `if`/`for`/`with`. A
   nested block is collected under its own name once CollectBlocks
   reaches it, the same first-occurrence-wins rule as every other node
   kind it walks. This is the one behavioral change in this ADR -
   everything else here was already correct and just needed a test to
   confirm it.

2. **`scoped` is accepted and ignored.** Real Jinja's `scoped` modifier
   matters because Jinja blocks normally do *not* see the surrounding
   scope (a `{% for %}` loop variable, say) unless marked `scoped`.
   Ginger made the opposite, simpler choice from the very first block
   ADR (ADR-0007): a Ginger block always sees whatever's in scope at
   its render site - there is no restricted-scope case for `scoped` to
   lift. `ParseBlock` now accepts an optional `scoped` keyword after
   the block name (`{% block name scoped %}`) and does nothing with
   it - a template ported from real Jinja that uses `scoped` for
   portability reasons still parses, and already gets the behavior
   `scoped` asks for, without Ginger needing a second, restricted-scope
   code path to implement and maintain.

3. **Known, deliberate gaps**: a `{% set %}` block form
   (`{% set x %}...{% endset %}`) containing a nested `{% block %}` -
   `CollectBlocks` still does not descend into `TGingerTplSet.Body`,
   matching its pre-existing choice not to look inside `set`'s content
   at all; no use case has come up for it.

4. **Test strategy**: an AST-shape test in
   `tests/TestGingerTemplateParser.pas` for `{% block name scoped %}`
   parsing identically to the unmodified form (confirming "ignored"
   really means ignored, not merely accepted-but-different), and a
   render test in `tests/TestGingerRender.pas` for a three-level
   `{% extends %}` chain where the middle template's block has a
   nested block, overridden from the grandchild.

## Consequences
Block-inside-block now composes correctly with arbitrarily deep
`{% extends %}` chains, and templates written against real Jinja's
`scoped` syntax port to Ginger without modification (with Ginger's
already-permissive scoping applying regardless, a documented deviation
carried over unchanged from ADR-0007).
