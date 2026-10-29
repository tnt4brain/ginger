# ADR-0052: octal string escapes, and a backslash-dropping fallback bug

## Status
Accepted (2026-10-29).

## Context
ADR-0051 closed two of its three remaining gap-inventory items and
explicitly left multi-digit octal escapes (`\101`) as the last small,
documented gap in string-literal escaping. Implementing it meant
re-reading `GingerExprLexer.pas`'s `LexString`/`DecodeEscape` closely
enough to ground-truth the exact digit-count and value-range rules
against a real `jinja2==3.1.6` (`E:\Python\3.11.2`) -- which surfaced
a second, unrelated, previously-undocumented bug in the same code:
the fallback for an escape this unit does not recognize at all
(`\q`, `\9`, …) silently dropped the backslash, returning just the
character. Ground-truthed: real Jinja keeps the backslash (`"\q"` ->
`'\\q'`). This is not merely cosmetic -- a Windows path string literal
like `"C:\Users\foo"` written in a Ginger template hits the `\U`
escape specifically (implemented since ADR-0051, expecting 8 hex
digits after it) and previously would have silently mangled it rather
than passing the backslash through; now it raises or passes through
correctly depending on what follows, matching upstream either way.

## Decision

### Octal escapes: `\ooo`, 1-3 digits, greedy with early stop
Ground-truthed: `\101` -> `'A'` (3 digits, 0o101 = 65), `\1` -> 1
digit, `\12` -> 2 digits (0o12 = 10, LF), `\778` -> `"\77"` (2 digits,
since `'8'` is not an octal digit) then literal `'8'` -- i.e. the scan
is greedy up to 3 digits but stops at the first non-octal-digit char,
exactly like `{% for %}`'s own unpacking helpers stop early elsewhere
in this codebase. Values decode straight to a Unicode *codepoint* via
the existing `AppendUtf8Codepoint` (same family as `\x`/`\u`/`\U`),
NOT clamped to a byte the way a C-style octal escape would be:
`\400` -> U+0100 (256 decimal), `\777` -> U+01FF (511 decimal, the
maximum any 3-digit octal escape can reach) -- confirmed against the
real interpreter, so there is no out-of-range case to raise on, unlike
`\U`'s existing `> $10FFFF` check.

New `ReadOctalEscape(StartPos: Integer; out NDigits: Integer): Cardinal`
in `GingerExprLexer.pas`, alongside the existing `ReadFixedHexEscape`,
reusing `ParseRadixDigits` (already used for `0o`/`0x`/`0b` integer
literals) with radix 8. Unlike `ReadFixedHexEscape`'s fixed digit
count, this one scans a variable length and hands the count back to
the caller (`LexString`) so it knows how far to advance.

The old single-char `'0': Result := #0;` case in `DecodeEscape` is now
dead code from `LexString`'s own call site (a lone `\0` is just the
1-digit case of the same octal scan, decoding identically) and was
removed -- `DecodeEscape` is only ever called from `LexString`'s own
generic fallback branch, which `'0'`..`'7'` now never reach.

### Fallback fix: an unrecognized escape keeps its backslash
`DecodeEscape` changed signature from `function(C: Char): Char` to
`function(C: Char; out Decoded: Char): Boolean`, so `LexString` can
tell "recognized escape, backslash dropped" apart from "unrecognized,
ground-truthed fallback: keep the backslash too" and act on each
differently, instead of the old code's single return value collapsing
both cases into "just the character."

Ground-truthing this surfaced a second, more subtle requirement:
`\'`, `\"`, and `\\` are themselves recognized escapes (they exist
specifically so a string literal can contain its own delimiter or a
literal backslash) -- `"\'"` decodes to `'`, `"\\"` decodes to `\`,
backslash dropped in both cases, same as `\n`/`\t`. Before this ADR,
these were never a dedicated case at all; they worked by accident,
via the same blanket "unrecognized escape: keep the character
literally" fallback that \`\q\` relied on. Fixing that fallback to
keep the backslash for \`\q\` would have broken `\'`/`\"`/`\\`
outright (producing `\'` instead of `'` inside a quoted string) had
they not been added to `DecodeEscape`'s own recognized set explicitly.
Caught by the existing `TestAutoescapeExactEntities` test failing
immediately after the fallback change, before any new test was
written for it.

## Verification
Ground-truthed per behavior: `\101`/`\1`/`\12`/`\0`/`\778` octal
decoding and greedy-stop; `\400`/`\777` codepoint range (not
byte-clamped); `\q`/`\9` keeping the backslash; `\'`/`\"`/`\\`
dropping it. 7 new tests in `TestGingerExprLexer.pas`: 2 octal
(variable-length/greedy-stop, beyond-byte-range-is-still-a-codepoint),
1 unrecognized-escape-keeps-backslash, 1 quote/backslash-self-escape,
plus the pre-existing `TestAutoescapeExactEntities` in
`TestGingerRender.pas` now also pinning the quote-escape fix (it
caught the regression during development, unassisted).

Full suite: 634 tests, 0 unfreed memory blocks.

## Consequences
- String literals now accept 1-3-digit octal escapes (`\ooo`), joining
  `\n`/`\t`/`\r`/`\a`/`\b`/`\f`/`\v`/`\x`/`\u`/`\U`/`\'`/`\"`/`\\`.
- A `\` followed by anything this unit doesn't recognize is now kept
  literally (`\q` -> `\q`, not `q`), matching upstream exactly --
  fixing a bug, not adding a feature, but discovered only while
  ground-truthing this ADR's own octal work.
- This closes ADR-0051's own last documented gap-inventory item
  (octal escapes). The two gaps ADR-0051 itself left open --
  `\N{name}` Unicode character-name escapes, and ADR-0050's three
  tuple-target/RHS gaps -- remain open and are explicitly, deliberately
  deferred (not tackled here): `\N{name}` would need either a
  generated Unicode-name-to-codepoint table (tens of thousands of
  entries, from the Unicode Character Database) or a new external
  dependency like ICU baked into the project -- `iconv` was
  considered and ruled out, since it converts bytes between character
  *sets*, with no notion of a character *name* at all.
