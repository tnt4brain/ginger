# ADR-0030: Greek final sigma, German `ß`, and Turkish `İ` are parity fixes, not an opt-in

## Status
Accepted (2026-10-25). Supersedes the unconditional-SpecialCasing
framing of ADR-0026's `ß` deviation and closes the Greek final-sigma
gap ADR-0029's Consequences logged. **Two corrections of wrong
framing/implementation reached the same day, both caught by
`advisor` rather than by the test suite**:
1. A first draft proposed gating both fixes behind a
   `Ctx.StrictUnicodeCasing` opt-in flag, defaulting off, on the
   theory that fixing them would make Ginger *more correct than
   Jinja* and should therefore need a safety valve. That theory was
   backwards: real Jinja's `|lower` **already** produces final sigma
   (`"ΟΔΟΣ"|lower` → `οδος`, ground-truthed), and real Jinja's
   `|upper`/`|capitalize` **already** expand `ß` (`'ß'.upper()` →
   `'SS'`, `'ßa'.capitalize()` → `'Ssa'`, both ground-truthed). Ginger
   not doing either is Ginger *lagging behind* Jinja, the same
   category as every other parity gap this project has closed on
   sight. Fixed unconditionally instead, the same way ADR-0025's dict
   `first`/`last` gap was closed without a flag.
2. A second draft's `Utf8Capitalize` implementation had a real bug the
   test suite's first version of its own tests couldn't catch, because
   both tests used an input (`"δΑΣ"`) that happened to give `|title`
   and `|capitalize` the same answer. `advisor` asked for the actual
   distinguishing input (`"ΑΣ"`) to be ground-truthed through both
   filters separately; it revealed `|capitalize` gave `"Ασ"` where
   real Jinja gives `"Ας"` — `Utf8Capitalize`'s remainder-lowering call
   couldn't see the first codepoint it had already stripped out, so a
   `Σ` immediately after it never got that codepoint as preceding
   context. Fixed in `Utf8Capitalize` itself (see Implementation); the
   corrected test pair is what ships here.
`advisor` also flagged that `İ` (Turkish dotted capital I under the
*default*, non-`tr`/`az` locale) is itself an unconditional
`SpecialCasing.txt` entry — this ADR's first draft wrongly called it
locale-conditioned and left it alone. It is folded into this ADR's
scope below, alongside a correction to `IsCaseIgnorableForFinalSigma`,
which a first draft approximated as "combining marks only" without
checking whether that practical-core choice was actually adequate;
probing real Python directly (the same method ADR-0029 used for `\s`)
showed several ordinary punctuation marks (`'`, `.`, `:`, middle dots,
curly quotes) are also case-ignorable and plausible in real text, so
they're included too (see Implementation).

## Context
ADR-0026 documented that Ginger's `Utf8UpperCase`/`Utf8LowerCase` use
only `unicodedata`'s simple 1:1 codepoint mapping, not Unicode's
length-changing `SpecialCasing.txt` rules, and named `ß` as the
consequence: `|upper` leaves it as `ß` instead of expanding to `SS`.
ADR-0029, while implementing `|capitalize`, found the same simple
mapping means `'ßa'|capitalize` gives `'ßa'` where real Jinja gives
`'Ssa'`, and separately logged Greek final sigma (`Final_Sigma` in
`SpecialCasing.txt`) as a second, unrelated unconditional gap:
`unicodedata` has no context-sensitive mapping at all, so Ginger's
`|lower` always produces plain `σ` (U+03C3) where real Jinja produces
word-final `ς` (U+03C2) when `Σ` is preceded by a cased letter and not
followed by one (the exact condition, and the ground-truth cases that
pinned it down after an initial wrong guess, are in ADR-0029's
Context — not re-derived here).

Both gaps share one trait that matters for this ADR: **neither is
locale-gated**. Real Jinja applies both on every render regardless of
any locale setting, because `str.lower()`/`str.upper()`/
`str.capitalize()` have no "classic Unicode, no SpecialCasing" mode to
opt out of. So closing them doesn't need a `Ctx.Locale` value or any
other switch — it's always correct to apply them, the same way fixing
a plain bug never needs a flag.

**`ß` has two distinct expansions depending on which filter calls
it**, re-confirmed directly rather than assumed from the first pass:
`'ß'.upper()` → `'SS'` (both letters uppercase); `'ßa'.capitalize()`
→ `'Ssa'` (titlecase `S` + lowercase `s`, not `SS`) — Python's
`str.capitalize()` uses a distinct titlecase-context mapping for the
leading `ß`, not the same `SS` its own `.upper()` would give. This
means the fix cannot be "teach `Utf8UpperCase` to expand `ß`→`SS` and
let `Utf8Capitalize` reuse it" — `Utf8Capitalize`'s first-character
step needs its own `ß`→`'Ss'` case, parallel to (but distinct from)
the existing Latin-digraph titlecase-override table, not an entry in
it (that table maps one codepoint to another single codepoint;
`ß`→`'Ss'` is one codepoint to two codepoints of *different* case).

**Final sigma's "cased letter"/"case-ignorable" context has no direct
property exposed by `unicodedata`** (confirmed by reading
`unicodedata.pas`'s `TUC_Prop` record: it has `Category`, `CCC`,
`WhiteSpace`, `HangulSyllable`, `NumericValue` — no `Cased` or
`Case_Ignorable` boolean anywhere, the same kind of gap ADR-0027 found
for `Soft_Dotted`). "Cased" is approximated from `Category` alone —
`Lu`/`Ll`/`Lt` (`UGC_UppercaseLetter`/`UGC_LowercaseLetter`/
`UGC_TitlecaseLetter`, values 0/1/2) — the practical core rather than
Unicode's full `Cased` property, which also covers a handful of
case-having symbol-category codepoints (circled Latin letters,
some Roman numerals) no European-language template is likely to
contain; not pursued further here, same discipline ADR-0029 used for
the Greek "prosgegrammeni" titlecase set.

**"Case-ignorable" needed an actual check, not just an assumption, to
get right** — a first draft of this ADR approximated it as "combining
marks (`Mn`) only," reasoning that nothing else would plausibly sit
next to a Greek sigma. `advisor` pointed out this was untested; probing
real Python directly (the same empirical method ADR-0029 used to
enumerate `\s`) found several ordinary punctuation marks are also
case-ignorable in a way that changes real output: `"ΑΣ'Β".lower()` →
`"ασ'β"` (apostrophe skipped, scan reaches the cased `Β` beyond it,
final sigma does *not* apply) versus `"ΑΣ'."` → `"ας'."` (apostrophe
and `.` both skipped, nothing cased found, final sigma *does* apply).
Unicode's actual `Case_Ignorable` derivation rule
(`DerivedCoreProperties.txt`) is itself simple and cheap to apply
exactly: general category in `{Mn, Me, Cf, Lm, Sk}`, plus a short,
enumerable list of explicit exceptions (the word-break
MidLetter/MidNumLet/Single_Quote punctuation). This ADR implements
that formula exactly for the gc-based part and ten explicit codepoints
most likely to appear in real text (apostrophe, period, colon, the
plain and Greek middle dots, Hebrew gershayim, curly single quotes,
one-dot leader, hyphenation point) rather than transcribing every
rare-script punctuation mark the full property also lists — still a
practical core, but a checked one, not a guessed one. **The two
ordinal indicators `ª`/`º` are deliberately NOT in this list** — a
first pass of the probe technique initially flagged them as
case-ignorable, but a discriminating follow-up probe (see Status)
showed they are `Cased` instead; they're handled in `IsCasedLetter`
below, not here.

**`İ` (Turkish dotted capital I) under the *default* locale is also
an unconditional `SpecialCasing.txt` gap**, not a locale-conditioned
one — a first draft of this ADR wrongly assumed otherwise and left it
alone. `SpecialCasing.txt` has three lines for U+0130: one with no
condition at all (`0130; 0069 0307; ...`, lowering to `i` + a
combining dot above, U+0307) and two locale-conditioned overrides for
`tr`/`az` specifically (`0130; 0069; ...; tr`/`az`, lowering to plain
`i`, one character, no dot). Ginger's `ApplyTurkishCasingException`
only ever handled plain ASCII `I`/`i`, never `İ` itself — under
`tr`/`az`, `İ` fell through to the *default* simple mapping, which
(per ADR-0026) already collapses it to plain `i`, coincidentally
matching the correct `tr`/`az` answer. Under the default locale,
though, that same simple mapping loses the dot entirely, where real
Jinja's `İ`.lower() keeps it as an explicit combining mark. This ADR
closes the default-locale case (unconditional, so no locale check
needed to turn it on) and is careful not to let it leak into `tr`/`az`
(where the existing, already-correct single-character answer must be
preserved) — see Implementation.

## Decision
Fix all three unconditionally in `Utf8UpperCase`/`Utf8LowerCase`/
`Utf8Capitalize`/`Utf8Title` — no `Ctx` field, no `Locale` value, no
opt-in of any kind (`İ`'s fix does consult `Locale`, but only to skip
itself under `tr`/`az`, where the existing answer is already correct
— it is not a new opt-in switch). `Utf8UpperCase` expands `ß`→`SS`;
`Utf8LowerCase` applies the final-sigma `σ`/`ς` choice in place of its
current always-`σ` mapping, and expands `İ`→`i`+combining-dot outside
`tr`/`az`; `Utf8Capitalize` gets its own `ß`→`'Ss'` case alongside its
existing digraph-titlecase override, and is changed to lower its
remainder *with* the original first codepoint as context (see
Implementation) so it gets final-sigma correctness right rather than
inheriting it for free — a first draft of this ADR claimed the "for
free" inheritance before actually checking, and `Utf8Capitalize`'s
existing architecture (first codepoint handled separately from the
rest) turned out not to support it without a change; `Utf8Title`
genuinely does inherit both `ß` and final-sigma fixes for free through
its own existing delegation to `Utf8UpperCase`/`Utf8LowerCase` per
word, which is also exactly why final sigma's context resets at each
word boundary for `|title` but spans the whole remainder for
`|capitalize` — a real asymmetry, ground-truthed and pinned by
separate tests for each filter, not assumed identical.

This closes ADR-0026's `ß` and `İ` deviations, so that ADR's own text
(not just this one) gets a Consequences amendment pointing here — the
same "amend, don't write a new ADR for citing it" pattern ADR-0025
used.

## Implementation
- `GingerUtf8.pas`:
  - `IsCasedLetter(Cp: Cardinal): Boolean` — `Cp = $00AA` or `$00BA`
    (the two ordinal indicators, `Cased` by explicit exception, not by
    category), else `GetProps(Cp)^.Category` in `[UGC_UppercaseLetter,
    UGC_LowercaseLetter, UGC_TitlecaseLetter]`.
  - `IsCaseIgnorableForFinalSigma(Cp: Cardinal): Boolean` — `Category`
    in `[UGC_NonSpacingMark, UGC_EnclosingMark, UGC_Format,
    UGC_ModifierLetter, UGC_ModifierSymbol]`, or one of ten explicit
    codepoints (`'`, `.`, `:`, `·`, Greek ano teleia, Hebrew gershayim,
    curly single quotes, one-dot leader, hyphenation point) —
    Unicode's actual `Case_Ignorable` derivation rule, not a guessed
    subset of it (see Context). `ª`/`º` are deliberately excluded here
    — they live in `IsCasedLetter` instead.
  - `NeedsFinalSigma(const W: UnicodeString; I: Integer; PrecedingCp:
    Cardinal): Boolean` — given the pre-case-mapping decoded run `W`
    and a position `I` where `W[I] = $03A3` (`Σ`), scans backward from
    `I - 1` skipping case-ignorable codepoints until it finds a cased
    letter (→ `True`) or runs off the start of `W`, in which case it
    consults `PrecedingCp` (0 = no preceding context) instead of
    defaulting straight to `False` — this is what lets
    `Utf8Capitalize` seed context from a first codepoint that isn't
    part of `W` itself (see its own entry below); then scans forward
    from `I + 1` the same way to decide "followed by a cased letter";
    the function's result is `PrecededByCased and not
    FollowedByCased`.
    Operates on the original, not the lowercased, string — the
    context is defined on the input being cased, not its output,
    confirmed against upstream by the `"ΑΣ".lower()` → `"ας"` case in
    ADR-0029 (the preceding `Α` is still uppercase in the string being
    scanned, not yet lowered).
  - `Utf8MapCase`'s two near-duplicate "decode run, apply locale
    exception, case-map, append" blocks (the invalid-byte branch and
    the trailing-run branch) are factored into one local function,
    `MapCaseRun`, since both now need the same two extra steps (final
    sigma, `ß` expansion) and duplicating either would just invite the
    two copies to drift. `MapCaseRun`:
    1. Decodes the run (`W := Utf8ToUnicodeString(...)`).
    2. Applies `ApplyCasingException` (unchanged, ADR-0027).
    3. Calls `CaseFunc(W, True, WRes)` (unchanged).
    4. If `not ToUpper`: for each `I` where `W[I] = $03A3`, overwrites
       `WRes[I]` with `$03C2` (`ς`) or leaves `$03C3` (`σ`) per
       `NeedsFinalSigma`. Stays 1:1 position-aligned — this step never
       changes length. Then, unless `NormLocale` is `'tr'` or `'az'`
       (where the existing single-character answer is already
       correct), rebuilds `WRes` to replace every `İ` (`$0130`) with
       `'i'` + `$0307` (combining dot above) — this step can change
       length, so it's a rebuild, not an in-place overwrite.
    5. If `ToUpper`: rebuilds `WRes` as a fresh string, copying
       `WRes[I]` through unchanged except where `W[I] = $00DF` (`ß`),
       which contributes the two characters `'SS'` instead.
    6. Returns `UnicodeStringToUtf8(WRes)`.
  - `Utf8Capitalize`: before falling back to `Utf8UpperCase` on the
    first codepoint, checks `FirstCp = $00DF` and sets `FirstPart :=
    'Ss'` directly (plain ASCII, no codepoint decoding needed) when
    it is — a third branch alongside the existing digraph-override
    branch and the plain-uppercase fallback, not a change to either.
    An intermediate version of this fix tried to preserve Final_Sigma
    context by lowering `Copy(S, 1, CharLen) + RestPart` together,
    then stripping a prefix measured by lowering the first codepoint
    *alone* to get a byte count — `advisor` caught, before any test
    ran against it, that this breaks whenever the first codepoint's
    lowering depends on what follows it: Turkish `'I' + U+0307` lowers
    to a single `i` (dot deleted) when read together, but `'I'` alone
    lowers to `'ı'` (a different byte count) under the exact same
    locale, and Lithuanian `'I'` + a following combining accent gains
    an inserted dot only when the accent is present — isolating `'I'`
    for the length measurement misses both, corrupting output by
    eating into the next real character. The shipped fix instead
    threads a `PrecedingCp: Cardinal` parameter through
    `Utf8MapCase`→`MapCaseRun`→`NeedsFinalSigma` (0 = no preceding
    context), used *only* to seed the Final_Sigma backward-scan when
    it runs off the very start of the string being lowered — it is
    never passed into `ApplyCasingException` or `CaseFunc`, so the
    first codepoint is never re-cased for this purpose at all. The new
    `Utf8LowerCaseWithPrecedingContext(const S, Locale: string;
    PrecedingCp: Cardinal): string` wraps `Utf8MapCase` with this
    parameter and is used only by `Utf8Capitalize`, which calls it as
    `Utf8LowerCaseWithPrecedingContext(RestPart, Locale, FirstCp)` —
    `Utf8Title` deliberately keeps calling plain `Utf8LowerCase` with
    no seed, since it must keep resetting context at each word
    boundary (see Decision). Verified by two regression tests pinning
    exactly the two locale interactions that broke the intermediate
    version (Test strategy).
- `GingerUtf8.pas`'s top-of-file doc comment (currently says the
  simple mapping "does not apply Unicode's length-changing
  SpecialCasing rules... so those specific characters deliberately do
  not match upstream output") is corrected: `ß`, Greek final sigma,
  and `İ` under the default locale are now handled; Turkish/Azeri
  `I`/`i`/`İ`/`ı` under `Ctx.Locale = 'tr'/'az'` remain the one
  genuinely locale-conditioned case (ADR-0027), the only reason any
  locale check appears in this ADR's otherwise-unconditional fixes.
- `docs/adr/0026-utf8-aware-case-mapping.md`: Consequences amended
  with a line noting both the `ß` and `İ` deviations are **closed by
  ADR-0030 (2026-10-25)** — `Utf8UpperCase`/`Utf8Capitalize` now
  expand `ß`; `Utf8LowerCase` now expands `İ` outside `tr`/`az`; the
  original 1:1-mapping limitation remains accurate for every other
  `SpecialCasing.txt` entry this project hasn't separately closed.

## Test strategy
Ground-truthed first, same discipline as ADR-0029: `"ΟΔΟΣ"|lower` →
`"οδος"`, `"Σ"|lower` → `"σ"`, `" Σ"|lower` → `" σ"`, `"ΑΣ"|lower` →
`"ας"`, `"ΑΣ'Β".lower()` → `"ασ'β"`, `"ΑΣ'."` → `"ας'."`,
`"ΑΣ"|title` → `"Ασ"`, `"ΑΣ"|capitalize` → `"Ας"`, `'ß'.upper()` →
`'SS'`, `'ßa'.capitalize()` → `'Ssa'`, `'İ'.lower()` → `'i' + U+0307`
— every one of these run against real Jinja/Python before the
matching test was written, not after (the `|capitalize` bug described
in Status was found exactly because the first version of this test
pair used an input that hadn't been ground-truthed to actually
distinguish the two filters).
- `TestLowerAppliesFinalSigmaAtWordEnd`,
  `TestLowerGivesPlainSigmaAtWordStart`,
  `TestLowerAppliesFinalSigmaBeforeNonCasedChar`,
  `TestLowerSkipsCaseIgnorableWhenScanningForward`: the four
  ground-truthed `Σ` cases above, the last one specifically pinning
  that a case-ignorable character gets skipped *through* (scan
  continues and can still find a cased letter beyond it), not just
  treated as "not cased" on its own.
- `TestTitleResetsFinalSigmaContextAtWordStart` (renamed from
  `TestTitleAppliesFinalSigmaWithinWord` — the original name was
  backwards: the test demonstrates final sigma does NOT apply, since
  `|title` resets context at each word's own first character),
  `TestCapitalizeAppliesFinalSigmaAcrossRemainder`: the same input,
  `"ΑΣ"`, through each filter, asserting their genuinely *different*
  outputs (`"Ασ"` vs `"Ας"`) — this is the pair that caught the
  `Utf8Capitalize` bug once rewritten to actually distinguish the two
  filters instead of using an input where they happened to agree.
- `TestUpperExpandsSharpSToSS`, `TestCapitalizeExpandsSharpSToSs`: the
  two distinct `ß` expansions, pinned separately since one is not a
  substitute test for the other.
- `TestLowerLeavesSharpSUnchanged`: `|lower` on `ß` stays `ß` (it's
  already lowercase; nothing to fix here), a regression guard so a
  future change to the `ToUpper` branch can't accidentally start
  touching the `ToUpper = False` path too.
- `TestUtf8LowerAppliesSpecialCasingForDottedI` (renamed from the
  ADR-0026-era `TestUtf8LowerDoesNotApplySpecialCasingForDottedI`,
  which pinned the old deviation): `İ`'s default-locale expansion.
- `TestTurkishLocaleDottedICapitalLowersWithoutExtraDot`: `İ` under
  `Ctx.Locale = 'tr'` stays the single character `i` — a regression
  guard so the new unconditional expansion never leaks into the
  locale it must stay out of.
- `TestTurkishLocaleCapitalizeRemainderStillAppliesIBeforeDotException`,
  `TestLithuanianLocaleCapitalizeRemainderStillInsertsDotAboveBeforeAccent`:
  pin the two locale interactions the intermediate (lower-together-
  then-strip-prefix) `Utf8Capitalize` fix corrupted, confirming the
  shipped `PrecedingCp`-seeding approach doesn't repeat that bug.
- Every existing `|lower`/`|upper`/`|title`/`|capitalize` test must
  keep passing unchanged — this ADR fixes gaps, it does not change any
  previously-correct output.

## Consequences
`|lower` on Greek text now matches real Jinja exactly for the
`Final_Sigma` condition; `|upper` and `|capitalize` on `ß`, and
`|lower` on `İ` outside `tr`/`az`, now match real Jinja exactly. All
three were previously-documented, previously-accepted deviations
(ADR-0026, ADR-0029) that are now closed, not new behavior changes
someone opted into — any template exercising these characters starts
matching upstream today, without any template author doing anything.

`IsCaseIgnorableForFinalSigma` implements Unicode's actual
`Case_Ignorable` derivation rule (general category set plus a short
explicit list), not a guessed subset — but the explicit list is still
only the dozen codepoints judged likely to appear in real template
text (see Context), not a transcription of every rare-script
punctuation mark the full property also lists. A Greek sigma adjacent
to one of those uncovered codepoints could still get the wrong
final-sigma choice. Not tested or fixed here — flagged as the same
kind of assumption ADR-0029 already made about ligature rarity, not
confirmed against real template corpora.

`IsCasedLetter`'s `Lu`/`Ll`/`Lt`-plus-`ª`/`º` scope still doesn't cover
the handful of other symbol-category codepoints (circled Latin
letters, some Roman numerals) that Unicode's actual `Cased` property
also includes. Discovered only while probing real Python to check the
`Case_Ignorable` scope above (those codepoints initially looked like
false positives for case-ignorability before a discriminating probe
pair — `"ΑΣª".lower()` vs `"ªΣ".lower()` — showed they're actually
`Cased`, not ignorable, and were moved into `IsCasedLetter`) — not
pursued further for the rest of that symbol set, same "practical core"
reasoning, flagged here rather than silently dropped.

The ~30 Greek "prosgegrammeni" titlecase codepoints and the
unconditional typographic ligatures ADR-0029 flagged remain
unimplemented; this ADR closes the three gaps named in its title and
no others.

The Lithuanian-locale first-char/rest-separately interaction
ADR-0029's Consequences documented for `Utf8Title` is unaffected by
this ADR — final sigma, `ß`, and `İ` are either locale-independent or
(for `İ`) explicitly excluded from the one locale where the
interaction would matter, and plug into `Utf8Title`'s existing
per-word call sites without changing that separately-tracked
limitation. For `Utf8Capitalize`, this ADR's context-preserving fix changes *how*
the first codepoint is involved: it is cased exactly once (via the
existing digraph/`ß`/plain-uppercase branches), and separately passed
as a raw `PrecedingCp` value — never re-cased — purely to seed the
remainder's Final_Sigma scan. This does not close the Lithuanian
interaction ADR-0029 logged (a following combining dot above still
can't reach `ApplyLithuanianCasingException`'s `After_Soft_Dotted`
check through this path), but changes the shape of the code around it
enough that a future attempt to close that gap should re-read
`Utf8Capitalize` fresh rather than assume ADR-0029's original
description of its structure still matches exactly.
