# ADR-0043: filters-parity group B (sum/min/max/unique/sort/dictsort/batch/slice/random)

## Status
Accepted (2026-10-26).

## Context
Continuing the filters-parity sweep started in ADR-0042, group B closes
the "sorting/grouping" set of upstream's remaining filters: `sum`,
`min`, `max`, `unique`, `sort`, `dictsort`, `batch`, `slice`, `random`.
`items` is already implemented (`GingerCallDictMethod` in
`GingerEval.pas`, pre-dates this ADR). Groups C-F (attribute access,
select/reject/map, formatting, regex-heavy filters) remain.

Every filter was ground-truthed against a real `jinja2 3.1.6`
(`E:\Python`) `Environment()`, cross-checked against `inspect.getsource`
of `do_sum`/`sync_do_sum`, `do_min`/`do_max`/`_min_or_max`,
`sync_do_unique`, `do_sort`, `do_dictsort`, `do_batch`,
`sync_do_slice`, `do_random` in `jinja2/filters.py`, plus
`make_attrgetter`/`ignore_case` for the shared `case_sensitive`/
`attribute` keyword conventions.

## Decision

### Binder reuse, no new infrastructure
All nine filters go through `GingerBindFilterArgs` (ADR-0042), reusing
it rather than hand-rolling argument scanning. `sort`'s positional
parameter order is `(reverse, case_sensitive, attribute)` -- different
from `min`/`max`/`unique`'s `(case_sensitive, attribute)` and `sum`'s
`(attribute, start)` -- ground-truthed from each `do_*` signature
individually rather than assumed consistent across filters.

### `attribute=` deliberately deferred to group C
`sum`, `min`, `max`, `unique`, and `sort` all accept an `attribute=`
keyword upstream (sort/select by an item's attribute or dict key
instead of the item itself). Group C already plans "shared
attribute-getter infrastructure" for `attr`/`selectattr`/`map`, so
`attribute=` here is not half-implemented: each filter raises
`EGingerEvalError` with an explicit "not yet supported" message if
`attribute` is actually passed, pinned by
`TestFilterSumAttributeNotYetSupportedRaises`.

### `None` is "argument not given", same as `Undefined`
`GingerBindFilterArgs` uses `gvUndefined` as its "this optional
parameter wasn't passed at all" sentinel. But several upstream filters
check `is not None` (`fill_with is not None` in `do_batch`/
`sync_do_slice`; the `attribute`/`case_sensitive` defaults are
likewise `None`-based), meaning an explicitly-passed literal
`none` argument (`{{ list|batch(3, none) }}`) must be treated
identically to not passing it at all. A first-pass implementation only
checked `Bound[I].Kind <> gvUndefined`, which would wrongly treat an
explicit `none` as "fill_with/attribute given". Fixed with a small
shared helper, `GingerArgAbsent(V): Boolean := V.Kind in [gvUndefined,
gvNone]`, used at every `fill_with`/`attribute` check in this group
(`FilterSum`, `MinOrMax`, `FilterUnique`, `FilterSort`, `FilterBatch`,
`FilterSlice`). The *required* arguments (`batch`'s `linecount`,
`slice`'s `slices`) are intentionally left on the plain `= gvUndefined`
check -- Python's call semantics for a required positional argument
don't have a "`None` means absent" exception, so passing an explicit
`none` there should (and does) proceed to `GingerNumAsInt`, which
raises its own clear error for a non-numeric value.

### Divide-by-zero / degenerate-count guards
`FilterSlice`'s `LengthV div Slices` and `FilterBatch`'s `TmpN =
LineCount` flush condition both assumed a positive count. A
`slices=0` or `linecount=0` argument previously either raised a raw
Pascal runtime error (`slice`, inconsistent with this codebase's
convention of an explicit `EGingerEvalError` for divide-by-zero-style
filter errors, e.g. `divisibleby`) or produced a degenerate stream of
empty-list batches (`batch`, silently wrong rather than erroring).
Both now raise `EGingerEvalError` explicitly for a non-positive count,
matching the `divisibleby` precedent.

### Stable sort, strict-inequality tie-breaking
`FilterSort` and `FilterDictSort` share the same stable-insertion-sort
shape: shifting an element past another only on a **strict** `Cmp > 0`
(or `< 0` when reversed) comparison, never `>=`/`<=`. This is what
makes `sort(reverse=true)` keep tied elements in their *original*
relative order rather than mirroring the ascending-sorted result --
ground-truthed against a real render:
`['b', 'A', 'a', 'B']|sort(reverse=true)` (case-insensitive keys) gives
`['b', 'B', 'A', 'a']` -- each case-insensitive-equal group keeps its
own original relative order, not a plain reverse of the ascending sort
(which would give `['B'/'b', 'A'/'a']` grouped the other way). Pinned
by `TestFilterSortReverseKeepsTiesInOriginalOrder`. The new
`GingerCompareForSort` helper (numeric via the existing
`GingerCompareNumeric`, else case-sensitive-or-not string comparison,
else raises) is shared by both filters and reused by neither `min`/
`max`/`unique` (those compare via `GingerCompareForSort` too, for
consistency, except `unique`'s de-dupe key which is string/repr-based,
not a three-way comparison).

`min`/`max` only replace `Best` on a **strict** improvement, preserving
Python's left-to-right first-occurrence-wins-tie semantics; an
empty or non-list input returns `Undefined` (renders empty), not a
raise -- ground-truthed against upstream's own `Undefined`-returning
default behavior on an empty sequence, pinned by
`TestFilterMinMaxOnEmptyListIsUndefined`.

### `dictsort`'s pairs reuse the existing `.items()` representation
Ginger has no tuple kind. `dictsort` returns a list of `(key, value)`
pairs; rather than invent a new pair representation, each pair is a
2-element `GingerList` (`[key, value]`), matching
`GingerCallDictMethod`'s existing `.items()` convention in
`GingerEval.pas`. Sorting is index-based (`Idx: array of Integer`
permutation + a nested `KeyCmp` comparator closing over `By`/
`CaseSensitive`) rather than sorting the pairs directly, to keep the
same stable strict-inequality shift condition as `FilterSort`.

### `Safe` propagation needs no new code
`sort`/`min`/`max`/`unique`/`dictsort` only reorder or select existing
`TGingerValue` records -- each item's `Safe` flag travels with it
automatically, since the whole record (including `Safe`) is
copied/moved, not reconstructed. No filter in this group needed an
explicit Safe-propagation check the way group A's string-mutating
filters did.

## Verification
Ground-truthed per filter against a real Jinja render: `sum` (plain,
with `start=`, `attribute=` deferred-raise), `min`/`max` (plain,
case-insensitive-by-default, empty-list), `unique`
(case-insensitive-by-default, explicit `case_sensitive=true`), `sort`
(ascending case-insensitive, `reverse=true` tie-order), `dictsort`
(`by='key'`/`'value'`, ascending/reverse), `batch` (with and without
`fill_with`), `slice` (with and without `fill_with`), `random` (empty
list -> `Undefined`, non-empty -> a list member). 17 new tests in
`TestGingerEval.pas` (`TestFilterSum`, `TestFilterSumWithStartKeyword`,
`TestFilterSumAttributeNotYetSupportedRaises`, `TestFilterMinMax`,
`TestFilterMinMaxOnEmptyListIsUndefined`,
`TestFilterMinCaseInsensitiveByDefault`,
`TestFilterUniqueCaseInsensitiveByDefault`,
`TestFilterUniqueCaseSensitive`, `TestFilterSortAscendingCaseInsensitive`,
`TestFilterSortReverseKeepsTiesInOriginalOrder`,
`TestFilterDictSortByKeyAscending`, `TestFilterDictSortByValueAscending`,
`TestFilterDictSortByKeyReverse`, `TestFilterBatchWithAndWithoutFill`,
`TestFilterSliceWithAndWithoutFill`, `TestFilterRandomOnEmptyListIsUndefined`,
`TestFilterRandomReturnsAnElementOfTheList`).

Full suite: 508 tests, 0 unfreed memory blocks.

## Consequences
- 9 more of upstream's remaining filters now implemented (`items` was
  already done), leaving groups C-F (`attr`/`selectattr`/`rejectattr`/
  `map(attribute=)`/`groupby`; `select`/`reject`/`map('filtername', ...)`;
  `round`/`format`/`tojson`/`urlencode`/`xmlattr`/`striptags`;
  `wordwrap`/`urlize`/`pprint`).
- `GingerArgAbsent` is now shared infrastructure for any later filter
  whose upstream equivalent checks `is not None` on an optional
  argument -- group C's `attribute=` support on `sum`/`min`/`max`/
  `unique`/`sort` should use it too, not re-derive the same sentinel
  check.
- `attribute=` on `sum`/`min`/`max`/`unique`/`sort` remains an explicit,
  documented gap (raises, not silently ignored) until group C's
  attribute-getter infrastructure lands.
