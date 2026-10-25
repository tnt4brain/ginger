# ADR-0015: Manual whitespace control (`{%-`/`-%}`)

## Status
Accepted (2026-10-25)

## Context
Real Jinja templates lean heavily on `{%-`/`-%}` (and the same on
`{{`/`{#`) to keep block tags on their own source line without that
line's indentation and newline leaking into the rendered output -
without it, every `{% if %}`/`{% for %}` in a template written for
readability produces extra blank lines and stray indentation in the
output. This was flagged as a high-value, well-contained next slice:
purely a lexer-level transform, with zero changes needed anywhere
above it (parser, evaluator, renderer all already just consume
whatever `tkText` tokens the lexer hands them).

## Decisions

1. **A `-` immediately adjacent to a delimiter, no space, is the only
   trigger** - `{{-`/`{%-`/`{#-` strips trailing whitespace from the
   text immediately before that tag; `-}}`/`-%}`/`-#}` strips leading
   whitespace from the text immediately after it. `{{ -1 }}` (space
   before the `-`) is an ordinary negative-literal expression, not
   whitespace control, exactly matching real Jinja's own rule that the
   marker has to be flush against the delimiter.

2. **Manual `-` strips *all* adjacent whitespace, including newlines,
   not just one.** This matches real Jinja's actual behavior for the
   hand-written marker - the *separate* `trim_blocks`/`lstrip_blocks`
   environment options (automatic, no `-` needed, and strictly weaker:
   `trim_blocks` removes only a single trailing newline) are not part
   of this ADR and remain unimplemented.

3. **Implementation lives entirely in `GingerLexer.pas`.** `ParseTag`,
   a new local helper used by all three delimiter pairs (`{{`/`}}`,
   `{%`/`%}`, `{#`/`#}`), detects the optional leading/trailing `-`
   around the already-located content span without consuming anything
   itself. `FlushText` gains a `StripTrailing` parameter (right-trims
   the text about to be emitted - skipping the emit entirely if
   nothing but whitespace remains); a new `SkipLeadingWhitespace`
   advances past leading whitespace in the *upcoming* text right after
   a tag closes with `-%}`-style control. Line counting
   (`CountLines`) always runs over the untouched original source
   range, even when the text that actually gets emitted is shorter -
   line numbers in future error messages stay accurate regardless of
   how much whitespace control strips.

4. **Known, deliberate gap**: `trim_blocks`/`lstrip_blocks` (the
   automatic, environment-level, one-newline-only variant) - not
   requested, not implemented; manual `-` control covers the common
   case this ADR was scoped for.

5. **Test strategy**: lexer-level token-stream tests in
   `tests/TestGingerLexer.pas` for strip-before, strip-after, both
   sides at once (on an output tag), and on a comment tag; one
   render-level test in `tests/TestGingerRender.pas` confirming the
   effect threads all the way through parsing and rendering with zero
   changes needed above the lexer - a `{% for %}` body written with
   `-%}`/`{%-` around it renders with no stray newlines despite the
   source being indented for readability.

## Consequences
Templates can now be written in the readable, indented style real
Jinja templates commonly use, with `{%-`/`-%}` keeping that formatting
out of the rendered output - a gap that mattered for any real template,
not just a corner case. `trim_blocks`/`lstrip_blocks` remain the one
related, smaller gap, deferred since the manual marker already covers
every case actually requested.
