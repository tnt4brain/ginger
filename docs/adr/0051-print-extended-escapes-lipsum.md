# ADR-0051: `{% print %}`, extended string escapes, `lipsum()`

## Status
Accepted (2026-10-26).

## Context
Three remaining gap-inventory items, picked together because each is
small and none depends on the others: plain `{% print %}` (`{{ }}`
already covers its use case, but it is a documented gap), extended
string-literal escapes (`\xHH`/`\uXXXX`/`\UXXXXXXXX`), and `lipsum()`
(ADR-0038 backlogged it indefinitely as "non-deterministic, low
value" -- this ADR closes that backlog item on explicit request).
Ground-truthed against a real `jinja2 3.1.6` install (`E:\Python`).

## Decision

### `{% print %}`: zero or more plain output nodes, no new AST wiring
`parse_print`'s own source is a `while current != block_end` loop over
comma-separated expressions, each becoming a `nodes.Output` with a
single child -- i.e. `{% print a, b %}` renders exactly like
`{{ a }}{{ b }}`, concatenated with no separator, never like a tuple or
a joined list. Ground-truthed: `{% print %}` (bare) is valid and
renders `''`; `{% print 1, %}` (trailing comma) raises.

`GingerTemplateParser.pas`'s `ParseBody` reuses the existing
`TGingerTplOutput` node type directly, one per comma-separated
segment (via the already-existing `SplitTopLevelCommas`), appending
zero nodes for the bare form. Since every walker that already handles
`{{ }}` (autoescape, `TplNodesReferenceName`, …) already handles
`TGingerTplOutput`, no new wiring was needed anywhere. The trailing-
comma rejection falls out for free: `SplitTopLevelCommas` produces an
empty trailing segment, which fails to parse as an expression on its
own -- the same shape upstream's own `expect(comma)` immediately
followed by end-of-block produces.

### Extended string escapes: `\xHH`, `\uXXXX`, `\UXXXXXXXX`
Jinja's lexer decodes string literals via Python's own
`str.encode("ascii","backslashreplace").decode("unicode-escape")`,
which is a much broader escape set than what this ADR closes. Ground-
truthed and triaged:
- **`\xHH`** (2 hex digits), **`\uXXXX`** (4 hex digits),
  **`\UXXXXXXXX`** (8 hex digits) -- implemented. All three decode to a
  Unicode *codepoint* (not a raw byte, even for `\x`), encoded via a
  new `GingerUtf8.AppendUtf8Codepoint` (moved from that unit's
  implementation section into its interface, since it already existed
  privately and is the only encoder in the codebase that can represent
  any codepoint up to `$10FFFF`, not just the BMP a single `WideChar`
  can hold). `\U` additionally range-checks against `$10FFFF` and
  raises `EGingerLexError` above it. All three reuse the existing
  `ParseRadixDigits` helper (already used for `0x`/`0o`/`0b` integer
  literals) via a new `ReadFixedHexEscape(StartPos, NDigits, Kind)`.
- **`\a`, `\b`, `\f`, `\v`** -- implemented too (trivial one-line
  additions to the existing single-char `DecodeEscape`), since they
  cost nothing once the above was in place.
- **Octal escapes** (`\101`, `\0` with more digits) and **`\N{name}`**
  (Unicode character name lookup) -- NOT implemented. Octal would need
  a new variable-length-digit scan distinct from the fixed-width hex
  escapes above (Ginger's existing `'0': Result := #0;` case in
  `DecodeEscape` already covers the single-digit `\0` form, just not
  multi-digit octal). `\N{name}` would need a full Unicode name
  database, which doesn't exist anywhere in this codebase. Both are
  accepted gaps, not silently dropped: an unrecognized escape after
  `\` is kept as the literal character (Ginger's existing fallback
  behavior, unchanged by this ADR).

### `lipsum(n=5, html=True, min=20, max=100)`
A faithful port of `jinja2.utils.generate_lorem_ipsum`, fetched
verbatim via `inspect.getsource`. Implemented as
`TGingerGlobalBinder.LipsumFn` in `GingerGlobals.pas`, alongside the
other globals (`range`, `dict`, `cycler`, `joiner`, `namespace`) this
unit already provides -- this closes ADR-0038's "lipsum is NOT here"
backlog note.

- **Word list**: `LOREM_IPSUM_WORDS`, copied verbatim from
  `jinja2.constants.LOREM_IPSUM_WORDS` (186 words) via a Python-
  generated diff against the real installed constant, not transcribed
  by hand -- a first hand-transcription attempt silently dropped the
  word "inceptos", caught only by that diff.
- **Algorithm**: per paragraph, a word count drawn once via
  `min + Random(max-min)` (FPC's `Random(N)` is `[0,N)`, matching
  Python's `randrange(a,b)` via `a + Random(b-a)`); each word redrawn
  until it differs from the immediately preceding word; the first word
  of each paragraph, and the word right after a `.`, capitalized; comma
  placement via `idx - (3+Random(5)) > last_comma` and sentence-end
  placement via `idx - (10+Random(10)) > last_fullstop`, both checked
  *unconditionally* every word (matching upstream's own unconditional
  `randrange` calls, so the two implementations consume their RNGs in
  the same order and count, even though FPC's `Random` and Python's
  `random` are different algorithms and will never produce the same
  literal output); a trailing `,` is turned into `.`, and a paragraph
  ending in neither gets a `.` appended.
- **`min`/`max` validation**: raises only when `n > 0` -- ground-
  truthed `lipsum(0, false, 10, 5)` does NOT raise upstream, because
  `randrange(min, max)` only ever runs inside the per-paragraph loop,
  so an inverted `min`/`max` is unreachable (and therefore harmless)
  when `n` is 0.
- **`html=True`/`False`**: ground-truthed `html=True` returns a
  `markupsafe.Markup` (pre-escaped, never re-escaped by autoescape) of
  `"\n".join(f"<p>{escape(x)}</p>" for x in result)` -- a *single*
  newline between `<p>` tags, each paragraph individually HTML-
  escaped. Mirrored via `GingerSafeStr` wrapping `GingerEscapeHtml`
  output per paragraph, joined by `#10`. `html=False` returns a plain
  (non-Safe) string, paragraphs joined by `"\n\n"` (a blank line).
- **Non-determinism (explicit user requirement)**: no prior `Randomize`
  call exists anywhere in `src/` -- the pre-existing `|random` filter
  (`FilterRandom`, `GingerFilters.pas`) already has this same unseeded-
  RNG property, out of scope to fix here. For `lipsum()` specifically,
  a lazy, one-time `Randomize` call (guarded by a unit-level
  `LipsumRandomized: Boolean` flag, seeded on first `lipsum()` call)
  was added, scoped to this one feature rather than reseeding at unit-
  init time (a bigger, unrequested change affecting every program
  linking this unit) or leaving it deterministic (violating the user's
  explicit "should not be deterministic" requirement). Verified by a
  standalone scratch program (not an automated unit test -- in-process
  non-determinism can't be checked by a test in the same process)
  calling `lipsum(1, false, 10, 11)` and run three times as separate
  OS processes: three different paragraphs came back.
- **Argument binding**: a small, hand-rolled 4-parameter positional/
  keyword binder, duplicated rather than reusing
  `GingerFilters.pas`'s existing generic binder (`GingerBindFilterArgs`
  is not exported in that unit's interface section) -- consistent with
  ADR-0049's precedent of small, local duplication over widening
  another unit's public API for one caller.

## Verification
Ground-truthed per behavior: bare `{% print %}`, trailing-comma
`{% print %}` rejection, multi-expression `{% print %}` concatenation,
tuple-vs-comma-list `{% print %}` distinction; `\x`/`\u`/`\U` decoding
(including out-of-range `\U` rejection) and truncated/invalid-hex
rejection; `lipsum()`'s paragraph/word-count shape, capitalization,
comma/full-stop placement, `html=True`/`False` output shape, `n=0`,
keyword arguments, and argument-count/unknown-keyword rejection.

24 new tests: 5 lexer (hex/unicode/wide escapes, uppercase hex digits,
truncated/invalid/out-of-range rejection), 4 parser (`{% print %}`
single/multi/bare/trailing-comma shapes), 15 render (`{% print %}`
single/multi/tuple/bare/autoescape; `lipsum()` paragraph count, word
count, capitalization/full-stop, no-adjacent-repeat, word-list
membership, `html=True`/`False` shape, `n=0`, keyword args, unknown
keyword, too many positional args). One dense-expression sweep entry
(`"\x41\u0416\U0001F600"`, covering every truncated-escape raise path)
and one dense-template sweep entry (`{% print a, b %}`).

Full suite: 623 tests, 0 unfreed memory blocks.

## Consequences
- `{% print expr[, expr...] %}` now works; bare `{% print %}` is a
  silent no-op, matching upstream exactly.
- String literals accept `\xHH`, `\uXXXX`, `\UXXXXXXXX`, and `\a`/`\b`/
  `\f`/`\v`, in addition to the pre-existing `\n`/`\t`/`\r`/`\0`.
  Multi-digit octal escapes and `\N{name}` remain accepted gaps (an
  unrecognized escape still falls back to the literal character
  unchanged, as before).
- `lipsum()` is now a working global, closing ADR-0038's backlog note.
  Its output is intentionally non-deterministic, like upstream; no
  test asserts an exact rendered string, only its shape.
- This closes the last three items of the original gap inventory that
  started with ADR-0050's tuple-target `set`. Remaining open items are
  ADR-0050's own three documented gaps (block-form tuple targets,
  namespace-attr-plus-tuple targets, string/dict RHS unpacking for
  `set`/`for`) and this ADR's own two (octal escapes, `\N{name}`).
