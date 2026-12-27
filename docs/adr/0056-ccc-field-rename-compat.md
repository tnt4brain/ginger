# ADR-0056: compile against both names of unicodedata's Canonical Combining Class field

## Status
Accepted (2026-12-27).

## Context
A user trying to build Ginger reported a compile failure on both
Laz/main + FPC 3.2.4 and Laz/main + FPC/main (3.3.1):

```
GingerUtf8.pas(357,41) Error: identifier idents no member "CCC"
```

`IsAboveCombiningMark` (ADR-0027's Lithuanian dotted-I rules) reads
the Canonical Combining Class straight off FPC's own `unicodedata`
unit via `GetProps(...)^.CCC`. FPC's `TUC_Prop` record renamed that
field from `CCC` to `C3` in commit `551f2676` ("short field names",
2022-03-26). That commit landed after FPC 3.2.2 was tagged but
*before* 3.2.4 was tagged, so the two field names split cleanly along
FPC's own version numbering: 3.2.2 and earlier have `CCC`; 3.2.4 and
everything newer (including trunk) have `C3`. There's no third name
to worry about and no evidence of a later re-rename.

No public property wraps the field under either name — `CategoryData`,
`NumericIndex`, `Category`, `WhiteSpace`, `HangulSyllable`,
`UnifiedIdeograph` and `NumericValue` are the only documented
accessors — so there's no version-independent public API to read
combining class from, and no compiler-level test for "does this
record have a field named X" to dispatch on; `{$if declared(...)}`
only tests symbols already in scope at that point, not another
type's field list from outside it.

## Decision
Gate on `FPC_FULLVERSION` directly, at the exact value where the
rename landed: `>= 30204` reads `C3`, else `CCC`. Wrapped in one
`CanonicalCombiningClassOf` helper so `IsAboveCombiningMark` and any
future caller don't each carry the `{$if}`.

## Verification
Rebuilt `src/GingerLib.lpk` and ran the full suite under the
installed FPC 3.2.2 (pre-rename, so it exercises the `CCC` branch):
658 tests, 0 failures, 0 unfreed memory blocks. The `C3` branch
(FPC >= 3.2.4) isn't locally buildable — no such toolchain installed —
so it's unverified by this session; the version boundary itself was
confirmed against FPC's own commit history and the 3.2.4 tag date.

## Consequences
Builds under FPC 3.2.2 through trunk (3.3.1). If FPC ever renames the
field again, this needs a third branch — there's no way to make it
future-proof without a documented public accessor that doesn't exist.
