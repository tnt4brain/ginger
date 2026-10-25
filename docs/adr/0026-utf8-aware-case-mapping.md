# ADR-0026: `upper`/`lower` use codepoint-aware, locale-independent case mapping

## Status
Accepted (2026-10-25). Amended by ADR-0027 (2026-10-25): `Ctx.Locale`
adds explicit, opt-in Turkish/Azeri and Lithuanian exceptions to the
locale-independent default this ADR establishes -- that default
remains what every template gets unless `Ctx.Locale` says otherwise.

## Context
Alongside ADR-0025's indexing/length/iteration gap, `FilterUpper`/
`FilterLower` (`GingerFilters.pas`) called FPC's plain `UpperCase`/
`LowerCase`, which only touch ASCII bytes - `'привет'|upper` left every
Cyrillic byte untouched instead of producing `'ПРИВЕТ'`. Fixing this
needed real Unicode case-mapping *tables*, not just a decode/encode
layer: hand-rolling Unicode's case-mapping data by hand was never a
realistic option, so the question was where to get it from without
reopening ADR-0025's "no new dependency" decision.

**The dependency question resolved itself: FPC's own RTL already ships
it.** `unicodedata` (the `rtl-unicode` package) is part of the Free
Pascal compiler distribution itself, not a Lazarus/LazUtils package -
confirmed by compiling a throwaway test program against it with no
extra search path or package reference needed (`fpc.exe utest.pas`
found and linked it with nothing but a plain `uses unicodedata`). It
exposes `UnicodeToUpper`/`UnicodeToLower(const S: UnicodeString; const
AIgnoreInvalidSequence: Boolean; out Result: UnicodeString): Integer`,
operating on `UnicodeString` (UTF-16), so `GingerUtf8.pas` gained
`Utf8ToUnicodeString`/`UnicodeStringToUtf8` (hand-rolled UTF-8 <->
UTF-16 conversion, surrogate pairs included) purely to bridge into and
out of it - no locale-dependent OS/libc routine is involved at any
point (ruling out, for example, routing through `WideUpperCase`, which
delegates to the platform widestring manager: the Win32 API on Windows,
libc's locale-dependent `towupper` via `cwstring` on Linux, or
ASCII-only if `cwstring` isn't linked - none of which is identical
across both platforms, which this project needs, having a Linux test
box alongside the Windows dev machine).

**What `unicodedata` does and doesn't do**, confirmed with the same
throwaway test program before trusting it:
- Cyrillic (and presumably every other script with simple 1:1 case
  pairs) round-trips correctly: `UnicodeToUpper('б') = 'Б'`,
  `UnicodeToLower('Б') = 'б'`.
- An astral codepoint (outside the Basic Multilingual Plane, a
  surrogate pair in UTF-16) passes through unchanged rather than being
  corrupted - verified with the thumbs-up emoji surrogate pair.
- It does **not** apply Unicode's length-changing `SpecialCasing.txt`
  rules: `'ß'.upper()` stays `'ß'` (real Jinja/Python gives `'SS'`,
  2 codepoints from 1), and `'İ'.lower()` (Turkish dotted capital I,
  U+0130) gives a single `'i'` (real Jinja gives `'i'` plus a
  combining dot above, U+0307 - 2 codepoints). Both confirmed directly
  against the `unicodedata` unit's output, not assumed.
- It does **not** apply Turkish-locale casing either way, which is
  correct - checked because it's the opposite failure mode from the
  previous point and easy to get backwards. Plain ASCII `'i'|upper`
  gives plain `'I'` (not Turkish dotted `'İ'`) and `'I'|lower` gives
  plain `'i'` (not Turkish dotless `'ı'`), and Turkish dotless `'ı'`
  itself uppercases to plain `'I'` - all three confirmed against a
  real Jinja render, where they match exactly (`'i'|upper == 'I'` in
  real Jinja too - Python's `str.upper()` is also locale-independent by
  default). This case needed no ADR-level decision, only a test, since
  Ginger already matches upstream here.

## Decision
`FilterUpper`/`FilterLower` call `GingerUtf8.Utf8UpperCase`/
`Utf8LowerCase` (UTF-8 -> UTF-16 -> `UnicodeToUpper`/`UnicodeToLower`
with `AIgnoreInvalidSequence = True` -> UTF-8) instead of
`SysUtils.UpperCase`/`LowerCase`. The `ß`/`İ`-lower special-casing gap
is accepted as a known, documented deviation from upstream rather than
closed: closing it would mean either hand-maintaining Unicode's
`SpecialCasing.txt` table (a second, much larger piece of Unicode data
beyond simple case mapping, for a handful of characters) or taking on
a dependency bigger than this gap justifies. If a user ever needs exact
upstream-matching behavior for these specific characters, that's a
decision to revisit with its own ADR, not something to retrofit here
quietly.

## Implementation
- `GingerUtf8.pas`: `Utf8ToUnicodeString`/`UnicodeStringToUtf8`
  (hand-rolled, surrogate-pair-aware UTF-8/UTF-16 conversion, used only
  on already-validated runs - see `Utf8MapCase` below); `Utf8UpperCase`/
  `Utf8LowerCase`, thin wrappers around `Utf8MapCase`, which walks the
  input with the same `DecodeOne` ADR-0025's decoder uses, case-maps
  each maximal run of well-formed UTF-8 through
  `UnicodeData.UnicodeToUpper`/`UnicodeToLower`, and copies any invalid
  byte straight through unchanged. This matters specifically here and
  not just for indexing: converting an invalid byte to a codepoint via
  Latin-1 (as an earlier version of this code did, by feeding the whole
  string through `Utf8ToUnicodeString` regardless of validity) and then
  case-mapping *that* can change what the byte means - a lone `$B5`
  decodes as U+00B5 MICRO SIGN under Latin-1, which uppercases to Greek
  U+039C, silently turning one invalid byte into two unrelated valid
  ones. `Utf8MapCase` only ever feeds `Utf8ToUnicodeString` a substring
  `DecodeOne` has already confirmed is well-formed - which in turn
  depends on `DecodeOne` rejecting overlong encodings and encoded
  surrogates, not just checking lead-byte ranges and continuation-byte
  count (see ADR-0025's policy section: an earlier version of
  `DecodeOne` missed this, letting an overlong `<` survive `|e` and
  decode to a real `<` under `|upper`, an autoescape bypass caught in
  review before commit). With that fixed, this can't happen.
- `GingerFilters.pas`: `FilterUpper`/`FilterLower` call the new
  `Utf8UpperCase`/`Utf8LowerCase` instead of `UpperCase`/`LowerCase`,
  keeping ADR-0022's Safe-preservation logic (`Value.Safe` ?
  `GingerSafeStr` : `GingerStr`) unchanged - only which bytes get
  produced changed, not the Safe handling around them.

## Test strategy
All expected values came from a real Jinja render or from directly
calling the `unicodedata` unit in a throwaway program, never derived by
hand. `TestUtf8UpperLowerOnCyrillicString` is the core correctness
case (`'привет'|upper == 'ПРИВЕТ'` and back). Two tests pin the known
deviations by name so neither looks like an oversight:
`TestUtf8UpperDoesNotApplySpecialCasingForSharpS` asserts `'ß'|upper`
stays `'ß'` (not `'SS'`), and `TestUtf8LowerDoesNotApplySpecialCasingForDottedI`
asserts `'İ'|lower` gives plain `'i'` (not `'i'` + a combining dot).
`TestUtf8UpperLowerUseDefaultNotTurkishLocaleCasing` asserts the
opposite failure mode doesn't happen - plain ASCII `i`/`I` and Turkish
dotless `ı` all map through the non-Turkish default rule, matching
upstream exactly, so a regression toward locale-dependent casing (e.g.
from routing through a platform API instead of `unicodedata`) would be
caught here. `TestUtf8InvalidByteIsPassedThroughAsOneUnit` (shared with
ADR-0025) also checks `|upper` on a string with an invalid byte
embedded in it, confirming `Utf8MapCase` case-maps only the valid runs
around it and leaves the invalid byte itself untouched.

## Consequences
Two characters (`ß`, `İ`) are a known, accepted deviation from
upstream Jinja's output under `|upper`/`|lower` - documented above and
pinned by tests that assert the actual (non-upstream-matching)
behavior, specifically so a later pass doesn't "fix" them into
something that silently breaks the common case this ADR actually
verified (Cyrillic and the Turkish-casing edge cases).

**Both closed by ADR-0030 (2026-10-25)**: `Utf8UpperCase` now expands
`ß` to `SS` (and `Utf8Capitalize`'s own first-character step to
`Ss`); `Utf8LowerCase` now expands `İ` to `i` + a combining dot above
outside `Ctx.Locale = 'tr'/'az'` (where the single-character `i`
answer was already correct and stays that way) - matching upstream
exactly in both cases. `İ` turned out to be unconditional in
`SpecialCasing.txt` too (a first draft of ADR-0030 wrongly assumed it
was purely locale-conditioned, since `tr`/`az` have their own override
line for it, and left it open on that basis before correcting itself).
The pinning tests above were renamed
(`TestUtf8UpperAppliesSpecialCasingForSharpS`,
`TestUtf8LowerAppliesSpecialCasingForDottedI`) to assert the new,
correct output rather than the old deviation.
