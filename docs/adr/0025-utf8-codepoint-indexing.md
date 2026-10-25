# ADR-0025: string indexing, length, and iteration are codepoint-based

## Status
Accepted (2026-10-25)

## Context
`TGingerValue.StrVal` holds UTF-8 bytes (this project's source files are
themselves UTF-8, and nothing anywhere converts to or from another
encoding). Several operations indexed or measured that byte buffer
directly instead of decoding it: `s[i]`/`s[-i]` indexing
(`GingerEval.pas`), `|length` on a string, `|first`, `|last`
(`GingerFilters.pas`), and `{% for c in s %}` (`GingerRender.pas`). For
ASCII text each byte is one codepoint, so this was invisible; for any
multi-byte character (Cyrillic, most non-Latin scripts, emoji) it was
wrong - `'привет'[0]` returned a lone UTF-8 lead byte, not `'п'`, and
`'привет'|length` returned 12 (bytes), not 6 (codepoints). Confirmed
against a real Jinja render (`E:\Python`, `pip install jinja2`):
`'привет'|length == 6`, `'привет'|first == 'п'`, matching Python's own
`str`, which indexes and measures by codepoint.

`<`/`<=`/`>`/`>=` and the `in` operator (`Pos`) were *not* part of this
gap: valid UTF-8's byte ordering already matches codepoint ordering, and
substring search works correctly on byte sequences regardless of
codepoint boundaries, so both already behave like Python's. Case
mapping (`|upper`/`|lower`) is a related but separate gap, with its own
dependency question - see ADR-0026.

The user raised switching `StrVal` to `UnicodeString` ("Unicode space")
to fix this whole bug class at once. Recommendation given and accepted:
stay in UTF-8 and make the handful of indexing operations
codepoint-aware instead, because UTF-16 isn't actually codepoint-indexed
either (an astral character like most emoji is a surrogate *pair*, two
UTF-16 units) - retyping `StrVal` would trade one edge case (byte
indexing) for a smaller one (surrogate-pair indexing) while adding a
UTF-8/UTF-16 conversion at every template-load and output boundary.
The user agreed, specifically because it keeps emoji (the case
UTF-16 handles worst) working correctly. Staying in UTF-8 and making
the handful of indexing operations codepoint-aware fixes the actual bug
class without touching storage or encoding anywhere else.

## Decision
A new unit, `GingerUtf8.pas`, provides a small set of codepoint-aware
operations over a UTF-8 `string`, hand-rolled rather than taken from a
dependency (see "no new dependency" below):
- `Utf8Length(S)`: codepoint count.
- `Utf8CharAt(S, Index)`: the codepoint at a 1-based index, returned as
  its own UTF-8 bytes.
- `Utf8SplitChars(S)`: the whole string split into one array element
  per codepoint, each holding that codepoint's own UTF-8 bytes - used
  for `{% for %}` iteration.

**Invalid-UTF-8 policy:** a byte that isn't part of a well-formed UTF-8
sequence is treated as its own one-byte "codepoint" and passed through,
rather than raising or being silently dropped. "Well-formed" means the
full RFC 3629 Table 3-7 rule, not just "lead byte in range, right
number of 10xxxxxx continuation bytes": the first continuation byte's
own range depends on the lead byte (`$E0`'s must be `$A0`-`$BF`, `$ED`'s
`$80`-`$9F`, `$F0`'s `$90`-`$BF`, `$F4`'s `$80`-`$8F`), because that's
what rules out *overlong* encodings and encoded surrogates. This isn't
just pedantry: `GingerEscapeHtml` (ADR-0021) works at the byte level, so
it's only sound if nothing downstream can later decode a byte sequence
it didn't recognize as `<`/`&`/`"`/`'` into one of those characters.
`DecodeOne` accepting the overlong 3-byte encoding of `<` (`$E0 $80
$BC`) was caught in review before this ADR was committed: `|e` sees no
literal `<` byte and marks the string Safe, and `|upper` (ADR-0026)
would then decode that sequence to the real `<` and emit it unescaped -
an autoescape bypass through case mapping, not merely a wrong-codepoint
bug. Python's `str` can never contain invalid UTF-8 (it's already
decoded by the time Python sees it), so there's no real Jinja behavior
to match for the "pass through unchanged" half of the policy - that
part is Ginger's own choice, made for the same reason the rest of this
project avoids exceptions on malformed input where a total, well-defined
result is possible: a render shouldn't abort over one bad byte in
otherwise-valid text.

**No new dependency.** The natural alternative, `LazUTF8`, is a
Lazarus/LazUtils package, not something `GingerLib.lpk` depended on
before this ADR (it currently requires only `FCL`). The hand-rolled
decoder is small (UTF-8's structure is simple and well-defined) and
keeps Ginger usable from a plain FPC console program without pulling in
a Lazarus package.

## Implementation
- `GingerUtf8.pas` (new unit, added to `GingerLib.lpk`): `Utf8Length`,
  `Utf8CharAt`, `Utf8SplitChars`, plus `Utf8ToUnicodeString`/
  `UnicodeStringToUtf8` (UTF-8 <-> UTF-16 conversion, used only by
  `Utf8UpperCase`/`Utf8LowerCase` - see ADR-0026). All built on one
  internal `DecodeOne` that classifies a byte as a 1/2/3/4-byte lead
  byte or an invalid unit, used by every public function so the
  invalid-byte policy only lives in one place.
- `GingerEval.pas`: the `gvString` branch of `TGingerGetItem` evaluation
  (`s[i]`) now computes its bounds and the returned character via
  `Utf8Length`/`Utf8CharAt` instead of `Length`/`StrVal[i+1]`. Found in
  passing while harnessing this change, not part of the codepoint fix
  itself: indexing also goes through the same `Markup.__getitem__`
  override that makes `|last` keep `Safe` (ADR-0021's follow-up), so
  `s[i]` now preserves `V.Safe` too - confirmed against a real Jinja
  render (`("<b>"|safe)[0]` renders unescaped under autoescape).
- `GingerFilters.pas`: `FilterLength`'s `gvString` case uses
  `Utf8Length`; `FilterFirst`/`FilterLast`'s string paths use
  `Utf8CharAt(Value.StrVal, 1)` and
  `Utf8CharAt(Value.StrVal, Utf8Length(Value.StrVal))` respectively (the
  Safe/non-Safe split from ADR-0021's first/last follow-up is
  unchanged - only which byte(s) get read changed).
- `GingerRender.pas`: the `gvString` case of `{% for %}` iteration
  (`TGingerTplFor`) builds its `Items` array from `Utf8SplitChars`
  instead of indexing `StrVal` byte by byte.

## Test strategy
All expected values were taken from a real Jinja render, not derived by
hand (same discipline as ADR-0024's follow-up): `TestUtf8LengthFirstLastOnCyrillicString`,
`TestUtf8IndexingOnCyrillicString`, `TestUtf8ForLoopIteratesCodepoints`
(all on `привет`, a six-codepoint, twelve-byte string - pinned by an
explicit `AssertEquals(12, Length(PRIVET))` sanity assertion so a
future toolchain encoding change would fail loudly instead of silently
passing every other assertion for the wrong reason). `TestUtf8LengthFirstLastOnAstralCodepoints`
uses a thumbs-up emoji plus a skin-tone modifier (two codepoints, eight
UTF-8 bytes) to specifically exercise 4-byte sequences and confirm
`first`/`last` split them apart correctly rather than only handling the
2-3 byte cases Cyrillic happens to cover.
`TestUtf8LengthFirstLastOnDecomposedAccent` uses a base letter plus a
combining accent (`'e' + U+0301`) to pin that Ginger counts codepoints,
not graphemes, matching Python - this is deliberately the "wrong"
answer by a human-visual-character count, and the test exists so a
later "improvement" toward grapheme-awareness doesn't happen silently.
All non-ASCII test literals are written as explicit `#$XX` UTF-8 byte
escapes, not source-literal characters - this toolchain happens to keep
UTF-8 source literals as-is (verified empirically before writing these
tests), but the escapes don't depend on that holding in every FPC
configuration, and are self-documenting about which exact bytes are
under test. `TestUtf8InvalidByteIsPassedThroughAsOneUnit` covers the
invalid-byte policy itself (nothing above exercises it), using a string
Python can never produce, so its expected values come from the policy
statement above, not a harness run.
`TestUtf8NonAsciiTemplateSourceLiteralIsCodepointAware` puts the
Cyrillic bytes directly in template *source* (`GingerExprLexer`'s
string-literal path) rather than through `Ctx.SetVar`, since every
other test above only exercised the filter/indexing code, never the
lexer. `TestUtf8OverlongEncodingDoesNotBypassEscaping` is the
autoescape-bypass case above, run under `Ctx.Autoescape := True`
through `{{ (x|e)|upper }}` to confirm the overlong `$E0 $80 $BC`
sequence survives as 3 untouched bytes, never becoming an unescaped
`<`.

## Consequences
`Utf8CharAt`/`Utf8SplitChars` do a fresh byte-by-byte scan from the
start of the string on every call rather than caching codepoint
boundaries; `s[i]` and `{% for %}` on a long non-ASCII string are now
O(n) per access instead of O(1), same as any UTF-8-aware indexing
scheme without a separate index. Not worth optimizing before there's
evidence a template actually indexes a long string in a loop.

Case mapping (`|upper`/`|lower`) is now also codepoint-based, landing
in the same change for the sites that needed the `GingerUtf8` unit - see
ADR-0026 for that specific dependency/correctness discussion.

Dict `first`/`last` (upstream returns the first/last *key*; Ginger
previously returned `Undefined` for a dict in both filters) was a
separate, smaller gap, not covered by this ADR -- **closed 2026-10-25**:
`FilterFirst`/`FilterLast` (`GingerFilters.pas`) now return
`Value.DictKeys[0]`/`Value.DictKeys[High(...)]` for a `gvDict`, same
key-iteration order `{% for k in d %}` already uses
(`GingerRender.pas`'s `gvDict` branch of `TGingerTplFor`). Ground-truthed
against a real Jinja render (`d={'a':1,'b':2,'c':3}`,
`{{ d|first }} / {{ d|last }}` -> `a / c`); an empty dict renders
empty for both, same as an empty list/string already did. Dict keys
are always plain strings in Ginger's model, so there's no `Safe` flag
to propagate either way. Two new tests:
`TestFirstLastOnDictReturnFirstLastKey`,
`TestFirstLastOnEmptyDictReturnUndefined`. 258/258 tests, 0 unfreed
blocks.

`TestIndexingPreservesSafeLikeLast` covers the `s[i]`-keeps-Safe fix
described above.
