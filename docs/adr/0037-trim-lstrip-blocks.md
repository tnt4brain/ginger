# ADR-0037: `trim_blocks`/`lstrip_blocks`, and a trailing-newline fix they needed

## Status
Accepted (2026-10-25). Amends ADR-0004 (moves the trailing-newline strip).

## Context
The last open gap tracked for Ginger's Jinja-compatibility surface was real
Jinja's `trim_blocks`/`lstrip_blocks` `Environment` options. Both were
ground-truthed directly against a real `jinja2.Environment()` before any
code was written:

1. **`trim_blocks`** removes exactly one newline (one `"\r\n"` pair or a
   lone `"\n"`, counted as a single unit either way, never more)
   immediately after a `"%}"`/`"#}"` closer -- never after `"}}"`.
   `"{% if true %}\nX\n{% endif %}\n"` with `trim_blocks=True` renders
   `"X\n"`; `"{{ 1 }}\nX"` still renders `"1\nX"` (the newline after `"}}"`
   is kept). Only the *first* newline is removed, not a whole run of blank
   lines: `"{% if true %}\n\n\nX{% endif %}"` -> `"\n\nX"`.
2. **`lstrip_blocks`** removes the run of spaces/tabs (never newlines)
   immediately before a `"{%"`/`"{#"` opener, but only when that whole
   run, scanned backward in the raw source, reaches a newline or the very
   start of the source without hitting anything else -- the tag must be
   the only non-whitespace thing since the start of its line.
   `"{{ 1 }}    {% if %}"` is **not** stripped (the scan hits the previous
   tag's own `"}}"` first); `"    {% if %}"` at true line-start is.
3. **A `"+"` opts a specific tag out** of whichever of the two rules would
   otherwise apply to it: `"+%}"`/`"+#}"` keeps that tag's trailing
   newline even under `trim_blocks`; `"{%+"`/`"{#+"` keeps that tag's
   leading whitespace even under `lstrip_blocks`.
4. **`"+"` is recognized -- and *consumed* -- on `"{{"` too, unconditionally
   of either flag**, exactly like manual `"-"` whitespace control already
   is: `"{{+ \"a\" }}"` renders `'a'`, not a `TypeError` from unary-plus on
   a string, so it is never unary-plus/addition syntax, even on an output
   tag. It has no further *effect* there (`lstrip_blocks` never applies to
   `"{{"` regardless), but it is still stripped out of the tag's own
   expression text. On the **close** side `"+"` is recognized only for
   `"+%}"`/`"+#}"`, never `"+}}"` (`"{{ 1 +}}"` is a parse error -- the
   parser expects an operand after `"+"`, not a closer).
5. Both options are **Environment-level and applied at parse time**
   (`TGingerEnvironment.GetTemplate`'s own `GingerParseTemplate` call),
   not per-render like `DefaultAutoescape` (ADR-0023) -- changing them
   after a template is already cached has no retroactive effect, same
   caveat real Jinja has.

**A real, pre-existing bug surfaced almost immediately once `trim_blocks`
was implemented and exercised through the full render pipeline**, caught
by advisor, not by the initial test pass (which only exercised the lexer
in isolation and so never noticed): `GingerRenderTemplate` stripped a
single trailing newline from its own *rendered output*, at the end of
every call (ADR-0004 decision 6) -- not from the template *source*, which
is what real Jinja's `keep_trailing_newline=False` actually does, and at
a different time (before lexing, not after rendering). The two only ever
coincide when a template's very last line of *source* is a bare `"\n"`.
`trim_blocks` breaks that coincidence constantly, since its entire
purpose is to make a line consisting of nothing but a closing block tag
disappear from the output -- which routinely leaves some *other* line's
own newline sitting last in the rendered text instead. Ground-truthed
discriminator: `trim_blocks=True` on
`"{% for x in items %}\n{{ x }}\n{% endfor %}\n"` with `items=['a','b']`
renders `"a\nb\n"` in real Jinja; Ginger's old post-render strip ate the
last iteration's own `"\n"` instead, yielding `"a\nb"`. A second,
independent discriminator with no `trim_blocks` involved at all:
`"X{{ \"\n\" }}"` renders `"X\n"` -- a newline an *expression* produces is
never eligible for the strip either, since it was never part of the
source's trailing line.

## Decision

### `GingerLexer.pas`
- `GingerLex` gains two trailing-default parameters, `TrimBlocks` and
  `LstripBlocks: Boolean = False`.
- `ParseTag`'s single `RecognizePlus: Boolean` parameter splits into
  `RecognizePlusBefore`/`RecognizePlusAfter`, since fact 4 above needs
  *different* recognition on the two sides of `"{{"` specifically
  (`True`/`False`) where `"{%"`/`"{#"` always pass `True`/`True`.
- `SkipOneTrimBlocksNewline` (new nested procedure): consumes exactly one
  newline at `CurPos` -- a `"\r\n"` pair or a lone `"\n"`, counted as a
  single unit either way. A lone `"\r"` (not followed by `"\n"`) is not
  recognized -- see Consequences.
- `FindLstripBlocksSpan` (new nested function): scans the **raw source**
  backward from a `"{%"`/`"{#"` opener over spaces/tabs only, and reports
  whether that run reaches a newline or source-start -- this, scanning
  raw source rather than the lexer's own pending-text buffer, is what
  correctly reproduces fact 2's `"{{ 1 }}    {% if %}"` non-stripping case.
- Both new helpers are placed *after* `MatchesAt`/`FindCloser` in the
  nested-procedure block (FPC requires textual declaration order for
  nested procedures calling each other with no forward declaration --
  hit this as a real compile error first, fixed by reordering).
- The `{%`/`{#` lexing branches: `FlushText` is passed the lstrip-adjusted
  boundary when `LstripBlocks` and the span check both apply (and the
  tag isn't itself opted out via `PlusBefore`); after the closer,
  `SkipOneTrimBlocksNewline` runs when `TrimBlocks` applies and the tag
  isn't opted out via `PlusAfter`. The `"{{"` branch is unchanged in
  shape, just now passes `RecognizePlusBefore=True`/`RecognizePlusAfter=
  False` to `ParseTag`.

### `GingerTemplateParser.pas`
- `GingerParseTemplate` gains the same two trailing-default parameters,
  threaded straight into `GingerLex`.
- **`StripOneTrailingNewline` (new function)**: removes one trailing
  `"\r\n"` or lone `"\n"` from `Source`, called on `Source` *before*
  `GingerLex` ever sees it. This is the trailing-newline-strip fix: moving
  ADR-0004's `keep_trailing_newline=False` behavior from a post-render
  step on `GingerRenderTemplate`'s *output* to a pre-lex step on the
  *source*, matching real Jinja's own placement and timing exactly. Since
  every `{% include %}`/`{% import %}`/`{% extends %}` child re-enters
  `GingerParseTemplate` (via `TGingerEnvironment.GetTemplate`) with its
  *own* source, this runs once per template, at the right source, every
  time -- there is no nesting-order problem to get wrong here, unlike the
  bug it replaces.

### `GingerLoader.pas`
- `TGingerEnvironment` gains two public fields, `TrimBlocks`/
  `LstripBlocks: Boolean`, threaded into `GetTemplate`'s own
  `GingerParseTemplate` call.

### `GingerRender.pas`
- The old post-render single-trailing-newline strip at the end of
  `GingerRenderTemplate` is deleted outright (not relocated within this
  file -- it now lives entirely in `GingerTemplateParser.pas`, upstream of
  rendering).

## Tests
- `TestGingerLexer.pas`: 15 new cases covering facts 1-4 directly at the
  token level (basic trim; output-tag immunity; single-newline-only trim;
  CRLF; `+%}` opt-out; comment-tag trim; basic lstrip; lstrip blocked by
  preceding non-whitespace; `{%+` opt-out; `"+"` swallowed-but-inert on
  `"{{"`; `"+"` never recognized before `"}}"`; `"+"` consumed with both
  flags off, pinning it as *not* gated by either flag; a line-number
  accuracy case -- mutation-confirmed: removing `SkipOneTrimBlocksNewline`'s
  `Inc(Line)` leaves the later token on the wrong line; combined
  trim+lstrip; and manual `"-"` composing without double-effect).
- `TestGingerLoader.pas`: two environment-level cases confirming
  `TrimBlocks`/`LstripBlocks` set on `TGingerEnvironment` actually reach an
  **included** template's own `GetTemplate` call, not only a top-level
  one -- the second of the two is the exact shape
  (`"{% if true %}\nX\n{% endif %}\n"` through `{% include %}`, expecting
  `"X\n"`) that originally exposed the trailing-newline bug above before
  the fix in `GingerTemplateParser.pas` landed.
- `TestGingerRender.pas`: two new cases, both mutation-confirmed against
  the old post-render strip (re-adding that block made exactly these two,
  plus the loader test above, fail -- nothing else in the suite):
  - The `"a\nb\n"` for-loop discriminator from the Context section above.
  - `"X{{ \"\n\" }}"` -> `"X\n"`, confirming an expression-produced
    newline is never eligible for the strip.
  Also mutation-confirmed the other direction: calling `GingerLex`
  directly from `GingerParseTemplate`, bypassing `StripOneTrailingNewline`
  entirely, breaks the pre-existing `TestTrailingNewlineStripped` and
  nothing else.
- Full suite: 363 tests, 0 unfreed memory blocks.

## Consequences
- `trim_blocks`/`lstrip_blocks` are implemented to the exact shape real
  Jinja ground-truths to, including their `"+"` opt-out markers.
- **The single-trailing-newline strip (ADR-0004) now happens at the
  correct place and time**: once per template source, before lexing, not
  once per render call. This changes behavior for *every* template, not
  only ones using `trim_blocks`/`lstrip_blocks` -- any previously-existing
  template whose rendered output happened to end in a newline that was
  **not** the literal last character of its own source (most commonly: a
  trailing block tag like `{% endfor %}`/`{% endif %}` leaving some
  earlier line's `"\n"` last in the output) was being silently
  truncated by one character before this fix, and is not any more.
- **`"+"` is now consumed from tag content on `"{{"`/`"{%"`/`"{#"` and
  before `"%}"`/`"#}"`, unconditionally of `TrimBlocks`/`LstripBlocks`**
  (both default `False`) -- a template containing a bare
  `{%+ if true +%}` or `{{+ x }}` rendered differently before this ADR
  (the `"+"` was part of the tag's own content/expression text) than it
  does now (silently stripped, matching real Jinja's lexer-level
  behavior, which never gated this on the two Environment options
  either).
- **Known gap**: a lone `"\r"` (not part of a `"\r\n"` pair) is not
  treated as a newline anywhere in this ADR -- not by `trim_blocks`, and
  not by the trailing-newline strip. Ground-truthed: real Jinja
  normalizes `"\r\n"`, lone `"\r"`, and `"\n"` all to `"\n"` before
  lexing even begins (`Environment(trim_blocks=True).from_string(
  "{% if true %}\rX{% endif %}").render()` -> `'X'`;
  `Environment().from_string("x\r").render()` -> `'x'`). Ginger has no
  such normalization pass, so a template using old Mac-style lone-`"\r"`
  line endings will not get either behavior. Not implemented here -- no
  test exercises it, and no caller has asked for it.
