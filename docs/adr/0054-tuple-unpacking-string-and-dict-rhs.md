# ADR-0054: string/dict RHS unpacking for tuple-target `set`/`for`

## Status
Accepted (2026-10-29).

## Context
ADR-0050's own gap inventory left three items open; this closes the
third: `{% set a, b = "xy" %}`/`{% set a, b = {"x":1,"y":2} %}` raised
in Ginger instead of unpacking, because `BindForLoopTargets`
(`GingerRender.pas`, shared by tuple-target `set` and every `{% for %}`
per-item binding) only ever accepted a `gvList`. Ground-truthed against
a real `jinja2 3.1.6` install (`E:\Python`) before touching anything,
since ADR-0050 had flagged this as "inherited, not new" without fully
tracing *why* `{% for a, b in "xy" %}` already raises upstream too --
turned out to be for an unrelated reason (see below), not the same gap.

## Decision

### `BindForLoopTargets` coerces a string/dict RHS, reusing `GingerIterableToItems`
When `Length(VarNames) > 1`, a `gvString` or `gvDict` `Item` is now run
through the existing `GingerIterableToItems` (already used to turn a
`{% for %}` tag's own `Iterable` into one `TGingerValueArray` --
per-Unicode-character for a string, per-key in insertion order for a
dict) before the arity check, instead of only accepting `gvList`
outright. `GingerIterableToItems` moved to just above
`BindForLoopTargets` in the same unit (previously the other way
around), since Pascal requires a function to be declared before its
first call within the same implementation section, and there was no
reason to add a forward declaration for a one-caller move.

Ground-truthed: `{% set a, b = "xy" %}` -> `'x-y'`; `{% set a, b =
{"x":1,"y":2} %}` -> `'x-y'` (keys, not values, in insertion order --
`{"y":1,"x":2}` gives `'y-x'`); a length mismatch either way still
raises, same wording as the existing list-RHS mismatch case.

### `{% for %}`'s "inherited" gap was never actually this gap
Re-ground-truthing `{% for a, b in "xy" %}` and `{% for a, b in
{"x":1,"y":2} %}` turned up that both raise upstream too -- but for a
reason that has nothing to do with string/dict *coercion* of the
`for` tag's own `Iterable`. `for` already iterates a string/dict into
per-character/per-key items (`GingerIterableToItems`, pre-existing,
unchanged); the raise comes from trying to unpack each single-character
item ("x", then "y") into two names, same "not enough values" error a
single-element list item would give. Ground-truthed confirmation:
`{% for a, b in {"xy":1,"ab":2} %}` (multi-character keys) actually
*succeeds* -- `'xy|ab|'` -- because each key is itself a 2-character
string, which the now-fixed `BindForLoopTargets` can unpack into (a,
b). So this ADR's fix does change `for`'s behavior too, just not in
the way ADR-0050 guessed: multi-character dict keys/list-of-strings
items used as a 2-tuple-target's source now unpack correctly, matching
upstream, where before they always raised regardless of key length.

## Verification
Ground-truthed per behavior: 2-way and 3-way string RHS unpacking for
`set`; dict RHS key-order unpacking (both key orders) for `set`;
too-many-characters raising for `set`; `for`'s dict-key-as-2-char-
string unpacking case (`'xy|ab|'`) and its too-many-characters raise
analog; non-iterable RHS (`int`/`bool`/`None`) continuing to raise
(unchanged, already covered by ADR-0050's own
`TestSetTupleTargetOnNonIterableRaises`).

5 new tests in `TestGingerRender.pas`:
`TestSetTupleTargetFromStringRhsUnpacksPerCharacter`,
`TestSetTupleTargetFromDictRhsUnpacksPerKeyInInsertionOrder`,
`TestSetTupleTargetFromStringRhsTooManyCharsRaises`,
`TestForTupleTargetOverDictUnpacksEachMultiCharKey`,
`TestForTupleTargetOverDictWithMismatchedKeyLengthRaises`. All
pre-existing tuple-target tests (list/non-iterable RHS, arity
mismatches, `{% for %}`'s own tuple-unpacking tests) still pass
unchanged.

Full suite: 646 tests, 0 unfreed memory blocks.

## Consequences
- `{% set a, b, ... = <string or dict> %}` now unpacks per-character or
  per-key, matching real Jinja2 exactly, instead of raising.
- `{% for a, b, ... in <iterable of multi-character strings or
  multi-key dicts> %}` now also unpacks each such item correctly,
  where before it always raised regardless of the item's own length --
  a behavior change discovered only by ground-truthing this ADR's
  "for's own analogous case", not something ADR-0050 anticipated.
- This closes the last of ADR-0050's own three documented gaps. The
  other two -- block-form tuple targets (`{% set a, b %}XY{% endset
  %}`) and a namespace-attribute target combined with a tuple target
  (`{% set ns.x, b = 1, 2 %}`) -- remain open, each still requiring a
  larger, separately-scoped change (see ADR-0050's own Consequences).
