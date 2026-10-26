# ADR-0045: filters-parity group D (select/reject, map's filter-name mode)

## Status
Accepted (2026-10-26).

## Context
Group D closes the two items ADR-0044 deliberately deferred: plain
`select`/`reject` (test-by-name on the item itself, no attribute
lookup) and `map`'s filter-name mode (`|map('upper')`, as opposed to
`map(attribute=...)`, which ADR-0044 already implemented). Both need
the same "look an existing registered callable up by name and invoke
it" capability, which is why they were grouped together rather than
with `selectattr`/`rejectattr` in group C.

Ground-truthed against `jinja2 3.1.6` (`E:\Python`): `sync_do_select`/
`sync_do_reject`/`select_or_reject`/`prepare_select_or_reject`
(`lookup_attr=False` branch -- same shared helper group C's
`selectattr`/`rejectattr` already used the `lookup_attr=True` branch
of), `prepare_map`'s filter-name branch, and
`environment.call_filter`/`_filter_test_common`'s eval-ctx-first
dispatch order.

## Decision

### `select`/`reject` reuse `selectattr`/`rejectattr`'s shape, minus the attribute lookup
New `SelectOrReject` (`GingerFilters.pas`) is structurally identical to
group C's `SelectOrRejectAttr`, just without an attribute path:
`args[0]` (optional) is a registered test name, `args[1..]` that
test's own positional args, no test given falls back to the item's own
truthiness. Same accepted gaps as `selectattr`/`rejectattr`: `kwargs`
to the test raises explicitly (`TGingerTestFunc` takes no keywords),
and a falsy/`Undefined` value renders empty rather than raising
(`if value:` guards upstream's whole generator) while a genuinely
wrong-`Kind` truthy value still raises.

### `map`'s filter-name mode needed a new shared dispatcher, and widened `map`'s own signature
Calling an arbitrary filter by name (`|map('replace', 'a', 'b')`) has
to reach **either** registry -- a plain filter or an eval-ctx filter
like `replace`/`join`/`upper`/`lower` that needs `Autoescape`/`Locale`/
`TitlecaseWords` to behave correctly. New
`GingerDispatchFilterByName` tries the eval-ctx registry first, then
the plain one, matching `GingerEval.pas`'s own `TGingerFilter` AST-node
dispatch order exactly (`GingerLookupEvalCtxFilter` before
`GingerLookupFilter`) -- and, by extension, `environment.call_filter`'s
own eval-ctx-preferred dispatch. Since `FilterMap` itself now needs to
*supply* those three values to reach an eval-ctx filter, `map` moved
from the plain filter registry to the eval-ctx one
(`GingerRegisterEvalCtxFilter`, widening `FilterMap`'s own signature
to `TGingerEvalCtxFilterFunc`) -- a breaking signature change accepted
outright, same reasoning ADR-0022/0027/0031 already used for `join`/
`upper`/`lower`/`title` (Ginger is unpublished, pre-1.0). The
attribute-mode branch (added in ADR-0044) ignores all three new
parameters; only the filter-name branch uses them.

### Discriminator and falsy-check ordering, re-verified for the widened `map`
Two behaviors from ADR-0044's `map(attribute=)` write-up still had to
hold exactly once a second mode was added to the same function:
`Length(Args) = 0` (no positional argument at all, even with
`attribute` given by keyword) still routes to attribute mode, any
positional argument routes to filter-name mode -- unchanged from
ADR-0044, re-verified here since filter-name mode's own argument
(`Args[0]`, the filter name) is exactly the thing that discriminator
must not misread as an attribute path. The "`if value:`" falsy/
`Undefined` guard was **moved to run before any argument validation at
all** -- ground-truthed that `sync_do_map` checks `if value:` first
and only calls `prepare_map` (which raises for a missing filter name or
missing `attribute`) *inside* that guard, so `[]|map()` with no
arguments at all renders an empty list rather than raising "map
requires a filter name" the way `["x"]|map()` would. ADR-0044's first
draft validated arguments before checking truthiness; this ADR
corrects that ordering while adding the second mode.

## Verification
Ground-truthed per filter against a real Jinja render: `select`/
`reject` (a named test, no test / truthiness, a test's own argument,
empty/`Undefined` input), `map` filter-name mode (`"upper"` with no
extra args, `"trim"` -- confirming it dispatches to a *plain* filter
correctly even though `map` itself is now an eval-ctx filter). 7 new
tests in `TestGingerEval.pas` (`TestFilterSelectWithTest`,
`TestFilterRejectWithTest`, `TestFilterSelectNoTestUsesTruthiness`,
`TestFilterSelectRejectOnEmptyOrUndefinedIsEmpty`,
`TestFilterSelectWithTestArgument`, `TestFilterMapWithFilterName`,
`TestFilterMapWithFilterNameAndArgument`).

Full suite: 529 tests, 0 unfreed memory blocks.

## Consequences
- The filters-parity sweep (ADR-0042-0045) is now complete through
  groups A-D: all of `sum`/`min`/`max`/`unique`/`sort`/`dictsort`/
  `items`/`batch`/`slice`/`random`/`attr`/`map`/`select`/`reject`/
  `selectattr`/`rejectattr`/`groupby`, plus the group-A string/number
  filters. Remaining: group E (`round`/`format`/`tojson`/`urlencode`/
  `xmlattr`/`striptags`), group F (`wordwrap`/`urlize`/`pprint`).
- `GingerDispatchFilterByName` is now shared infrastructure for
  anything else that needs to call a filter by name dynamically (none
  currently planned, but `map` won't be the last place this pattern is
  useful if group E/F ever need it).
- `map` is a breaking-signature eval-ctx filter now, like `join`/
  `upper`/`lower`/`title` before it -- any external code calling
  `FilterMap` directly (none exists yet, pre-1.0/unpublished) would
  need updating.
