# ADR-0029: `|title`/`|capitalize` filters, closing the Serbian digraph gap

## Status
Accepted (2026-10-25). Numbered 0029, not a reused 0028: the prior
ADR-0028 (Lithuanian) was merged into ADR-0027 and that number
retired (see ADR-0027's own Status line) specifically because it was
a thin split of one piece of work with no separable design decision
of its own. This slice has several real design decisions of its own
(the `|title`/`|capitalize` asymmetry, the titlecase-override table,
the Locale extension) and is new work, not a fragment of something
already written up elsewhere - it earns a new number rather than
reusing the vacated one.

## Context
Neither filter existed in Ginger at all. ADR-0027's Consequences
logged a specific reason this mattered: the Serbian/Croatian Latin
digraph title-casing item the user asked to "remember" (`lj -> Lj`,
`nj -> Nj`) was blocked on exactly this missing primitive - full
upper/lowercase of the precomposed digraph codepoints already worked
via `unicodedata`'s plain default mapping, but there was no title-case
operation anywhere in the stack to invoke for the `Lj`/`Nj` form
specifically. The user asked for `|title`/`|capitalize` "to nail the
casing issue."

Every claim below was ground-truthed against a real Jinja render
(`E:\Python`, `pip install jinja2`) rather than assumed from reading
`filters.py`/`markupsafe.py` - this ADR's own investigation turned up
two things reading source alone would have missed, and one place
the *first draft* of this ADR itself got wrong before the ground-truth
check caught it (see below).

**Upstream's actual implementations**, read directly from
`jinja2/filters.py`:
```python
def do_title(s):
    return "".join(
        [item[0].upper() + item[1:].lower()
         for item in _word_beginning_split_re.split(soft_str(s)) if item]
    )

def do_capitalize(s):
    return soft_str(s).capitalize()
```
`_word_beginning_split_re` is `([-\s({[<]+)` - word boundaries are runs
of `-`, whitespace, `(`, `{`, `[`, or `<` (confirmed by reading the
compiled pattern directly, not guessed). Because it's a capturing
group, `re.split` keeps each delimiter run as its own list item
alongside each word, and `do_title` applies the *same*
`item[0].upper() + item[1:].lower()` transform to delimiter items too
- a no-op there since none of those characters have case, but it
means `do_title`'s real behavior is "apply this transform to every
token the split produces," not "only to words," which matters for one
surprising case below. Python's `\s` inside that pattern was also
enumerated directly (`re.fullmatch(r'\s', chr(c))` over the BMP)
rather than assumed equal to Unicode's `White_Space` property: besides
ordinary ASCII whitespace it includes the ASCII information-separator
controls `$1C`-`$1F`, plus NBSP (`U+00A0`) and about a dozen other
non-ASCII space-separator codepoints (`U+2000`-`U+200A`, `U+2028`,
`U+2029`, `U+202F`, `U+205F`).

**The surprise this ADR had to ground-truth rather than assume:**
`do_title` and `do_capitalize` do *not* agree on how to case a
character whose titlecase form differs from its plain uppercase form
- the handful of precomposed digraph codepoints this ADR exists to
fix. Tested directly against real Python on the lowercase `lj` digraph
(U+01C9, "ljubav" - "love" in Serbo-Croatian, written with the
precomposed digraph):
```
"\u01c9ubav".upper()        -> U+01C7 (all-caps LJ form)
"\u01c9ubav".title()        -> U+01C8 (true titlecase Lj form)
jinja |title  on same input -> U+01C7 (matches .upper(), NOT .title()!)
jinja |capitalize on same   -> U+01C8 (matches .capitalize(), which
                                        itself uses the true titlecase
                                        mapping for the first char)
```
So `do_title`'s `item[0].upper()` really does call plain `.upper()`,
not `.title()`, per word - upstream's own `|title` filter gets this
one digraph "wrong" relative to what a linguist would call correct
title-casing, while `|capitalize` (which delegates to Python's
built-in `str.capitalize()`, itself implemented via Unicode's true
titlecase property for the first character) gets it "right." This is
a real, documented asymmetry in upstream itself, not a Ginger
invention - reproduced exactly rather than "fixed" to look more
sensible, per this project's standing rule of matching real behavior
over assumed-correct behavior.

**Found while ground-truthing the above, not initially expected:**
`'ßa'|capitalize` through a real Jinja render gives `'Ssa'`
(`"ßa".capitalize() == "Ssa"`, confirmed directly) - Python's
`str.capitalize()` uses the *full* `SpecialCasing.txt` mapping for its
first character (the length-changing `ß` -> `Ss` rule), not plain
`.upper()`. This means ADR-0026's already-documented `ß` deviation
(Ginger's simple 1:1 mapping leaves `ß` as `ß` under `|upper`/
`|lower`) now also surfaces under `|capitalize`'s first-character
step, which this ADR's `Utf8Capitalize` reuses `Utf8UpperCase` for -
`'ß...'|capitalize` in Ginger leaves the leading `ß` unchanged rather
than expanding it to `Ss`. A new instance of the same already-accepted
deviation, not one needing its own decision.

**Why `str.capitalize()`'s first character needs a titlecase table at
all, confirmed against `UnicodeData.txt`'s own title-mapping field**:
for ordinary letters, titlecase and uppercase are identical, so
`unicodedata`'s existing `UnicodeToUpper` is already correct for the
first character in the overwhelming majority of cases. The exceptions
are a small, closed set of digraph triples (all-caps / titlecase /
lowercase, three codepoints each) where the middle one is distinct:
```
01C4 DŽ / 01C5 Dž / 01C6 dž   (Croatian/Serbian/Slovak)
01C7 LJ / 01C8 Lj / 01C9 lj   (Croatian/Serbian)
01CA NJ / 01CB Nj / 01CC nj   (Croatian/Serbian)
01F1 DZ / 01F2 Dz / 01F3 dz   (Slovak/Czech)
```
plus roughly 30 Greek "prosgegrammeni" letters (iota-subscript
combinations used in scholarly editions of Ancient Greek, e.g.
U+1FBC) where the same pattern holds. `unicodedata` has no
`UnicodeToTitle` function at all (confirmed by grepping the unit's
source, same finding ADR-0027 already made) - this ADR builds the
Latin digraph table by hand from `UnicodeData.txt`'s own titlecase
field rather than adding a dependency, and deliberately does *not*
cover the Greek set, since no European language in everyday use needs
it (same "practical core, not the full property" choice ADR-0027 made
for Lithuanian's `Soft_Dotted`).

**Other European casing edge cases surveyed while answering the
user's question** (`SpecialCasing.txt`'s condition field has exactly
four distinct values: `tr`, `az`, `lt`, and `Final_Sigma` - confirmed
by listing every unique condition in the file, not guessed): no other
European language has a *locale-conditioned* `SpecialCasing.txt` entry
beyond the `tr`/`az`/`lt` ADR-0027 already covers. The one real,
*unconditional* (locale-independent, applies regardless of
`Ctx.Locale`) gap found: Greek final sigma (`Final_Sigma` condition).

The condition is **not** simply "at the end of a word" - this ADR's
own first draft described it that way and got it backwards, caught
only by ground-truthing it directly: a bare `Σ` with nothing before
it lowers to plain `σ`, not `ς` (`"Σ".lower() == "σ"`), and `Σ`
preceded by a space (still nothing *cased* before it) also lowers to
plain `σ` (`" Σ".lower() == " σ"`). But `Σ` preceded by a cased letter
and *not* followed by one lowers to `ς` (`"ΑΣ".lower() == "ας"`). So
the real condition (Unicode Standard §3.13's own definition, which
this project does not have the literal text of in front of it -
`SpecialCasing.txt` only names the condition, it doesn't spell out its
definition) is "preceded by a cased letter AND not followed by a
cased letter" (skipping case-ignorable characters in between on both
sides) - the *preceding* context matters at least as much as the
following one.

`unicodedata`'s simple mapping has no such before/after scanning at
all, so Ginger's `|lower` always produces plain `σ`, in every
position - a real, currently-unfixed parity gap, **logged here, not
closed**: fixing it needs a different shape of check than `tr`/`az`/
`lt` needed (those only ever look at one adjacent character; this
needs scanning in both directions past case-ignorable characters) -
a bigger, separate design question, out of this ADR's scope. It would
also affect `|title`/`|capitalize` the moment it's fixed for `|lower`,
since both lowercase the remainder of their input with the same
mechanism; `do_title` lowercases each word's `item[1:]` as a separate
slice per word (so the "preceded by" context resets at each word
boundary) while `do_capitalize` lowercases the single remaining slice
of the whole string (no word boundaries at all) - the two filters'
"preceded by" context genuinely differs, so ground-truth each
separately if that gap is ever closed, not just `|lower`.

German `ß` → `SS` (unconditional, also in `SpecialCasing.txt` with no
condition at all) remains the already-documented ADR-0026 deviation,
not newly found - see above for how it also now surfaces under
`|capitalize`. A handful of unconditional typographic ligatures
(`ﬀ`/`ﬁ`/`ﬂ`/`ﬃ`/`ﬄ`, Latin; a few Armenian ones) also expand on
uppercasing per `SpecialCasing.txt`; this ADR doesn't implement them,
on the (unverified) assumption that real-world European-language
template input rarely contains these as literal precomposed ligature
codepoints rather than the equivalent plain letter sequence - flagged
here as an assumption, not confirmed against actual template corpora.

The Dutch "ij" digraph title-casing convention (capitalizing both
letters as "IJ" at a word's start) is *not* a `SpecialCasing.txt`
entry at all - it's an orthographic convention about two ordinary
ASCII letters, not a Unicode casing rule, and ground-truthed as out of
scope for the same reason real Jinja's own `|title` doesn't handle it
either: `"ijssel"|title` was rendered through a real Jinja environment
and gives `"Ijssel"`, not the linguistically-expected `"IJssel"`.

## Decision
Add `Utf8Capitalize`/`Utf8Title` to `GingerUtf8.pas`, registered as
`capitalize`/`title` eval-ctx filters (need `Ctx.Locale`, same
mechanism ADR-0027 used for `upper`/`lower`). Match upstream's
`do_title`/`do_capitalize` behavior as closely as practical, including
the asymmetry above: `Utf8Title` uses plain uppercase for each word's
first character (no titlecase table); `Utf8Capitalize` uses the
titlecase override table for the whole string's first character.
`Locale` is threaded through both as a further Ginger-only extension
beyond upstream (which has no locale parameter for either filter at
all), for the same consistency reason ADR-0027 gave for `upper`/
`lower`.

Word-splitting in `Utf8Title` covers ASCII delimiters (including the
`$1C`-`$1F` controls) at the byte level; the non-ASCII members of
Python's `\s` (NBSP and the other space-separator codepoints above)
are explicitly *not* covered - a documented, pinned limitation, not
silently matched or silently dropped. Greek final-sigma and the
ligature/digraph set beyond the four Latin triples above are also
explicitly *not* part of this decision - logged as open gaps in
Consequences, not silently deferred.

## Implementation
- `GingerUtf8.pas`:
  - `GetTitlecaseOverride(Cp: Cardinal): Cardinal` - the four-triple
    table above; returns `0` ("no override, use plain uppercase") for
    every other codepoint.
  - `Utf8Capitalize(const S, Locale: string): string` - decodes the
    first codepoint, uses the override table if it applies, else
    `Utf8UpperCase` on just that codepoint; lowercases the rest via
    `Utf8LowerCase`. Both locale-aware, same as ADR-0027's helpers.
  - `IsTitleDelimByte(B: Byte): Boolean` - `-`, the ASCII whitespace/
    control bytes Python's `\s` matches (space, tab, LF, VT, FF, CR,
    `$1C`-`$1F`), `(`, `{`, `[`, `<`. Byte-level, not codepoint-level:
    every one of these delimiters is ASCII, and no UTF-8 continuation
    or lead byte (`$80`-`$FF`) ever collides with an ASCII byte value,
    so scanning raw bytes for delimiter runs is safe without decoding
    - only the per-token case-mapping step needs to be codepoint-aware,
    and only the non-ASCII `\s` members (explicitly out of scope, see
    Decision) would need a codepoint-level scan instead.
  - `Utf8Title(const S, Locale: string): string` - splits `S` into
    delimiter/non-delimiter byte runs (mirroring `re.split`'s
    capturing-group behavior: every run becomes its own token, delimiter
    runs included), applies "first codepoint uppercase (plain, no
    override), rest lowercase" to every token, concatenates.
- `GingerFilters.pas`: `FilterCapitalize`/`FilterTitle`, both eval-ctx
  filters. `FilterCapitalize` preserves `Safe` when the input already
  is (`Markup.capitalize()` wraps its result back in `Markup`,
  ground-truthed against a real autoescape render). `FilterTitle`
  always drops `Safe` (upstream's `re.split` returns plain `str`
  pieces even for `Markup` input, so nothing survives the round trip
  regardless of input - also ground-truthed). Both registered via
  `GingerRegisterEvalCtxFilter`, same as `upper`/`lower`/`join`.

## Test strategy
`TestCapitalizeUppersFirstCharLowersRest`,
`TestTitleUppersFirstCharOfEachWord`,
`TestTitleSplitsOnHyphenAndBracketDelimiters` (hyphens and brackets as
delimiters, and the apostrophe-is-not-a-delimiter case; the separate
`<`-as-delimiter case is covered by
`TestCapitalizePreservesSafeButTitleDropsIt`'s `"<b>...</b>"` input,
not here): basic parity.
`TestCapitalizeUsesTrueTitlecaseForDigraph`/
`TestTitleUsesPlainUppercaseForDigraphNotTitlecase`: the asymmetry
above, on the `lj` digraph specifically - this is the Serbian item's
actual regression test.
`TestCapitalizePreservesSafeButTitleDropsIt`: both halves of the Safe
asymmetry, in one test, ground-truthed against a real autoescape
render.
`TestCapitalizeAppliesLocaleToFirstChar`: the Ginger-only `Locale`
extension (`'i'|capitalize` under `tr` gives `'İstanbul'`).
`TestCapitalizeOnEmptyStringReturnsEmpty`: empty-string bounds check
for both filters.
`TestTitleDoesNotTreatNonAsciiSpaceAsADelimiter`: pins the *current*
(non-upstream-matching) output for NBSP, per the documented limitation
above, so a future fix has a test to flip rather than a silent gap.

266/266 tests, 0 unfreed blocks.

## Consequences
Closes the Serbian/Croatian digraph title-casing item logged in
ADR-0027's Consequences: `"ǉubav"|capitalize` now correctly gives
`"Ljubav"` (true titlecase `Lj`, not all-caps `LJ`). `|title` on the
same input deliberately still gives the all-caps form, matching
upstream's own (surprising, but real) behavior rather than "fixing"
it to look more linguistically correct than upstream itself is.

`|capitalize` now also carries ADR-0026's documented `ß` deviation
(leaves `ß` as `ß` instead of expanding to `Ss`), a new surface for an
already-accepted gap, not a new gap.

**Greek final sigma (`Final_Sigma`) is a real, confirmed,
unconditional parity gap, found while answering the user's broader
question about European casing edge cases - logged here, not fixed.**
It affects `|lower` today, and would need to affect `|title`/
`|capitalize` too the moment it's fixed, since both reuse the same
lowercasing step for everything after the first character (see
Context for why their "preceded by" contexts differ and must be
ground-truthed separately, not assumed identical). Unlike `tr`/`az`/
`lt`, this isn't locale-gated at all: real Jinja applies it to every
render regardless of `Ctx.Locale`, so Ginger's output diverges from
upstream unconditionally on Greek text containing `Σ`, not just under
an opt-in extension. Fixing it needs scanning in both directions past
case-ignorable characters (see Context's exact condition) - a bigger,
separate design question, not a drop-in addition to
`ApplyCasingException`'s existing single-adjacent-character shape.

The ~30 Greek "prosgegrammeni" titlecase codepoints and the
unconditional typographic ligatures (`ﬀ`/`ﬁ`/`ﬂ`/etc., Armenian ones)
remain unimplemented, same "practical core" reasoning as Lithuanian's
`Soft_Dotted` - assumed, not confirmed, not to matter for real-world
European-language templates.

Non-ASCII members of Python's `\s` (NBSP `U+00A0` and about a dozen
other space-separator codepoints) are not treated as `|title` word
delimiters - `"hello\u00a0world"|title` gives `"Hello\u00a0world"` in
Ginger (NBSP mid-token, second word not capitalized) where upstream
gives `"Hello\u00a0World"`. Pinned by
`TestTitleDoesNotTreatNonAsciiSpaceAsADelimiter` rather than left as a
silent, untested gap; fixing it means switching `Utf8Title`'s
delimiter scan from byte-level to codepoint-level for this one check.

The Dutch "ij" digraph title-casing convention is explicitly *not* a
gap relative to upstream - real Jinja's own `|title` doesn't handle it
either, confirmed by ground-truth, so there's nothing to match here.

With `Ctx.Locale := 'lt'`, `Utf8Capitalize`/`Utf8Title` process the
first codepoint and the rest of the string as two separate
`Utf8UpperCase`/`Utf8LowerCase` calls - so a combining dot above
(U+0307) immediately following a soft-dotted first character never
reaches `ApplyLithuanianCasingException`'s `After_Soft_Dotted` check
(which needs to see the base letter and the following dot together),
and the dot survives uppercasing where plain `|upper` on the same two
characters would delete it. Not tested or fixed here - a narrow
interaction between two ADRs' mechanisms, logged in case it matters
later.

`capitalize`/`title` join `upper`/`lower`/`join` in the eval-ctx filter
table, so the same host-application-filter-shadowing hazard ADR-0022/
ADR-0027 already documented for those names now also applies to
`capitalize`/`title` - no new hazard, same mitigation (this is the
ordinary consequence of redefining any builtin name).
