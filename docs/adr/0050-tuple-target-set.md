# ADR-0050: tuple-target `{% set a, b = ... %}`

## Status
Accepted (2026-10-26). String/dict RHS unpacking (gap 3 below) closed
2026-10-29; folded into this ADR since it closes a gap this ADR itself
documented, rather than standing as a separate decision (2026-10-30).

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

### Three gaps identified; two still open, one closed same ADR
Ground-truthing turned up real Jinja behavior broader than this ADR
originally closed. Consistent with the project's "document gaps,
don't hide them" convention, all three were documented here; gap 3
was closed the same ADR cycle once its root cause was traced (see
below), gaps 1-2 remain open:

1. **Block-form tuple targets (open).** Real Jinja actually accepts
   `{% set a, b %}XY{% endset %}` and unpacks the *rendered body text*
   character-by-character (`'X'`, `'Y'`) the same way a string RHS
   unpacks on the inline form. Ginger's parser raises instead
   (`'tuple-unpacking is not supported for block-form "set"...'`) --
   implementing this would mean the block form's result (today always
   a single string bound to one name) needs the same post-render
   unpacking as any other RHS, which is a bigger change than this ADR's
   scope.
2. **A namespace-attribute target combined with a tuple target (open).**
   Real Jinja accepts `{% set ns.x, b = 1, 2 %}` (each target in the
   list can independently be a dotted path). Ginger's `TGingerTplSet`
   has a single `AttrName` field for the whole node, not one per
   target, so this combination is rejected at parse time with a clear
   error rather than silently mishandled.
3. **String and dict right-hand sides (closed, same day).**
   Ground-truthed: `{% set a, b = "xy" %}` renders `'x-y'`
   (character-by-character) and `{% set a, b = {"x": 1, "y": 2} %}`
   renders `'x-y'` (dict keys, in insertion order) upstream.
   `BindForLoopTargets` originally only accepted `gvList`, raising in
   Ginger instead. This was first assumed to be "not a new gap" --
   `{% for a, b in "xy" %}` already raised too, via the same shared
   helper -- but re-ground-truthing turned up that `for`'s raise was
   for an unrelated reason (see below), not the same gap, so this was
   closed properly: `BindForLoopTargets` now coerces a `gvString`/
   `gvDict` `Item` through the existing `GingerIterableToItems`
   (already used to turn a `{% for %}` tag's own `Iterable` into one
   `TGingerValueArray` -- per-Unicode-character for a string, per-key
   in insertion order for a dict) before the arity check, instead of
   only accepting `gvList` outright. `GingerIterableToItems` moved to
   just above `BindForLoopTargets` in `GingerRender.pas` (previously
   the other way around), since Pascal requires a function to be
   declared before its first call within the same implementation
   section.

   Re-ground-truthing `{% for a, b in "xy" %}` and `{% for a, b in
   {"x":1,"y":2} %}` turned up that both raise upstream too -- but for
   a reason that has nothing to do with string/dict *coercion* of the
   `for` tag's own `Iterable`. `for` already iterates a string/dict
   into per-character/per-key items (`GingerIterableToItems`,
   pre-existing, unchanged); the raise comes from trying to unpack
   each single-character item ("x", then "y") into two names, same
   "not enough values" error a single-element list item would give.
   Confirmation: `{% for a, b in {"xy":1,"ab":2} %}` (multi-character
   keys) actually *succeeds* -- `'xy|ab|'` -- because each key is
   itself a 2-character string, which the now-fixed
   `BindForLoopTargets` can unpack into (a, b). So this fix changes
   `for`'s behavior too, just not in the way first guessed:
   multi-character dict keys/list-of-strings items used as a
   2-tuple-target's source now unpack correctly, matching upstream,
   where before they always raised regardless of key length.

## Verification
Ground-truthed per behavior: tuple literal and list-literal RHS
unpacking, too-many/too-few-values errors, a plain int RHS raising,
block-form tuple rejection, namespace-attr-plus-tuple rejection,
string RHS and dict RHS unpacking (both key orders), too-many-
characters raising, `for`'s dict-key-as-2-char-string unpacking case
(`'xy|ab|'`) and its too-many-characters raise analog, non-iterable
RHS (`int`/`bool`/`None`) continuing to raise unchanged.

13 new tests total: 3 parser (ToSExpr shape for the 2-name case, the
two rejection cases), 5 render from the original pass (two
successful-unpack cases, two unpack-arity-mismatch cases, one
non-iterable-RHS case), and 5 render for the string/dict RHS fix
(`TestSetTupleTargetFromStringRhsUnpacksPerCharacter`,
`TestSetTupleTargetFromDictRhsUnpacksPerKeyInInsertionOrder`,
`TestSetTupleTargetFromStringRhsTooManyCharsRaises`,
`TestForTupleTargetOverDictUnpacksEachMultiCharKey`,
`TestForTupleTargetOverDictWithMismatchedKeyLengthRaises`) -- the
render tests narrowly catch `EGingerEvalError`, not `Exception`, so a
parser regression that wrongly rejected these templates at parse time
would surface as a test error rather than a silent pass. One
dense-template entry (`{% set p, q = 1, 2 %}`) added to the existing
`TestEveryPrefixOfADenseTemplateParsesOrRaisesCleanly` heaptrc sweep.

Full suite: 646 tests, 0 unfreed memory blocks.

## Consequences
- `{% set a, b, ... = expr %}` now works for a tuple/list-literal or
  any other expression evaluating to a `gvList` of matching length,
  and for a `gvString`/`gvDict` RHS too (per-character/per-key).
- `{% for a, b, ... in <iterable of multi-character strings or
  multi-key dicts> %}` now also unpacks each such item correctly,
  where before it always raised regardless of the item's own length --
  a behavior change discovered only by ground-truthing `for`'s own
  analogous case, not anticipated when this ADR was first written.
- `{% for %}`'s own error message for an unpacking mismatch changed
  wording (see above) -- cosmetic, not behavioral.
- Still open, out of scope for this ADR: block-form tuple targets and
  namespace-attr-plus-tuple targets (gaps 1-2 above).
- Remaining open items from the earlier gap inventory, minus this one:
  extended string escapes (`\xHH`/`\uXXXX`), plain `{% print %}`
  (low-value, `{{ }}` already covers it), and `lipsum()` (backlogged
  indefinitely, non-deterministic).
