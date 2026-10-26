# ADR-0050: tuple-target `{% set a, b = ... %}`

## Status
Accepted (2026-10-26).

## Context
Of the remaining gap-inventory items (extended string escapes,
tuple-target `set`, plain `{% print %}`, `lipsum()`), tuple-target
`set` was picked as highest-value: it mirrors `{% for a, b in ... %}`
tuple unpacking (ADR-0019), which Ginger already supports, so its
absence on `set` was an inconsistency users would actually hit.
Ground-truthed against a real `jinja2 3.1.6` install (`E:\Python`).

## Decision

### Grammar: one or more comma-separated bare names before `=`
`TGingerTplSet.VarName: string` became `VarNames: array of string`.
`ParseSet` (`GingerTemplateParser.pas`) now locates the target list's
end via a new `FindTopLevelEquals` helper (depth-aware, like the
existing `FindTopLevelIn`/`FindTopLevelName`, and careful to match only
a bare `=` token, never `==`), then splits it on top-level commas with
the already-existing `SplitTopLevelCommas` (the same helper `ParseFor`
uses for `{% for a, b in ... %}`).

### Evaluation: reuses `{% for %}`'s own unpacking helper
`BindForLoopTargets` (`GingerRender.pas`) was already shared by a
`{% for %}`'s per-item binding and its ADR-0032 inline-`if` filter
pass; it now backs tuple-target `set` too. Its error message changed
from "cannot unpack this loop item into N names" to "cannot unpack
this value into N names" -- still accurate for a `for` loop's item,
and now also accurate for a `set` statement's right-hand side. No test
pinned the old wording.

### Three deliberate, documented gaps (not implemented)
Ground-truthing turned up real Jinja behavior broader than what this
ADR closes. Each is left as an accepted gap rather than chased down,
consistent with the project's existing "document gaps, don't hide
them" convention:

1. **Block-form tuple targets.** Real Jinja actually accepts
   `{% set a, b %}XY{% endset %}` and unpacks the *rendered body text*
   character-by-character (`'X'`, `'Y'`) the same way a string RHS
   unpacks on the inline form. Ginger's parser raises instead
   (`'tuple-unpacking is not supported for block-form "set"...'`) --
   implementing this would mean the block form's result (today always
   a single string bound to one name) needs the same post-render
   unpacking as any other RHS, which is a bigger change than this ADR's
   scope.
2. **A namespace-attribute target combined with a tuple target.** Real
   Jinja accepts `{% set ns.x, b = 1, 2 %}` (each target in the list
   can independently be a dotted path). Ginger's `TGingerTplSet` has a
   single `AttrName` field for the whole node, not one per target, so
   this combination is rejected at parse time with a clear error
   rather than silently mishandled.
3. **String and dict right-hand sides.** Ground-truthed:
   `{% set a, b = "xy" %}` renders `'x-y'` (character-by-character) and
   `{% set a, b = {"x": 1, "y": 2} %}` renders `'x-y'` (dict keys, in
   insertion order) upstream. `BindForLoopTargets` only accepts
   `gvList`, so both raise in Ginger instead. This is not a new gap --
   `{% for a, b in "xy" %}` already has the identical limitation, since
   it is the same shared helper -- so this ADR does not introduce an
   inconsistency, just inherits an existing one. Fixing it would mean
   teaching `BindForLoopTargets` the same string/dict coercion
   `GingerIterableToItems` (`GingerRender.pas`) already has for a
   `{% for %}`'s own iterable, which touches `for`'s behavior too and
   needs its own ground-truthing pass -- left for a future ADR if it
   turns out to matter in practice.

## Verification
Ground-truthed per behavior: tuple literal and list-literal RHS
unpacking, too-many/too-few-values errors, a plain int RHS raising,
block-form tuple rejection, namespace-attr-plus-tuple rejection,
string RHS and dict RHS unpacking (gaps 1 and 3 above). 8 new tests: 3
parser (ToSExpr shape for the 2-name case, the two rejection cases)
and 5 render (two successful-unpack cases, two unpack-arity-mismatch
cases, one non-iterable-RHS case) -- the render tests narrowly catch
`EGingerEvalError`, not `Exception`, so a parser regression that
wrongly rejected these templates at parse time would surface as a test
error rather than a silent pass. One dense-template entry
(`{% set p, q = 1, 2 %}`) added to the existing
`TestEveryPrefixOfADenseTemplateParsesOrRaisesCleanly` heaptrc sweep.

Full suite: 599 tests, 0 unfreed memory blocks.

## Consequences
- `{% set a, b, ... = expr %}` now works for a tuple/list-literal or
  any other expression evaluating to a `gvList` of matching length.
- `{% for %}`'s own error message for an unpacking mismatch changed
  wording (see above) -- cosmetic, not behavioral.
- Still open, out of scope for this ADR (see the three gaps above):
  block-form tuple targets, namespace-attr-plus-tuple targets, and
  string/dict RHS unpacking for both `set` and `for`.
- Remaining open items from the earlier gap inventory, minus this one:
  extended string escapes (`\xHH`/`\uXXXX`), plain `{% print %}`
  (low-value, `{{ }}` already covers it), and `lipsum()` (backlogged
  indefinitely, non-deterministic).
