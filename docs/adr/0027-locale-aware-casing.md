# ADR-0027: `Ctx.Locale` adds Turkish/Azeri and Lithuanian casing exceptions

## Status
Accepted (2026-10-25). Absorbed the former ADR-0028 (Lithuanian, split
out at first, then merged back in here once it turned out the two
always get read/cited together) -- ADR-0028 no longer exists as a
file; that number is retired, not reused.

ADR-0031 (2026-10-25) adds a fourth recognized value, `'nl'` (Dutch
"ij" digraph title-casing) -- unlike every value this ADR defines,
`'nl'` is a **deliberate divergence from Jinja2**, not a parity fix,
and only affects `|title`/`|capitalize`. See ADR-0031 for the full
reasoning; this ADR's own Context/Decision below are unchanged and
describe only the tr/az/lt parity exceptions.

## Context
ADR-0026 confirmed that Ginger's `|upper`/`|lower` match real Jinja's
locale-independent default: plain ASCII `'i'|upper == 'I'` and
`'I'|lower == 'i'`, not Turkish `'İ'`/`'ı'`. The user then asked for the
*opposite* of what that test checks: in Turkish, `'I'` should lower to
dotless `'ı'` (U+0131) and `'i'` should upper to dotted `'İ'` (U+0130) -
the classic "Turkish I problem" exception from Unicode's
`SpecialCasing.txt` (condition `tr`), deliberately different from the
locale-independent default. Immediately after, the user asked to
"bring Lithuanian in too" - a second, separate locale-conditioned rule
set from the same file.

This has no upstream Jinja equivalent to match or deviate from: real
Jinja's `|upper`/`|lower` compile straight to Python's `str.upper()`/
`str.lower()`, neither of which takes a locale argument - Python
handles this case (when it needs to at all) through the separate
`locale` module, not through `str`'s own methods. So this ADR is a
deliberate Ginger-only extension, not a gap-closing fix.

`unicodedata.UnicodeToUpper`/`UnicodeToLower` (ADR-0026) have no locale
parameter at all, so neither exception can be requested from them -
each has to be applied as a substitution Ginger does itself,
before/after calling into that unit.

### Turkish/Azeri (`tr`/`az`)
Read directly from the Unicode Character Database's own
`SpecialCasing.txt` (`https://www.unicode.org/Public/UCD/latest/ucd/SpecialCasing.txt`,
fetched and grepped this session rather than assumed from memory -
`SpecialCasing-18.0.0.txt` per its own header) - it has four `tr`
lines, each with an identical `az` twin, so Azeri shares every one of
these exceptions exactly, not a separate rule set:
```
0130; 0069; 0130; 0130; tr; # LATIN CAPITAL LETTER I WITH DOT ABOVE
0307; ; 0307; 0307; tr After_I; # COMBINING DOT ABOVE
0049; 0131; 0049; 0049; tr Not_Before_Dot; # LATIN CAPITAL LETTER I
0069; 0069; 0130; 0130; tr; # LATIN SMALL LETTER I
```
(columns are Code; Lower; Title; Upper; Conditions). Line 1 says `İ`
(U+0130) lowers to plain `i` (not `i` + a combining dot, already
confirmed as a *separate*, non-Turkish-specific deviation in ADR-0026)
and stays itself when uppercased/title-cased - no change needed, since
default mapping already does that. Line 4 is the one unconditional
exception needed for uppercasing: `i` -> `İ`, always, under `tr`/`az`.
Lines 2 and 3 are the ones that make lowercasing context-sensitive,
not a flat substitution: line 3 says `I` lowers to `ı` only when
`Not_Before_Dot`; line 2 says a combining dot above (U+0307) lowers to
*nothing* (deleted) when it directly follows an `I`, under `tr`/`az`.
Together: `"I"` followed immediately by U+0307 lowers to a single
plain `i` (the `I` takes its ordinary non-Turkish default since the
condition fails, and the dot is deleted outright); any other `I`
lowers to `ı`. A commented-out line,
`# 0131; 0131; 0049; 0049; tr;` (dotless `ı` uppercasing to plain `I`),
confirms that direction needs no special rule at all - `unicodedata`'s
plain default mapping already does it (confirmed directly in ADR-0026's
own investigation).

### Lithuanian (`lt`)
Read from the same `SpecialCasing.txt`, under its own "Lithuanian"
heading:
```
0307; 0307; ; ; lt After_Soft_Dotted; # COMBINING DOT ABOVE

0049; 0069 0307; 0049; 0049; lt More_Above; # LATIN CAPITAL LETTER I
004A; 006A 0307; 004A; 004A; lt More_Above; # LATIN CAPITAL LETTER J
012E; 012F 0307; 012E; 012E; lt More_Above; # LATIN CAPITAL LETTER I WITH OGONEK
00CC; 0069 0307 0300; 00CC; 00CC; lt; # LATIN CAPITAL LETTER I WITH GRAVE
00CD; 0069 0307 0301; 00CD; 00CD; lt; # LATIN CAPITAL LETTER I WITH ACUTE
0128; 0069 0307 0303; 0128; 0128; lt; # LATIN CAPITAL LETTER I WITH TILDE
```
The file's own comments explain the intent: "Lithuanian retains the
dot in a lowercase i when followed by accents" - so lowercasing
`I`/`J`/`Į` (U+0049/004A/012E) immediately followed by a combining
mark that attaches *above* the base letter (the file's own comment
names "grave, acute, tilde above, and ogonek" as the accents
Lithuanian text uses, though ogonek is a loose example here, not a
literal case this condition fires on - see below) inserts an explicit
combining dot above (U+0307) before that mark, so the dot an ordinary
lowercase `i`/`j`/`į` carries isn't visually lost once the accent sits
on top of it (`More_Above`). The three precomposed capitals `Ì`/`Í`/`Ĩ`
(U+00CC/00CD/0128) hit the same problem unconditionally, since the
accent is baked into the single codepoint rather than a separate
combining mark, and so always decompose to three codepoints
(`i` + dot-above + the spacing accent) on lowering, not just under this
adjacency condition. Uppercasing runs the dot-adding in reverse:
deleting a combining dot above that directly follows a base letter
which itself carries one when lowercase (`After_Soft_Dotted`), since
uppercase letterforms don't carry the dot that distinguishes
dotted/dotless pairs.

`More_Above` is implemented against FPC's own data rather than a
hardcoded accent list: `unicodedata.GetProps(...)^.CCC` exposes the
real Unicode canonical combining class per codepoint, and "attaches
above the base letter" is exactly what combining class 230 ("Above")
means - confirmed empirically via a throwaway compiled probe that
grave/acute/tilde/dot-above all read back `CCC = 230`. **Ogonek
(U+0328) is not one of these** - the same probe reads it back as
`CCC = 202` ("Attached_Below_Left", like cedilla), confirmed against
`UnicodeData.txt`'s own field directly
(`0328;COMBINING OGONEK;Mn;202;NSM;...`). This isn't a contradiction
of the rule: ogonek never appears as a combining mark *following* `I`/
`J` in these six lines at all - it only appears pre-composed into the
base letter itself, as `Į` (U+012E), which is handled as its own case
in the table (the `012E; 012F 0307; ...; lt More_Above` line), not as
a following mark that would need `CCC = 230` to trigger anything. The
`CCC = 230` check is simply what `More_Above` *is*, read off real
Unicode data instead of transcribed from the file's own informal
comment.

`After_Soft_Dotted` is the one place this implementation deliberately
falls short of the full Unicode `Soft_Dotted` property: `PropList.txt`
lists it against ~30 codepoints, almost all mathematical, phonetic, or
subscript letterforms (`ⁱ`, `𝐢`, Cyrillic `і`/`ј`, modifier letters,
etc.) that no Lithuanian text uses:
```
0069..006A    ; Soft_Dotted # LATIN SMALL LETTER I..LATIN SMALL LETTER J
012F          ; Soft_Dotted # LATIN SMALL LETTER I WITH OGONEK
0249          ; Soft_Dotted # LATIN SMALL LETTER J WITH STROKE
0268          ; Soft_Dotted # LATIN SMALL LETTER I WITH STROKE
... (~25 more entries, mostly math/phonetic/subscript)
```
`unicodedata` exposes no `Soft_Dotted` property lookup at all
(confirmed by grepping the unit's source), so this would have to be a
hand-maintained list either way; the implementation covers only the
practical core `i`/`j`/`į` (U+0069/006A/012F), the three letters
Lithuanian's own rules (`0049`/`004A`/`012E` above, their lowercase
forms) are actually defined over.

### API shape
Chosen with the user from three options offered (a Context-level
locale flag, a per-call filter argument, or logging this as a future
gap instead of implementing it now): a `Ctx.Locale: string` field, the
same shape `Ctx.Autoescape` already uses - set once by the host
application/template author, read by every `|upper`/`|lower` call
during that render. The filter-argument option (`|upper('tr')`) would
have been more flexible (mixed-locale templates) but a bigger
filter-signature change with no upstream Jinja precedent for an
argument shaped like that; deferring was declined outright.

## Decision
`TGingerContext.Locale: string`, defaulting to `''` (every existing
template's behavior is unchanged byte-for-byte). Recognized values are
`tr`/`az`/`lt`, case-insensitive, with an optional `-REGION` or
`_REGION` subtag stripped first (e.g. `tr-TR`, `tr_TR`, `TR` all
normalize to `tr`, matching what a real locale API is more likely to
hand back than a bare lowercase code); any other value behaves
exactly like `''`.

`ApplyCasingException` is a locale-dispatching function, not a single
substitution: `tr`/`az` route to `ApplyTurkishCasingException`, `lt`
routes to `ApplyLithuanianCasingException`, any other value (including
`''`) is a no-op passthrough. `Utf8MapCase` takes the normalized
locale string directly rather than a `Turkish: Boolean` flag, so
adding a further locale later is a dispatch-table entry, not a new
parameter threaded through every caller.

`FilterUpper`/`FilterLower` move from the plain `TGingerFilterFunc`
registry to the eval-ctx one ADR-0022 introduced for `join` - not
because they need `Autoescape` (they don't use it, same as `join`
ignoring `Locale`), but because that's the existing opt-in mechanism
for a filter that needs something off `Ctx` beyond its own arguments.
`TGingerEvalCtxFilterFunc` itself gained a `Locale: string` parameter
rather than introducing a third filter-function type, widening it for
every registered eval-ctx filter rather than just the two that need it.
This is *not* because there's no existing-registration population to
protect - `GingerRegisterEvalCtxFilter` is public API, so a host
application could already have registered its own eval-ctx filter
under the old 5-parameter signature, and that registration now needs
updating. The honest reason this was accepted anyway: Ginger is
unpublished and pre-1.0 (no external callers exist yet to break), not
that the population was somehow smaller than ADR-0022's concern for
the plain signature.

`GingerUtf8.Utf8UpperCase`/`Utf8LowerCase` gain an optional `Locale`
parameter (default `''`). When it normalizes to a recognized value,
each maximal valid UTF-8 run is pre-processed (by
`ApplyCasingException`, returning a *new* string rather than
substituting in place, since the lowercasing rules can change length)
before being handed to `UnicodeToUpper`/`UnicodeToLower`. Every
substituted/produced character is already in its final case, so
`UnicodeToUpper`/`UnicodeToLower` leave the run's locale-affected
characters alone afterward and handle everything else in it normally
(Cyrillic, Latin accented letters, etc.) - the substitution never
rewrites an already-exception-cased letter or an unrelated combining
mark.

## Implementation
- `GingerContext.pas`: `Locale: string` field on `TGingerContext`,
  immediately after `Autoescape` (same visibility, same "lives on Ctx
  because direct `GingerRenderTemplate` callers bypass the
  environment" reasoning as ADR-0021).
- `GingerUtf8.pas`:
  - `ApplyTurkishCasingException(const W: UnicodeString; ToUpper: Boolean): UnicodeString`
    - the Turkish/Azeri substitution above, including the
    I-before-combining-dot context rule.
  - `IsAboveCombiningMark(C: WideChar): Boolean` - `GetProps(...)^.CCC
    = 230`.
  - `IsSoftDottedBase(C: WideChar): Boolean` - `C in
    [U+0069, U+006A, U+012F]` (i/j/į), the practical core described
    above, not the full ~30-entry property.
  - `ApplyLithuanianCasingException(const W: UnicodeString; ToUpper:
    Boolean): UnicodeString` - on uppercase, deletes a U+0307
    immediately following a soft-dotted base; on lowercase, inserts
    U+0307 before `I`/`J`/`Į` when the *next* character already in the
    string has `CCC = 230` (so this pass must run before
    `UnicodeToLower`, against the still-uppercase input - by
    construction it only ever reads characters it was handed, same as
    the Turkish helper), and unconditionally expands `Ì`/`Í`/`Ĩ` to
    three codepoints.
  - `NormalizeLocale` (lowercase, cut at `-`/`_`).
  - `ApplyCasingException(const W: UnicodeString; ToUpper: Boolean;
    const NormLocale: string): UnicodeString` - the dispatcher
    described above.
  - `Utf8MapCase(const S: string; CaseFunc: TUnicodeCaseFunc; ToUpper:
    Boolean; const NormLocale: string): string` - calls
    `ApplyCasingException` once per well-formed UTF-8 run when
    `NormLocale <> ''`, then feeds the result to `CaseFunc`
    (`UnicodeToUpper`/`UnicodeToLower`) exactly as before.
  - `Utf8UpperCase`/`Utf8LowerCase` gained the `Locale` parameter.
- `GingerFilters.pas`: `TGingerEvalCtxFilterFunc` gained `const Locale:
  string`; `FilterJoin` updated to the new signature (ignores it, same
  as it already ignores nothing - no behavior change); `FilterUpper`/
  `FilterLower` moved to this signature, registered via
  `GingerRegisterEvalCtxFilter` instead of `GingerRegisterFilter`, and
  pass `Locale` through to `Utf8UpperCase`/`Utf8LowerCase`.
- `GingerEval.pas`: the one eval-ctx filter dispatch call site (`TGingerFilter`
  evaluation in `GingerEvalExpr`) now passes `Ctx.Locale` alongside the
  `Ctx.Autoescape` it already passed.
- `GingerRender.pas`: `ImportModuleNamespace`'s throwaway `ModuleCtx`
  now copies `OwnerCtx.Locale` too, not just `OutermostBaseline` and
  the load chain - found by advisor before commit, same bug class
  ADR-0024 already fixed for `Autoescape`/`{% import %}`: without this,
  a module's own top-level code (and anything a `{% from import %}`
  pulls out of it) would always see `Locale = ''` regardless of what
  the importing template set. Unlike `Autoescape`, which copies the
  render-entry `OutermostBaseline` rather than the live value, `Locale`
  has no baseline concept at all (nothing sets it mid-render the way
  `{% autoescape %}` sets `Autoescape`), so it copies straight from
  `OwnerCtx`'s live value, the same way `CopyLoadChainFrom` does.

## Test strategy
Turkish/Azeri: `TestTurkishLocaleUpperLowerAppliesException`:
`Ctx.Locale := 'tr'` (and `'TR'`), `'i'|upper == 'İ'`,
`'I'|lower == 'ı'` - the exact opposite pairing from ADR-0026's
`TestUtf8UpperLowerUseDefaultNotTurkishLocaleCasing`, which continues
to pin the `Locale = ''` case unchanged.
`TestTurkishLocaleDoesNotAffectOtherLetters`: with `Locale = 'tr'`,
Cyrillic `привет|upper` is unaffected, and `İ`/`ı` fed back in as input
case exactly as they do under `Locale = ''` (the substitution doesn't
fire on them, only on plain ASCII `i`/`I`). `TestEmptyLocaleStillUsesDefaultCasing`
confirms a freshly-created `Ctx` really does default `Locale` to `''`
rather than assuming it.
`TestTurkishLocaleCapitalIBeforeCombiningDotLowersWithoutTheDot`: the
context-sensitive rule above - `'I'` + an unrelated combining mark
(U+0301, a negative control) still lowers to `'ı'` plus the untouched
mark, while `'I'` + U+0307 specifically lowers to a single plain `'i'`
with the dot deleted. `TestAzeriLocaleIsAcceptedLikeTurkish`:
`Ctx.Locale := 'az'` applies the same two exceptions.
`TestLocaleWithRegionSubtagIsNormalized`: `'tr-TR'` and `'tr_TR'` are
both recognized. `TestLocalePropagatesThroughImport`: a `{% set %}`
inside an imported module sees the importing template's `Ctx.Locale`
(the bug found and fixed before commit, described in Implementation).

Lithuanian, all with `Ctx.Locale := 'lt'`:
`TestLithuanianLowerInsertsDotAboveBeforeAccent`: `I` immediately
followed by a combining acute (U+0301, `CCC = 230`) lowers to `i` +
dot-above + acute (three codepoints), not plain `i` + acute.
`TestLithuanianLowerDoesNotInsertDotWithoutAFollowingAccent`: `I` with
no following combining mark lowers to plain `i`, same as
`Locale = ''` - the condition is adjacency-gated, not unconditional.
`TestLithuanianPrecomposedAccentedCapitalILowersUnconditionally`: `Ì`
(U+00CC) lowers to `i` + dot-above + grave (three codepoints) with no
adjacency condition to satisfy, since the accent is already part of
the one input codepoint.
`TestLithuanianUpperDeletesRedundantDotAboveAfterSoftDottedBase`:
lowercase `i` + U+0307 uppercases to plain `I` (the dot deleted, not
carried through as a separate combining mark on an uppercase base).
`TestLithuanianOgonekLetterLowersWithDotUnderMoreAbove`: `Į` (U+012E)
exercises the same `More_Above` adjacency check as the `I`/`J` branch,
both with and without a following accent.
`TestLithuanianUpperWithoutLtLocaleKeepsDotAbove`: a `Locale = ''`
control confirming the dot-deletion-on-uppercase rule doesn't fire
outside `lt`.

256/256 tests passing, 0 unfreed blocks
(`GingerTests.exe --all --format=plain --skiptiming`); also run
unchanged on Linux (Lazarus 4.6/FPC 3.2.2, under `xvfb-run`).

## Consequences
This is a documented Ginger-only extension with no upstream Jinja
behavior to match - a template relying on `Ctx.Locale := 'tr'`/`'lt'`
is not portable to real Jinja, which has no equivalent switch.

All four `tr` lines in `SpecialCasing.txt` are implemented for the one
adjacency Turkish/Azeri handles (`I` directly followed by U+0307), not
just the two unconditional substitutions - but that adjacency check is
not the same thing as the full context definition
`SpecialCasing.txt`'s header points to (Unicode Standard §3.13):
intervening combining marks of certain classes between `I` and the dot
are explicitly allowed for by that definition and are not handled
here, since Turkish text almost always uses the precomposed `İ`/`ı`
rather than a decomposed sequence in practice.

`IsSoftDottedBase` covers only `i`/`j`/`į`, not the full ~30-entry
`Soft_Dotted` property (mathematical, phonetic, and subscript
letterforms Lithuanian text doesn't use) - if a future locale's rules
turn out to depend on one of those other soft-dotted letters, this
list needs extending at that point, not now.

`IsAboveCombiningMark`'s `CCC = 230` check implements `More_Above`
generically (any above-attaching combining mark reads the same as
Lithuanian's own grave/acute/tilde, not a hardcoded three-item list),
but it only ever looks at the single character directly following
`I`/`J`/`Į` - same adjacency-only limitation as the Turkish `I`-before-
dot rule above, not re-solved here either. A fully decomposed sequence
like `I` + ogonek (U+0328, `CCC = 202`, not an above mark itself) +
acute (U+0301, `CCC = 230`) would not get a dot inserted, because the
character immediately after `I` is the ogonek, not the acute - the
check never looks past it to the mark that actually triggers
`More_Above`. In practice this doesn't bite: real Lithuanian text in
NFC form uses the precomposed `Į` (U+012E) rather than a decomposed
`I` + ogonek, and `Į` is handled directly as its own case in the
table, not through this adjacency check at all.

Moving `upper`/`lower` into the eval-ctx filter table means a host
application's own `GingerRegisterFilter('upper', ...)` override (if
any exists) is now silently shadowed, because `GingerLookupEvalCtxFilter`
is checked first at the one dispatch site in `GingerEval.pas` -
ADR-0022 already noted the identical hazard for any user filter
registered under the name `join`; this ADR extends it to `upper`/
`lower` as well. Same mitigation as ADR-0022: this is the same kind of
name collision as redefining any other builtin, not a new hazard this
ADR introduces on its own.

**Serbian/Croatian Latin digraph title-casing - logged, not
implemented** (per the user's "remember that Serbian Latin script has
lj -> Lj, nj -> Nj upcase mapping"): investigated this session and
found to be a *different kind* of gap than Turkish/Lithuanian. The
precomposed digraph codepoints already round-trip correctly through
Ginger's *existing*, locale-independent `|upper`/`|lower` - confirmed
with a throwaway compiled probe that `unicodedata.UnicodeToUpper`/
`UnicodeToLower` map `nj` (U+01CC) <-> `NJ` (U+01CA) via plain
`UnicodeData.txt` `SimpleUpperCase`/`SimpleLowerCase` data, not a
`SpecialCasing.txt` locale exception - so no locale rule is needed for
full upper/lowercase. What's specifically unimplemented is the
*titlecase* form - `Dž`/`Lj`/`Nj`/`Dz` (U+01C5/01C8/01CB/01F2, first
component capital only, distinct from both the all-caps
U+01C4/01C7/01CA/01F1 and all-lowercase U+01C6/01C9/01CC/01F3 forms;
confirmed as the complete general-category-`Lt` set relevant here by
scanning `UnicodeData.txt` directly - the only other `Lt` codepoints
at all are ~30 Greek "prosgegrammeni" letters, unrelated to this) -
which is blocked on a missing prerequisite: neither `unicodedata`
(confirmed by grepping the unit's source: no `UnicodeToTitle` function
exists at all) nor Ginger itself has any title-casing operation to
invoke, with or without a locale argument - a direct grep of
`src/GingerFilters.pas` confirms Ginger has no `|title` or
`|capitalize` filter at all, not even a locale-independent one.
Closing this gap means adding that filter primitive first (which
doesn't exist regardless of Serbian), then teaching it about these
four precomposed titlecase codepoints - out of scope for this ADR.
