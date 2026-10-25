# ADR-0031: Opt-in `|title` titlecasing and Dutch "ij" — deliberate divergences from Jinja2

## Status
Accepted (2026-10-25). Follows ADR-0030 (which closed Ginger's
remaining *parity* gaps against upstream) at the user's explicit
request for a separate, genuinely opt-in ADR covering behavior that
diverges from real Jinja2 **on purpose**, so an adopter can see
exactly what they're trading away from strict compatibility before
turning anything on. **Every default stays byte-identical to Jinja2**
— nothing in this ADR changes any template's output unless that
template's own `Ctx` opts in.

## Context
ADR-0029 found and documented a real, confirmed asymmetry upstream
itself: `|title` uses plain `.upper()` on each word's first character
(so the Serbian/Croatian Latin digraph `ǉ` title-cases to the all-caps
`Ǉ`, U+01C7), while `|capitalize` uses Python's true Unicode titlecase
mapping for its one character (`Ǉ` capitalizes to `ǈ`, U+01C8).
Ginger reproduced both exactly, including the "wrong" one, because the
point of parity work is matching upstream, not improving on it
unasked.

ADR-0029 also found Greek final sigma (`Final_Sigma`) and German `ß`
as separate `|lower`/`|upper`/`|capitalize` gaps; ADR-0030 closed those
as unconditional *parity* fixes once ground-truthing showed Ginger was
lagging upstream, not exceeding it. That same ground-truthing showed
`|title`'s per-word logic genuinely does match upstream on all three
(digraph, `ß`, final sigma) — `"ßa"|title` → `'SSa'`,
`"ΩΣ"|title` → `'Ωσ'`, both confirmed against real Jinja — so there
was nothing left in `|title` itself to call a parity gap.

**What's left is a real design choice some template authors may
actually want**: would they rather `|title` behave as if it called
`|capitalize` on every word? That's not what upstream does and never
will be (it's upstream's own documented behavior, not a bug), so
Ginger can only offer it as something a template author opts into,
never as a silent "improvement." Ground-truthed via a hand-written
oracle equivalent to upstream's own word-splitting
(`''.join(w.capitalize() for w in re.split(r"([-\s({\[<]+)", s) if
w)`), confirmed against the real digraph codepoints:
- `"ǉ"|title` (flag on) → `'ǈ'`, not upstream's `'Ǉ'`.
- `"ßa"|title` (flag on) → `'Ssa'`, not upstream's `'SSa'`.
- `"ΩΣ"|title` (flag on) → `'Ως'`, not upstream's `'Ωσ'` — `ας`/`ως`
  are ordinary Greek words, so this one isn't just a rare-digraph
  curiosity; a Greek-language template turning this flag on gets
  every two-letter-word-ending-in-sigma case fixed too, as a direct
  consequence of delegating to `|capitalize`'s own Final_Sigma-aware
  remainder lowering, not a separately-implemented rule.

**Separately, Dutch "ij" title-casing is a *language*-level choice,
not a character-level one** — ground-truthed that real Jinja's own
`|title` gives `"ijssel"` → `'Ijssel'` (plain first-letter-only
capitalization, the same generic rule it applies to every other
word), where standard Dutch orthography capitalizes the whole digraph:
`IJsselmeer`, not `Ijsselmeer`. This has no relationship to the
character-level titlecase question above (there's no single codepoint
involved — `i`+`j` are two ordinary ASCII letters, not a precomposed
digraph the way Serbian's `ǉ` is, though the rare precomposed `ĳ`
U+0133 exists too and is unaffected, see Implementation) and no
oracle exists to ground-truth it against (Python/Jinja has no Dutch
locale concept at all), so this ADR states the exact rule as its own
specification rather than reproducing an upstream or `unicodedata`
behavior: at the start of a `|title`/`|capitalize` word, an ASCII `i`
or `I` immediately followed by an ASCII `j` or `J` capitalizes both
letters (`IJ`) and lowercases everything after; everywhere else,
ordinary casing rules apply unchanged. This is gated the same way
Turkish/Lithuanian casing already is — `Ctx.Locale = 'nl'` — since it
is a property of the language being rendered, not of the filter being
called, unlike the titlecase question above.

## Decision
Two independent opt-ins, deliberately not combined into one flag since
they answer different questions (what should `|title` do with a word,
vs. what does Dutch orthography require):

1. **`Ctx.TitlecaseWords: Boolean`** (default `False`). When `True`,
   `Utf8Title` capitalizes each word by calling `Utf8Capitalize` on it,
   instead of its own plain-uppercase-first/lowercase-rest logic. This
   is defined as "`|title` behaves like `|capitalize` per word," not
   as a list of specific codepoints to override — whatever
   `Utf8Capitalize` does for a single string, `|title` now does for
   each of its words, so this flag automatically covers the digraph,
   `ß`, and Final_Sigma cases above with no separate code path for
   each.
2. **Dutch "ij" via `Ctx.Locale = 'nl'`**, read by both `Utf8Title` and
   `Utf8Capitalize` independently of the flag above — a template can
   set `Ctx.Locale = 'nl'` without `Ctx.TitlecaseWords` and get
   correct Dutch digraph casing without opting into the
   true-titlecase-per-word behavior at all, and vice versa.

Both leave every existing test unchanged — none of them sets
`Ctx.Locale = 'nl'` or `Ctx.TitlecaseWords := True` (some already set
`Ctx.Locale` to `'tr'`/`'az'`/`'lt'` for ADR-0027's unrelated,
already-accepted parity exceptions, which stay exactly as they were).
ADR-0029's digraph-stays-all-caps test
(`TestTitleUsesPlainUppercaseForDigraphNotTitlecase`) is the flag-off
guard for item 1 and is deliberately left as-is.

## Implementation
- `GingerContext.pas`: new `TGingerContext.TitlecaseWords: Boolean`
  field, zero-initialized to `False` like every other `Ctx` boolean.
  `ImportModuleNamespace` (`GingerRender.pas`) copies it onto
  `ModuleCtx` from the live `OwnerCtx`, the same shape `Locale` already
  uses there (ADR-0027's `Locale` copy was a real bug fixed only after
  being found; done correctly from the start here since the omission
  pattern is now a known failure mode to check for every time a new
  `Ctx` field is added).
- `GingerFilters.pas`: `TGingerEvalCtxFilterFunc` widened a second time
  (ADR-0027 widened it once already, for `Locale`) to add
  `TitlecaseWords: Boolean` as its last parameter. All five
  already-registered eval-ctx filters (`upper`, `lower`, `capitalize`,
  `title`, `join`) have their signatures updated to match — only
  `title` actually reads it, the same "accepted but unused" shape
  `Locale` already has on `join`/`upper`/`lower`. `GingerEval.pas`'s
  filter-dispatch call site passes `Ctx.TitlecaseWords` through.
- `GingerUtf8.pas`:
  - `Utf8Title` gains a `TitlecaseWords: Boolean = False` parameter.
    Per token: if `NormalizeLocale(Locale) = 'nl'` and the token starts
    with the Dutch "ij" digraph (see below), applies that regardless
    of `TitlecaseWords`; else if `TitlecaseWords`, the whole token is
    passed to `Utf8Capitalize(Token, Locale)` instead of the old
    plain-uppercase-first/lowercase-rest logic (harmless on a
    delimiter token, same as before — delimiter bytes have no case
    either way); else the original upstream-matching logic is
    unchanged.
  - `StartsWithDutchIJ(const S: string): Boolean` — a byte-level check
    (`S[1] in ['i','I']` and `S[2] in ['j','J']`), deliberately not a
    codepoint decode: real Dutch text spells this digraph with two
    plain ASCII letters, never with the precomposed `ĳ`/`Ĳ` (U+0133/
    U+0132), which already round-trips correctly through
    `unicodedata`'s ordinary 1:1 case mapping (ground-truthed:
    `'ĳssel'.upper()` → `'ĲSSEL'` in real Python) and must NOT be
    handled here too — this byte check simply never matches that
    codepoint's UTF-8 bytes, so there is no double-handling to guard
    against, only to confirm with a test.
  - Both `Utf8Capitalize` and `Utf8Title` apply the Dutch check first,
    before any of their existing branches (digraph override, `ß`,
    plain uppercase) — in `Utf8Capitalize`, a match produces `'IJ'`
    followed by `Utf8LowerCaseWithPrecedingContext` on the remainder,
    seeded with `PrecedingCp = $006A` (`'j'`) exactly the way the
    ordinary path seeds it with the real first codepoint, so a
    Final_Sigma character immediately after the digraph still sees
    correct preceding context.
  - Splitting a word on `-` (or any other `IsTitleDelimByte`) happens
    *before* either digraph check ever runs, which is what makes
    `"i-j"` behave correctly without any special-casing: `"i"` and
    `"j"` arrive at `StartsWithDutchIJ` as two separate one-codepoint
    tokens, each too short to match (`Length(S) >= 2` fails), so they
    fall through to ordinary per-token capitalization and never
    combine — `"i-j"|title` under `Ctx.Locale = 'nl'` stays `"I-J"`,
    exactly as the rule above specifies.

## Test strategy
Ground-truthed first wherever an oracle exists (the digraph/`ß`/
Final_Sigma cases, via the Python oracle function quoted in Context);
hand-specified and pinned by explicit tests for Dutch "ij", since no
oracle exists for it.
- `TestTitleWithTitlecaseWordsFlagUsesTrueTitlecaseForDigraph`: `"ǉ"`
  (lowercase digraph) under the flag gives `"ǈ"` (titlecase form),
  not upstream's all-caps `"Ǉ"`.
- `TestTitleWithTitlecaseWordsFlagExpandsSharpSLikeCapitalize`:
  `"ßa"|title` under the flag gives `"Ssa"`, not upstream's `"SSa"`.
- `TestTitleWithFlagOffStillExpandsSharpSLikeUpstream`: the flag-off
  guard for the previous test — same input, flag at its default
  `False`, still gives upstream's `"SSa"`.
- `TestTitleWithTitlecaseWordsFlagAppliesFinalSigmaPerWord`:
  `"ΩΣ"|title` under the flag gives `"Ως"`, not upstream's `"Ωσ"`.
  (The digraph case already has its own flag-off guard in ADR-0029's
  existing `TestTitleUsesPlainUppercaseForDigraphNotTitlecase`, left
  unchanged — not re-added here.)
- `TestDutchLocaleTitleCapitalizesIJDigraphAtWordStart`: `"ijssel"`
  under `Ctx.Locale = 'nl'` gives `"IJssel"`.
- `TestDutchLocaleTitleIsCaseInsensitiveOnTheIJDigraph`: `"IJSSEL"`
  and `"Ijssel"` under `Ctx.Locale = 'nl'` both give `"IJssel"`.
- `TestDutchLocaleTitleAppliesIJRuleToEveryWord`: `"ijs-ijzer"` under
  `Ctx.Locale = 'nl'` gives `"IJs-IJzer"`.
- `TestDutchLocaleTitleDoesNotCombineIJAcrossAHyphen`: `"i-j"` under
  `Ctx.Locale = 'nl'` stays `"I-J"`, confirming the digraph rule never
  reaches across a delimiter.
- `TestDutchLocaleTitleDoesNotApplyIJRuleMidWord`: `"bijna"` under
  `Ctx.Locale = 'nl'` stays `"Bijna"`, confirming the rule only fires
  at a word's own start.
- `TestDutchLocaleDoesNotDoubleHandlePrecomposedIJDigraph`: the
  precomposed `"ĳssel"` (U+0133) under `Ctx.Locale = 'nl'` gives
  `"Ĳssel"` (ordinary titlecase of the single precomposed codepoint,
  via the existing unconditional 1:1 mapping) — not `"IJssel"`,
  confirming `StartsWithDutchIJ` never matches this codepoint's bytes.
- `TestDutchLocaleCapitalizeAppliesIJRuleToo`: `"ijssel"|capitalize`
  under `Ctx.Locale = 'nl'` gives `"IJssel"`, confirming the Dutch rule
  applies to `|capitalize` independently of `|title` and of
  `Ctx.TitlecaseWords`.
- `TestTitlecaseWordsFlagWithoutDutchLocaleDoesNotApplyIJRule`: the
  independence check in the *other* direction — `Ctx.TitlecaseWords :=
  True` with `Ctx.Locale` left at its default `''` gives plain
  `"ijssel"|title` → `"Ijssel"` (via the opt-in oracle; happens to
  match upstream's own answer too, but for a different reason — the
  Dutch rule never runs at all here, since it isn't gated by this
  flag).
- `TestLocalePropagatesTitlecaseWordsThroughImport` (parallel to the
  existing `TestLocalePropagatesThroughImport`): an imported module's
  own top-level `|title` call honors the importing template's
  `Ctx.TitlecaseWords`, confirming `ImportModuleNamespace`'s new copy
  doesn't repeat ADR-0027's `Locale` omission bug.
- Every existing `|title`/`|capitalize`/`|upper`/`|lower` test must
  keep passing unchanged — this ADR adds opt-in behavior, it does not
  change any default output.

## Consequences
A template author who wants `|title` to behave like upstream's own
`|capitalize` per word, or who is rendering Dutch text and wants
correct "ij" digraph casing, now has an explicit, documented way to
ask for it — `Ctx.TitlecaseWords := True` and/or `Ctx.Locale := 'nl'`
— with every consequence of doing so spelled out above, rather than
guessing from source. Neither is upstream Jinja2 behavior and neither
ever will be; adopters who need strict byte-for-byte Jinja2
compatibility simply never touch either field, and nothing about their
templates' output changes by this ADR existing.

`Ctx.TitlecaseWords` only affects `|title`. It does not change
`|capitalize` (which already uses true titlecase per ADR-0029,
unconditionally — that was already a parity fix, not an opt-in) or
`|upper`/`|lower` (which have no per-word concept at all).

Dutch "ij" title-casing is deliberately scoped to the two-ASCII-letter
sequence only — it does not extend to any other historical Dutch
digraph convention, and does not attempt to detect "ij" that isn't at
a word's start (upstream's own word-splitting, which this ADR reuses
unchanged, already defines what "word start" means).

The Serbian/Croatian/Czech/Slovak digraph table (`GetTitlecaseOverride`,
ADR-0029) and the Case_Ignorable/Cased approximations (ADR-0030) are
reused as-is by `Ctx.TitlecaseWords`'s delegation to `Utf8Capitalize`
— this ADR adds no new Unicode-property approximations of its own, it
only changes *when* the existing ones get applied to `|title`.
