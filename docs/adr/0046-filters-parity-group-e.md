# ADR-0046: filters-parity group E (round/format/tojson/urlencode/xmlattr/striptags)

## Status
Accepted (2026-10-26).

## Context
Group E closes the "formatting" set from the filters-parity roadmap:
`round`, `format`, `tojson`, `urlencode`, `xmlattr`, `striptags`. Only
group F (`wordwrap`/`urlize`/`pprint`) remains after this.

Ground-truthed against `jinja2 3.1.6` (`E:\Python`): `do_round`,
`do_format`, `do_urlencode`/`url_quote`, `do_xmlattr`, `do_striptags`,
and `jinja2.utils.htmlsafe_json_dumps` (what `tojson` actually calls,
not a plain `json.dumps`).

## Decision

### `round`: a correctly-rounded decimal round, not a scale/Round/unscale through floating point
This filter went through two failed implementations before landing on
a correct one, and the failures are worth recording since they rule
out the two "obvious" approaches:

1. **Scale/Round/unscale through `Double`** (`Round(X * 10**precision)
   / 10**precision`) fails its own ground-truth:
   `42.55|round(1)` must give `42.5`, matching Python's `round()`,
   because the nearest `Double` to the literal `42.55` is actually
   `42.549999999999997...` -- just below the decimal midpoint. But
   multiplying that `Double` by 10 lands *exactly* on `425.5`, a clean
   tie, because the multiply's own rounding step erases the sub-ulp
   information that distinguished "truly below the midpoint" from
   "exactly at it" -- `Round()`'s tie-break then picks the wrong side
   (`426`, i.e. `42.6`).
2. **Widening to `Extended` before the same scale/Round/unscale** does
   not fix it either: FPC's `Extended` is just `Double` again on
   x86_64 (true 80-bit extended is an i386-only thing), confirmed by
   rebuilding and rerunning with no change in the result.
3. **Reading digits straight out of `FormatFloat`** (no manual tie
   handling) fixes case 1 but fails a different, equally real case:
   `FormatFloat` itself rounds half-away-from-zero, not half-to-even,
   so `2.5|round` gave `3` instead of Python's `2`.

The implementation that passes both: format `X` with `precision + 25`
decimal digits (comfortably past a `Double`'s ~17 significant-digit
precision) via `FormatFloat`, then manually decide the rounding
direction from those extra digits -- the digit immediately after the
kept precision, and everything after *that*, reveals whether the true
value sits exactly on the boundary (all-zero tail: a genuine tie,
round-half-to-even) or merely close to it (any nonzero tail: round
toward whichever side it actually points to). `GingerIncrementDigitString`
does the carrying digit-string increment when rounding up. Negative
precision (round to tens/hundreds/...) keeps the old scale/Round/unscale
approach -- an accepted, documented gap, since no ground-truthed test
exercises it and it's far less exposed to the representation-error edge
the precision-0-and-up path above had to fix.

`"common"` on an int input returns that int unchanged at any precision
(Python's `round(int, n)` is a no-op); only `"ceil"`/`"floor"` promote
an int to a float, since they always divide (true division is always
float in Python 3). `"ceil"`/`"floor"` keep the scale/Ceil-or-Floor/
unscale formula unmodified -- ground-truthed that Python's own
`do_round` uses the identical `math.ceil(value * 10**precision) /
10**precision` for those two methods (unlike `"common"`, which uses
the builtin `round()`), so matching that same floating-point formula,
representation-error edge cases included, is the correct target, not a
bug to route around.

### `format`: a documented subset, not the full printf/dict-keyed language
Only `%s`/`%r` (display text), `%d`/`%i` (integer), `%f` (fixed
6-decimal, printf's own default precision), and a literal `%%` are
supported. Named `"%(key)s"` substitution (Python's dict-keyed mode) is
not implemented at all -- raises explicitly (`"format" with keyword
arguments is not yet supported`) rather than silently mishandling it,
since upstream's keyword-argument mode genuinely needs it and nothing
here approximates it.

### `tojson`: HTML-safe JSON, not plain `json.dumps` -- and dict keys ARE sorted
`tojson` calls `htmlsafe_json_dumps`, not a plain JSON encoder: on top
of ordinary JSON escaping (control chars, quote, backslash) it also
escapes every non-ASCII codepoint as `\uXXXX` (`ensure_ascii=True`,
Python's default) and then applies an *extra* pass specific to HTML
safety (`<`, `>`, `&`, `'` -> `\u003c`/`\u003e`/`\u0026`/`\u0027`).
`GingerJsonEscapeString` builds every backslash sequence via a
`BSlash = Chr(92)` constant and concatenation rather than literal
escape-sequence-looking text, because writing literal `\u003c`/`\"`-
style text directly in a tool-call string parameter was found, during
this same work, to get silently corrupted/unescaped before reaching
the actual file on disk -- a real tool-layer bug, not a Pascal one,
worked around rather than ignored. `gvUndefined` raises explicitly
(matches Python's `TypeError` on serializing `Undefined()`).

**Caught and fixed after this ADR's first commit** (211ca36), before
group F started: `do_tojson` merges
`environment.policies["json.dumps_kwargs"]` onto the `json.dumps()`
call, and that policy *defaults* to `{"sort_keys": True}`
(`jinja2.defaults.DEFAULT_POLICIES`) -- so a dict's keys render
alphabetically sorted, not in insertion order, confirmed by an actual
Jinja render (`{'b':2,'a':1}|tojson` gives `{"a": 1, "b": 2}`). The
original write-up above claimed insertion order "same as Python's
dict", true of `json.dumps` itself but not of what `do_tojson` calls
it with -- the gap went unnoticed because no existing test used a
multi-key dict whose insertion order differed from sorted order.
`GingerToJson`'s `gvDict` branch now sorts `DictKeys`/`DictVals` by
key (plain ordinal string comparison) before emitting; list order is
unaffected (upstream doesn't sort those). `TestFilterToJsonSortsDictKeys`
pins it. Ginger has no environment-policies mechanism, so this
sorting is unconditional, matching upstream's *default* rather than
making the policy itself configurable.

`indent=` pretty-printing is supported (`GingerJsonJoin` handles both
compact `", "`/`": "` and indented, `#10`-newline-separated output --
the implementation always emits a literal `#10`, not the platform
`LineEnding`, to match Python's always-`\n` output regardless of OS).
Marked `Safe` only when `Autoescape` is on, matching
`htmlsafe_json_dumps`'s own `Markup`-wrapping behavior.

### `urlencode`: byte-wise UTF-8 percent-encoding, dict/pair-list aware
`GingerUrlQuote` operates on the raw UTF-8 bytes of a string directly,
which reproduces `url_quote`'s `charset='utf-8'` behavior for free
without a separate encoding step. A plain string is quoted directly
(`/` stays unescaped); a dict, or a list of `[key, value]` pairs, is
rendered as an `&`-joined query string with both sides percent-encoded,
`/` escaped, and spaces as `+` -- matching `do_urlencode`'s own
dict/pairs handling. A plain non-pair list raises explicitly, matching
upstream raising too in that case.

### `xmlattr`: skips only `None`/`Undefined`, not every falsy value
`FilterXmlAttr` builds `key="value"` pairs from a dict, skipping a
value only when it is `gvNone` or `gvUndefined` -- ground-truthed, not
assumed, since `do_xmlattr` keeps a falsy-but-present value like `0` or
`""`. Raises if a key contains a space, `/`, `>`, or `=` (upstream's
own key-validity check). Both key and value go through the existing
`GingerEscapeHtml` (from `GingerValue.pas`). Marked `Safe` only when
`Autoescape` is on, same convention as `tojson`.

### `striptags`: documented gaps, not silently-wrong output
Strips `<...>` tags with no special-casing of unclosed tags or HTML
comments (upstream's `Markup.striptags` is comment-aware, this is not)
and collapses whitespace runs to a single space, trimming the ends --
but does **not** HTML-unescape entities afterward the way upstream's
`Markup.unescape()` does. Both gaps are accepted and documented rather
than silently producing subtly-wrong output on inputs that would
exercise them; result is always plain (never `Safe`).

## Verification
Ground-truthed per filter against a real Jinja render: `round`
(`"common"`/`"ceil"`/`"floor"`, the `42.55`/`2.5` representation-error
and tie-breaking edge cases specifically, int no-op), `format`
(positional `%s`/`%d`/`%f`, literal `%%`, keyword-args-raises), `tojson`
(scalars/collections, HTML-unsafe-char escaping, non-ASCII-as-`\u`
escaping, `indent=`, `Undefined`-raises), `urlencode` (plain string,
dict, plain-list-raises), `xmlattr` (`None`/`Undefined`-skipping,
invalid-key-raises), `striptags` (whitespace collapsing). 19 new tests
in `TestGingerEval.pas`.

Full suite: 548 tests, 0 unfreed memory blocks.

## Consequences
- `round`, `format`, `tojson`, `urlencode`, `xmlattr`, `striptags` are
  now implemented -- leaving only group F (`wordwrap`/`urlize`/
  `pprint`) in the filters-parity sweep.
- `round`'s decimal-string-based correctly-rounded implementation
  (`GingerRoundCommon`/`GingerIncrementDigitString`) is more involved
  than a one-line scale/Round/unscale would have been, but the two
  simpler approaches tried first both failed real ground-truthed
  cases -- this is load-bearing complexity, not accidental.
- The literal-backslash-escape-sequence tool-call corruption bug
  (worked around here via the `BSlash = Chr(92)` pattern) is a real,
  reproducible issue in this assistant's own editing tool, independent
  of Ginger or FPC -- worth remembering for any future filter whose
  ground-truthed output contains backslash escapes.
