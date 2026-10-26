# ADR-0047: filters-parity group F (wordwrap/urlize/pprint)

## Status
Accepted (2026-10-26).

## Context
Group F closes the filters-parity sweep (ADR-0042-0047):
`wordwrap`, `urlize`, `pprint`. These were deliberately left last in
the original plan because each one's real implementation is a thin
wrapper over a much larger piece of Python's standard library
(`textwrap.wrap`, a regex-heavy URL/email recognizer, `pprint.pformat`)
-- porting any of the three byte-for-byte is disproportionate to this
sweep's purpose, so each is implemented as a documented, ground-
truthed *subset* instead, with explicit "accepted gap" call-outs
rather than a silent approximation.

Ground-truthed against `jinja2 3.1.6` (`E:\Python`): `do_wordwrap`
(and `textwrap.wrap`'s signature, read to understand what it's asked
to replicate, not ported), `do_urlize`/`jinja2.utils.urlize`,
`do_pprint` (and `pformat`'s actual default arguments, since the
`sort_keys`-equivalent behavior turned out to matter -- see below).

## Decision

### `wordwrap`: a greedy line-packer, not a `textwrap.wrap` port
`GingerWrapParagraph` splits on existing newlines first (each line
wrapped separately, matching `do_wordwrap`'s own per-paragraph split
before calling `textwrap.wrap`), then greedily packs whitespace-
separated words into lines no longer than `width`, breaking a single
over-long word at the width boundary when `break_long_words` is set
(default `True`, matching upstream). **Accepted, documented gap**:
`break_on_hyphens` (upstream's `textwrap` parameter, default `True`)
is not implemented at all -- a hyphenated compound word is always
treated as one unbreakable unit here, which can make a line exceed
`width` in a case where real `textwrap` would instead split at the
hyphen. `wrapstring` defaults to `#10` (Ginger has no
`Environment.newline_sequence` concept to default to instead).

### `urlize`: documented subset of three URL/email forms, not the regex engine
`jinja2.utils.urlize`'s real implementation is built on several regex
passes plus a "balance parentheses by moving characters from the tail
back into the URL" refinement added in Jinja 3.0 -- not ported.
`FilterUrlize` recognizes exactly three forms, each ground-truthed
against a real render: `http://`/`https://` (wrapped as-is),
`www.` (wrapped with an `https://` prefix added, matching upstream's
3.0 behavior), and a plain or `mailto:`-prefixed email address (a
simplified `localpart@domain.tld`-shaped check via
`GingerLooksLikeEmail`, not RFC 5322 or upstream's own email regex).
Leading `(`/`<` and trailing `)`/`>`/`.`/`,` are stripped into
head/tail before matching, same idea as upstream's lead/tail
extraction, but **without** the paren-balancing refinement -- a
URL containing unbalanced trailing punctuation that upstream would
move back into the link text may come out slightly different here.
`rel="noopener"` is applied unconditionally (ground-truthed: upstream
always merges `environment.policies["urlize.rel"]`, which *defaults*
to `"noopener"`, even with no explicit `rel`/`nofollow` argument at
all -- Ginger has no environment-policies mechanism, so this default
is hardcoded rather than configurable). **Accepted, documented gaps**:
no IP-address validation (upstream's 3.0 rewrite added this), no
`extra_schemes` support at all (raises nothing, silently no-ops --
acceptable since no built-in scheme needs it and nothing currently
calls it with that keyword).

### `pprint`: sorts dict keys recursively, does not line-wrap
`do_pprint` is a one-line wrapper over Python's `pformat(value)`.
Ground-truthing it (not assuming `pformat` behaves like plain
`repr()`) surfaced a real, non-obvious difference: `pformat`'s default
`sort_dicts=True` means a dict's keys render alphabetically sorted,
recursively at every nesting level, regardless of insertion order --
confirmed via `{'b':2,'a':1}|pprint` -> `"{'a': 1, 'b': 2}"` and a
nested case. `GingerPprintRepr` is a small standalone recursive
formatter (not a reuse of the existing `GingerToReprString`, which
intentionally preserves insertion order for every *other* call site)
that sorts `DictKeys`/`DictVals` by key before emitting, same sort
convention `GingerToJson` already uses for the identical reason (see
ADR-0046's amended Consequences). **Accepted, documented gap**:
`pformat`'s *other* real behavior -- wrapping output across multiple
lines once it exceeds its default 80-column width -- is not
implemented; `GingerPprintRepr` always emits a single line, however
long. No ground-truthed test here depends on the line-wrapping
specifically, only the key-sort difference, which is pinned.

## Verification
Ground-truthed per filter against a real Jinja render: `wordwrap`
(basic wrapping at a given width, `break_long_words=false` keeping an
over-long word whole), `urlize` (`http://`, `www.`, a bare email, a
`mailto:` email, `trim_url_limit`, plain text with no links at all --
confirming it's left unchanged), `pprint` (a list, a bare string, a
dict with out-of-order keys, a nested dict). 9 new tests in
`TestGingerEval.pas`.

Full suite: 558 tests, 0 unfreed memory blocks.

## Consequences
- The filters-parity sweep (ADR-0042-0047) is now complete: every
  filter named across groups A-F is implemented, each ground-truthed
  against a real Jinja render rather than reasoned from memory or
  documentation alone.
- Three filters (`wordwrap`, `urlize`, `pprint`) carry explicitly
  documented, accepted gaps vs. upstream rather than full parity --
  this was the deliberate point of leaving them last, not an oversight
  discovered afterward. Revisit only if a real template exercises one
  of the named gaps (hyphen-breaking, paren-balancing, IP validation,
  `extra_schemes`, or `pformat`'s column-width line-wrapping) and the
  difference actually matters for that template.
