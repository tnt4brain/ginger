# ADR-0017: duplicate block names raise at parse time

## Status
Accepted (2026-10-25)

## Context
ADR-0008 decided that two `{% block %}` tags sharing a name within one
template - typically one in each branch of an `{% if %}`/`{% else %}` -
resolve by "first occurrence wins", reasoning that a child template's
control flow is never evaluated when collecting block overrides. That
assumption was never checked against real Jinja, and it was wrong:
Jinja's compiler (`visit_Template` in `jinja2/compiler.py`) walks
`node.find_all(nodes.Block)` - every `Block` node in the tree,
unconditionally - and raises `block 'name' defined twice` the moment
it sees the same name twice, with no exception for names split across
an `if`/`else`.

Letting it slide also masked a real bug once ADR-0014 added
`RegisterOwnBlocks`: that pass runs the same static,
first-occurrence-wins walk over a **rendered** template's own tree
(not just a child's override declarations), to find a block's default
body when nothing overrode it. For a standalone template that never
extends anything, with a duplicate name split across an `if`/`else`,
this meant the *wrong* branch's body could render - whichever text
came first in the source - regardless of which branch the condition
actually selected at runtime. `TestExtendsDuplicateBlockNameInIfElseFirstWins`
only ever exercised the *extends* side of ADR-0008's decision, so it
never caught this.

## Decision
Match upstream exactly: raise a parse-time error, `block 'name'
defined twice`, the moment the same block name is found twice
anywhere in one parsed template's own tree - nested inside
`if`/`for`/`with`/`set`'s block form, or inside another block's own
body, all included, none of it runtime-conditional.

## Implementation
`CheckNoDuplicateBlockNames` in `src/GingerTemplateParser.pas` walks a
freshly-parsed node tree (same traversal shape as the existing
`CollectBlocks`, but read-only - it never mutates `Body` or moves
anything) and raises `EGingerTemplateParseError` on the second
occurrence of any name. Called from two places, both before anything
destructive happens to the tree:
- `GingerParseTemplate`, on the plain (non-`{% extends %}`) parse
  result.
- `TTplParser.ParseExtends`, on `Rest` (the child's own content)
  before `CollectBlocks` moves block bodies out of it.

Each call site frees the tree on the exception path (`CollectBlocks`
and `GingerParseTemplate`'s normal `finally` only cover the success
path), since a parsed-but-rejected tree would otherwise leak.

Because each template file is parsed independently (one
`GingerParseTemplate` call per file, driven by the loader), this check
is naturally per-file: a base and a child template are each free to
use the same block name (that's the entire point of overriding), and
only a *repeat within one file's own source* is rejected.

## Test strategy
`TestDuplicateBlockNameInIfElseRaises` (renamed from
`TestExtendsDuplicateBlockNameInIfElseFirstWins`, which it replaces)
covers both shapes: the child-extends case the old test exercised
(now expected to raise rather than silently pick the `if` branch), and
the standalone, non-extending case that demonstrates the actual bug
`RegisterOwnBlocks` introduced - asserting only that an exception is
raised, since the whole point is that no particular rendered output
would be more "correct" than another here.

## Consequences
A template author gets the same clear, build-time signal Jinja gives
for this mistake, instead of either an arbitrary "first wins" pick
(the old, incorrect assumption) or - for the standalone case - a
rendering that quietly ignored which branch of an `if`/`else` actually
ran. This amends ADR-0008's resolution rule and closes a real
correctness gap in ADR-0014's `RegisterOwnBlocks`.
