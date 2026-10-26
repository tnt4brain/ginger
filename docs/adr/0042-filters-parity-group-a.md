# ADR-0042: filters-parity group A (binder + 14 string/number filters)

## Status
Accepted (2026-10-26).

## Context
A sweep against real `jinja2 3.1.6` (`E:\Python`,
`jinja2.filters.FILTERS.keys()`) found Ginger's filter registry
(`GingerFilters.pas`) implements 11 of upstream's 50 `DEFAULT_FILTERS`.
This ADR closes group A of the remaining ~39: `abs`, `int`, `float`,
`string`, `trim`, `center`, `indent`, `reverse`, `list`, `forceescape`,
`truncate`, `filesizeformat`, `wordcount`, `replace`, plus a bug fix to
the already-implemented `default`. Groups B-F (sorting/grouping,
attribute access, select/reject/map, formatting, regex-heavy filters)
are follow-up ADRs.

Every behavior below was ground-truthed against a real
`jinja2.Environment()` (both `autoescape=True` and `False`) and
cross-checked against `inspect.getsource` of the relevant `do_*`
function in `jinja2/filters.py` before writing any Pascal. Upstream's
own `tests/test_filters.py` was not available in this environment (not
shipped in the installed wheel, unlike `tests.py`/`test_tests.py` used
for ADR-0040) -- ground-truthing against the live interpreter stood in
for porting it; the matrix in "Verification" below is the result.

## Decision

### Shared argument binder
`GingerBindFilterArgs(FilterName, Args, KwNames, KwValues, ParamNames,
Defaults)` in `GingerFilters.pas` maps positional + keyword arguments
onto a declared parameter list, in order, falling back to `Defaults`,
and raises `EGingerEvalError` the same way Python's own argument
binding does: too many positional arguments, an unknown keyword name,
or a name given both positionally and by keyword (all three paths have
a dedicated test). Every filter in this ADR goes through it instead of
hand-rolling a `KwNames` scan -- that hand-rolled pattern is exactly how
`FilterDefault`'s pre-existing bug happened (see below), and group B's
`attr`/`batch`/`slice`/`map` will need the same binder, so this is
shared infrastructure, not a group-A-only helper.

The binder has no "required" vs. "optional" parameter distinction --
every parameter here has a default, so `"x"|replace` (upstream: raises
`TypeError`, missing `old`/`new`) silently no-ops instead of raising.
Documented, accepted gap; a required-parameter marker is deferred to
whichever of groups B-F first needs one (`attr`'s `name`, `batch`'s
`linecount`, `slice`'s `slices` are all required upstream).

### `FilterDefault` bug fix
The existing implementation only ever read `boolean` by keyword
(`KwNames` scan), so `{{ false|default('no', true) }}` -- the boolean
passed *positionally*, `Args[1]` -- rendered `'False'` (the original
value, fallback never triggered) instead of `'no'`. Ground-truthed
against a real Jinja render, then fixed by routing through the new
binder, which reads positional and keyword uniformly.

Mutation-tested: temporarily reverted to the original `KwNames`-only
scan (keeping every other group-A fix in place) and reran the suite --
exactly `TestFilterDefaultBooleanAcceptedPositionally` failed
(`expected: <no> but was: <False>`), 490/491 otherwise green. Confirms
the test pins the actual bug, not something else.

### Undefined handling diverges per filter, not uniformly
Most group-A filters treat `Undefined` like empty/falsy input and
render quietly (`trim`, `center`, `indent`, `truncate`, `wordcount`,
`string`, `list`, `reverse` -- matching `GingerToDisplayString`'s
existing `''` convention for `gvUndefined`, or an empty list). `int`,
`float`, and `filesizeformat` instead raise `EGingerEvalError` on
`gvUndefined`: ground-truthed that upstream's `int(Undefined())` /
`float(Undefined())` invoke `Undefined`'s overridden `__int__`/
`__float__`, which always raise `UndefinedError`, unlike `str(Undefined())`
(returns `''`) or the sequence protocol (`__len__`/`__getitem__`,
present and well-behaved). `abs` already raised for every non-numeric
kind including `gvUndefined`, so it needed no change. `reverse` on
`gvUndefined` returns an empty list (ground-truthed:
`(undefined)|reverse|list` -> `[]`) rather than raising, matching
`list`'s existing `gvUndefined` -> `[]` branch -- upstream's default
`Undefined` has `__len__`/`__getitem__`, so `reversed()` on it yields
nothing instead of raising `TypeError` the way a genuinely non-iterable
value would.

### Safe/Markup propagation, filter by filter
`trim`, `center`, `indent`, `truncate`, and (already correct before
this ADR's review round) `reverse` and `string` all preserve a `Safe`
subject's `Safe` flag through to their result -- ground-truthed against
`Markup.strip()`/`.center()`/`.splitlines()`-based indent/slicing/`+`,
which all stay `Markup`. This was **not** the first-pass implementation:
every one of `trim`/`center`/`indent`/`truncate` originally returned a
plain `GingerStr(...)` unconditionally, which would have silently
double-escaped a `|safe`-marked value on the very next render. The
most consequential case is `truncate`'s *unchanged* early-return path
(`{{ body|safe|truncate(200) }}` when nothing actually gets cut) --
flagged in review as "a very common idiom" and pinned by
`TestAutoescapeTruncateUnchangedSafeInputDoesNotDoubleEscape`.

`list` does **not** propagate `Safe` to its element strings (ground-
truthed: `("<b>"|safe)|list` renders each character HTML-escaped) --
matches upstream, where `str.__iter__` is not overridden by `Markup`
and yields plain `str` characters. Same asymmetry already documented
for `first` vs. `last` elsewhere in this file.

`forceescape` unconditionally re-escapes the literal display text
regardless of `Safe`, deliberately double-escaping an already-Safe
input -- matches `do_forceescape`'s own docstring ("will probably
double escape variables").

`replace` (registered as an eval-ctx filter, needs `Autoescape`) ports
`do_replace` exactly, including the real `Markup.replace()` auto-
escaping semantics it relies on (verified against a live render, not
inferred from source): the "old"/search text is always used literally,
never escaped, even against a Safe subject (`("a<b>"|safe)|replace("<",
"X")` -> `"aXb>"`, matching literally inside the Markup). The "new"/
replacement text is HTML-escaped only when the result ends up Safe and
"new" isn't already Safe itself. The subject is forced through
`escape()` (becoming Safe) when "old" is Safe, or "new" is Safe while
the subject itself isn't; otherwise the subject's own Safe flag (and
un-escaped text) passes through unchanged. `ReplaceCount`'s `Count < 0`
means "replace every occurrence" (Python's `str.replace(old, new, -1)`
convention); `Count = 0` is a no-op.

### `wordcount`'s word-character approximation
`do_wordcount` is `len(re.findall(r"\w+", s))` under Python's
Unicode-aware `re` -- any Unicode letter/digit/underscore counts as
`\w`. This codebase has no general Unicode category table (only
case-folding tables in `GingerUtf8.pas`), so a non-ASCII character
counts as a word character **unless** it's in a small, explicit
deny-list of common punctuation/dash/quote/space codepoints that are
not `\w` upstream (`U+00A0` NBSP, `U+00AB`/`U+00BB` guillemets,
`U+2010`-`U+2015` hyphens/dashes, `U+2018`-`U+201F` quotes, `U+2022`
bullet, `U+2026` ellipsis). The first-pass implementation instead
treated *any* non-ASCII byte as a word character, which wrongly joined
words across a spaced em-dash (ground-truthed: `"Привет — мир"
|wordcount` is `2` upstream, the first-pass gave `3`). Still not a full
Unicode category table -- an uncommon punctuation mark outside this
list is a documented, accepted deviation, same spirit as ADR-0026's
"simple codepoint case mapping, not full `SpecialCasing`".

### `int`/`trim` precision and byte-vs-codepoint fixes
- `int`'s string parse (`TryPythonIntParse`) mirrors `int(s, base)`:
  base defaults to 10 (does **not** auto-detect a `0x`/`0o`/`0b` prefix
  unless it matches the requested base, or `base=0` is passed
  explicitly), accepts `_` between digits like Python 3's `int()`.
  Python ints are arbitrary precision; this codebase's are `Int64`. A
  literal outside that range (either parsed directly, or via the
  `"42.23"|int`-style float fallback) raises `EGingerEvalError`
  explicitly rather than silently wrapping or producing garbage via an
  unchecked `Trunc` -- documented, accepted deviation (ground-truthed
  upstream keeps full precision: `"12345678901234567890"|int` renders
  the literal number back).
- `TrimCharsBoth` (the `chars` argument of `|trim`) is codepoint-aware
  via `Utf8SplitChars`, per the ADR-0025 convention -- the first-pass
  implementation compared raw bytes, which could strip a *different*
  multi-byte character that happens to share a trailing byte with one
  in `chars` (ground-truthed: `"hiЫ"|trim("«")` must stay `"hiЫ"`
  unchanged; "Ы" is `D0 AB` and "«" is `C2 AB` -- a byte-wise trim
  would strip the trailing `AB` and corrupt the UTF-8).
- `filesizeformat` on a string value parses it the same way `|float`
  does (`TryPythonFloatParse`), not via `GingerNumAsFloat` (which only
  handles already-numeric kinds and would silently give `0` for a
  numeric string) -- ground-truthed `"1000"|filesizeformat` ->
  `"1.0 kB"`, matching `do_filesizeformat`'s own `float(value)` call.
  Its final `%.1f`-equivalent formatting (`FormatFloat`) is pinned to
  the same `'.'`-decimal `TFormatSettings` as the parse helpers, rather
  than relying on `DefaultFormatSettings` implicitly agreeing (the
  existing, pre-ADR convention `FormatGingerFloat` already leans on).

### `indent`'s line-splitting deviation (pre-existing codebase convention)
`do_indent` appends a trailing `"\n"` then splits on `str.splitlines()`
(Unicode-aware: `\n`, `\r`, `\r\n`, and several more separators).
`SplitLinesOnLF` only splits on bare `"\n"` -- the same documented,
accepted deviation the rest of this codebase already has (no `\r`
handling). It drops exactly one trailing empty element (matching
`splitlines()` dropping the "line" after a final newline) without
dropping genuine blank lines in the middle of the text.

## Verification
Ground-truthed per filter against a real Jinja render (both
`autoescape=True` and `False` where relevant) across this matrix,
derived from review ("the Safe-propagation matrix you planned and then
skipped"): plain string, `|safe`-marked string under autoescape,
`Undefined`, `None`, `int`/`float`/`bool`, `list`, `dict`, and a
Cyrillic string. Every disagreement found this way is one of the
"Decision" sections above, each backed by a test in
`TestGingerEval.pas` (`TestFilterDefaultBooleanAcceptedPositionally`,
`TestFilterIntParsesWithBaseAndFallsBackThroughFloat`,
`TestFilterIntOverflowRaises`, `TestFilterIntFloatFileSizeFormatRaiseOnUndefined`,
`TestFilterReverseOnUndefinedIsEmpty`, `TestFilterTrimCodepointAwareNotByteAware`,
`TestFilterFileSizeFormatOnNumericString`, `TestFilterWordCountEmDashIsNotAWordCharacter`,
`TestBinderTooManyPositionalArgsRaises`/`TestBinderUnknownKeywordRaises`/
`TestBinderDuplicateArgumentRaises`, and more) or `TestGingerRender.pas`
(`TestAutoescapeForceEscapeDoubleEscapesAlreadySafe`,
`TestAutoescapeReplaceSafeOldMatchesLiterally`/
`TestAutoescapeReplaceSafeNewEscapesWhenSubjectUnsafe`/
`TestAutoescapeReplaceSafeSubjectEscapesUnsafeNew`/
`TestAutoescapeReplacePlainEscapesAtOutputNotAtFilter`,
`TestReplaceCountLimitsOccurrencesAndNegativeMeansAll`,
`TestAutoescapeTrimCenterIndentTruncatePreserveSafety`,
`TestAutoescapeTruncateUnchangedSafeInputDoesNotDoubleEscape`).

Full suite: 491 tests, 0 unfreed memory blocks.

## Consequences
- 12 of upstream's remaining ~39 filters now implemented (`default`'s
  existing bug also fixed), leaving groups B-F (`sum`/`min`/`max`/
  `unique`/`sort`/`dictsort`/`items`/`batch`/`slice`/`random`; `attr`/
  `selectattr`/`rejectattr`/`map(attribute=)`/`groupby`; `select`/
  `reject`/`map('filtername', ...)`; `round`/`format`/`tojson`/
  `urlencode`/`xmlattr`/`striptags`; `wordwrap`/`urlize`/`pprint`).
- `GingerBindFilterArgs` is now shared infrastructure every later group
  should use rather than re-implementing keyword scanning; it will need
  a "required parameter" marker before group B lands (`attr`, `batch`,
  `slice` all have one).
- `wordcount`'s Unicode deny-list, `int`'s `Int64`-range limit, and
  `indent`'s `\n`-only splitting are documented, accepted deviations
  from full upstream parity -- not bugs to "fix" later without a new
  ground-truthed reason to widen them.
