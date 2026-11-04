# ADR-0054: `|items` filter, correcting ADR-0043's conflation with the `.items()` method

## Status
Accepted (2026-11-05).

## Context
A feature-completeness audit (not a bug report) compared Ginger's
registered filter/test names against a real `jinja2==3.1.6`
`Environment().filters`/`.tests()`. All 39 default tests matched
exactly; 54 of 55 default filters matched. The one miss: `|items`.

ADR-0043 (filters-parity group B) explicitly scoped `items` out with
the note "`items` is already implemented (`GingerCallDictMethod` in
`GingerEval.pas`, pre-dates this ADR)". That's wrong: `GingerCallDictMethod`
implements the `.items()` **method** (`d.items()`, dispatched when a
dict has no own key by that name, ADR-0019) — a different thing from
the `|items` **filter** (`d|items`). Real Jinja2 ships both, and they
aren't aliases of each other at the template-syntax level even though
they produce the same result on a plain dict: `|items` also accepts
`Undefined` (returning an empty iterator) where `.items()` would need
a method-dispatch target to exist at all.

Ground-truthed against the installed `jinja2==3.1.6` (`E:\Python`),
`inspect.getsource(jinja2.filters.do_items)`.

## Decision

### `FilterItems` in `GingerFilters.pas`, registered like any other filter
Same pair-of-2-element-lists output shape as `.items()`/`dictsort`
(`[[key, value], ...]`, insertion order) — reuses the existing
convention rather than inventing a new one. Two cases beyond the
plain-dict path, both ground-truthed: a `gvUndefined` subject returns
an empty list (matches `do_items`'s `if isinstance(value, Undefined):
return`, not an error); anything else that isn't a `gvDict` raises
(matches `do_items`'s `TypeError` on a non-mapping), same wording
convention as `dictsort`'s and `xmlattr`'s existing "requires a dict"
message.

## Verification
Ground-truthed: `{"a": 1, "b": 2}|items` → `[['a', 1], ['b', 2]]`;
`undefined_var|items` → `[]`; `5|items` raises `TypeError` upstream,
`EGingerEvalError` here. 3 new tests in `TestGingerEval.pas`. Full
suite: 651 tests, 0 unfreed memory blocks.

## Consequences
- `|items` now exists as a filter, independent of the pre-existing
  `.items()` method — a template written against real Jinja2 using
  either spelling now works identically in Ginger.
- ADR-0043's own text is left unedited (historical record of what was
  believed true at the time, and already in tagged releases); this
  ADR is the correction, not a rewrite of that one.
- No other registered-filter/registered-test name gaps remain: the
  full 55-filter/39-test default sets now match `jinja2==3.1.6`
  exactly.
