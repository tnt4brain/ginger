# ADR-0044: filters-parity group C (attribute access: attr/map/selectattr/rejectattr/groupby + attribute= on group B)

## Status
Accepted (2026-10-26).

## Context
Group C closes the "attribute access" set from ADR-0042/0043's roadmap:
`attr`, `map(attribute=)`, `selectattr`, `rejectattr`, `groupby`, plus
the `attribute=` keyword group B (ADR-0043) deliberately deferred on
`sum`/`min`/`max`/`unique`/`sort`. `map('filtername', ...)` (calling a
named filter instead of looking up an attribute) and plain `select`/
`reject` (test-by-name on the item itself, no attribute) remain
deferred to group D, which needs the same by-name filter/test dispatch
either way.

Ground-truthed against `jinja2 3.1.6` (`E:\Python`):
`make_attrgetter`/`make_multi_attrgetter`/`_prepare_attribute_parts`/
`ignore_case` (shared attribute-path machinery), `do_attr`,
`prepare_map`/`sync_do_map`, `prepare_select_or_reject`/
`select_or_reject`/`sync_do_selectattr`/`sync_do_rejectattr`,
`sync_do_groupby`, and `environment.getitem`/`getattr` (the two
different "prefer X, fall back to Y" rules the attribute-path helpers
below are built from).

## Decision

### Two different attribute-lookup primitives, not one
Ground-truthing `environment.getitem` vs. `environment.getattr`
surfaced a real asymmetry this ADR had to get right, not invented:
- **`environment.getitem(obj, part)`** ("prefer item") is what
  `make_attrgetter`/`make_multi_attrgetter` actually call for every
  dotted-path segment used by `map(attribute=)`, `selectattr`/
  `rejectattr`, `groupby`, and group B's `attribute=`. New
  `GingerAttrPathLookup` mirrors it for Ginger's kinds: a purely-numeric
  path segment indexes a `gvList`/`gvString` by position (matching
  `_prepare_attribute_parts` converting digit segments to `int`);
  anything else is a `gvDict` key or `gvNamespace` attribute. No further
  fallback exists for a non-matching `Kind` -- Ginger has no general
  object protocol to fall back *to* the way Python's `getitem` falls
  back to `getattr` for an arbitrary object.
- **`environment.getattr(obj, name)`** ("prefer attribute") is what the
  `attr` filter alone uses -- ground-truthed as a real behavioral
  difference, not a naming accident: `"[1,2]"|attr("0")` renders
  **empty** (`Undefined`) upstream, while `"[1,2]"|map(attribute="0")`
  gives `[1]`/`[2]`-style per-item indexing. New `GingerAttrOnlyLookup`
  only reaches `gvDict`/`gvNamespace` (Ginger's only kinds with real
  attributes), never indexes a list/string by a numeric name. Pinned by
  `TestFilterAttrNeverFallsBackToItemLookup`.
- `GingerApplyAttrPath` walks a dotted path ("`address.city`") one
  segment at a time via `GingerAttrPathLookup`, applying an optional
  `default` substitution exactly once at the end (matching upstream's
  attrgetter closure, which checks only after the whole path resolves,
  never per-segment) -- used by every filter below except `attr`.

### `sort`'s comma-separated multi-attribute shortcut, implemented in full
`do_sort`'s `attribute` parameter accepts a comma-separated list
(`"age,name"`) via `make_multi_attrgetter`, sorting by the first
attribute and breaking ties with the next. Rather than silently drop
this (the way group A documented a few narrower omissions), it's
implemented: `FilterSort` splits `attribute` on `,`, computes one key
array per item, and compares lexicographically
(`GingerCompareForSortMulti`) -- ground-truthed that `sort(attribute=
"age")` on three users with two tied ages keeps their *original*
relative order (stable sort, single key), while `sort(attribute=
"age,name")` on the *same* three users breaks that tie by name instead
(`TestFilterSortWithAttribute` / `TestFilterSortWithMultiAttributeBreaksTies`
pin both, same input list, different output order -- a real
discriminator, not two tests that happen to agree).

### `attribute=` retrofitted onto group B's five filters
`sum`/`min`/`max`/`unique`/`sort` each now resolve `attribute` via
`GingerApplyAttrPath` (or the multi-key variant for `sort`) instead of
raising "not yet supported". None of these five accept a `default`
parameter upstream (confirmed by reading each `do_*`/`_min_or_max`/
`sync_do_unique` signature directly -- only `map`/`groupby` have one),
so none was added here. `ADR-0043`'s own
`TestFilterSumAttributeNotYetSupportedRaises` is replaced by
`TestFilterSumWithAttribute` (the behavior it pinned no longer exists);
a new `TestFilterSumWithAttributeUndefinedMemberRaises` keeps a
regression check on the adjacent "attribute missing on one member"
path, which still raises (through `AddNumeric`, same as summing a
genuine `Undefined`) -- ground-truthed against a real
`UndefinedError` from `sum(iterable, start)` itself, not guessed.

### `map`: attribute mode only, filter-name mode explicitly deferred
`prepare_map` picks attribute-mode only when **no positional argument
was given at all** -- even if `attribute` was also passed by keyword,
any positional argument routes to filter-name mode instead
(`if not args and "attribute" in kwargs`). `FilterMap` uses the same
discriminator (`Length(Args) > 0` immediately raises "not yet
supported" for the filter-name mode, deferred to group D). `default`
(a `None`-by-default keyword, substituted only when the attribute
result is `Undefined`) works the same way group B's new
`GingerArgAbsent`-adjacent "is not None" check does, just inline
(`Bound[1].Kind <> gvNone`) since `map`'s own default genuinely is
`None`, not "absent".

### `selectattr`/`rejectattr`: share one helper, `kwargs` to the test is a documented gap
`SelectOrRejectAttr` (shared by both, a `WantReject: Boolean`
parameter flips the sense) mirrors `prepare_select_or_reject`'s
attribute-lookup branch exactly: `args[0]` is the (dotted) attribute
path, `args[1]` an optional registered test name, `args[2..]` that
test's own positional args; no test given falls back to the attribute
value's truthiness (`func = bool`). Ground-truthed: a falsy/`Undefined`
`value` yields an empty list rather than raising (`if value:` guards
upstream's whole generator), but a genuinely wrong-`Kind` truthy
`value` (not a list) still raises -- Ginger has no general iteration
protocol to fall back to the way Python would. **Documented, accepted
gap, not silently dropped:** `TGingerTestFunc` (this codebase's test
signature, since ADR-0040) takes no keyword arguments at all, so
`selectattr`/`rejectattr` now explicitly raise if any `kwargs` are
passed (upstream threads them through to `call_test`, which no builtin
test actually uses) rather than silently discarding them.

### `groupby`: sort-then-collapse, same pair representation as dictsort
`FilterGroupBy` ports `sync_do_groupby` exactly: sort the list by the
attribute (case-insensitive by default, same `ignore_case`-equivalent
lowering as `sort`/`min`/`max`/`unique`), then collapse consecutive
equal-key runs into `(grouper, items)` pairs -- each pair a 2-element
`GingerList`, the same convention `dictsort`/`.items()` already
established (Ginger has no tuple kind), so `map(attribute="0")` reads
a group's grouper back out of its pair the same way code already
treats a dictsort pair. Case-insensitive mode reports each group's
grouper using the **first member's own, non-lowercased** spelling, not
the lowercased sort key -- ground-truthed: cities `["NY","ca","CA"]`
group the `ca`/`CA` entries together under the key `"ca"` specifically
(Ann's own spelling, the first occurrence), never `"CA"` or a
lowercased `"ca"` sentinel invented for the purpose
(`TestFilterGroupByReportsFirstOccurrenceCase`).

## Verification
Ground-truthed per filter against a real Jinja render: `attr` (dict
key, missing key, and the never-falls-back-to-item-lookup case on a
list), `map(attribute=)` (plain, dotted path, `default=`), `selectattr`/
`rejectattr` (no test / truthiness, a named test with its own arg,
empty/`Undefined` input), `groupby` (case-insensitive grouping +
first-occurrence spelling, reading groupers back via
`map(attribute="0")`), `sort`/`min`/`max`/`unique` with `attribute=`
(including `sort`'s comma-separated multi-attribute tie-break). 18 new
tests in `TestGingerEval.pas`
(`TestFilterAttrOnDictAndNamespace`,
`TestFilterAttrNeverFallsBackToItemLookup`, `TestFilterMapWithAttribute`,
`TestFilterMapWithAttributeDefault`,
`TestFilterSelectAttrNoTestUsesTruthiness`,
`TestFilterRejectAttrNoTestUsesTruthiness`,
`TestFilterSelectAttrWithNamedTest`,
`TestFilterSelectRejectAttrOnEmptyOrUndefinedIsEmpty`,
`TestFilterGroupByReportsFirstOccurrenceCase`,
`TestFilterSortWithAttribute`, `TestFilterSortWithMultiAttributeBreaksTies`,
`TestFilterMinMaxWithAttribute`, `TestFilterUniqueWithAttribute`,
`TestFilterSumWithAttribute`,
`TestFilterSumWithAttributeUndefinedMemberRaises`, plus the renamed/
replaced `TestFilterSumAttributeNotYetSupportedRaises` ->
`TestFilterSumWithAttribute`).

Full suite: 522 tests, 0 unfreed memory blocks.

## Consequences
- `attr`, `map(attribute=)`, `selectattr`, `rejectattr`, `groupby`, and
  `attribute=` on all of group B's `sum`/`min`/`max`/`unique`/`sort`
  (including `sort`'s comma-separated multi-attribute shortcut) are now
  implemented -- leaving groups D (`select`/`reject`,
  `map('filtername', ...)` -- needs by-name filter/test dispatch,
  shared with the `map` filter-name mode this ADR deferred), E
  (`round`/`format`/`tojson`/`urlencode`/`xmlattr`/`striptags`), F
  (`wordwrap`/`urlize`/`pprint`).
- `GingerAttrPathLookup`/`GingerApplyAttrPath` ("prefer item", dotted
  paths) and `GingerAttrOnlyLookup` ("prefer attribute", single-level)
  are now shared infrastructure -- any later filter needing attribute
  access should reuse these, not re-derive the item-vs-attribute
  distinction from scratch.
- `selectattr`/`rejectattr` rejecting `kwargs` to the test (rather than
  silently dropping them) is a documented, accepted gap tied to
  `TGingerTestFunc`'s no-kwargs signature -- revisit only if a future
  built-in test actually needs a keyword argument, which none does
  today.
