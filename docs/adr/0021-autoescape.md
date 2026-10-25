# ADR-0021: autoescape

## Status
Accepted (2026-10-25). Amended by ADR-0022 (2026-10-25): `upper`/`lower`
now keep `Safe`, and `join` is escaping-aware under autoescape.
Amended by ADR-0023 (2026-10-25): the `{% autoescape %}` tag and an
`Environment`-level default, both deferred here, are now implemented.
Amended again (2026-10-25): the single-character-string path of
`first`/`last` this ADR named as "still open" is **not a single gap -
upstream itself treats the two filters differently**. Confirmed
against a real Jinja render (`E:\Python`, `pip install jinja2
markupsafe`, not just reading source): `first` genuinely drops Safe on
a string (`next(iter(seq))` uses `str.__iter__`, which `Markup` never
overrides), `last` genuinely keeps it (`next(iter(reversed(seq)))`
falls back to `__getitem__`, which `Markup` *does* override). `last`
now preserves `Value.Safe` in `FilterLast` (`GingerFilters.pas`);
`first` is unchanged - correctly matches upstream already. See
`TestAutoescapeFirstDropsSafeOnStringButLastKeepsIt`
(`TestGingerRender.pas`).

## Context
Real Jinja escapes HTML special characters (`&`, `<`, `>`, `'`, `"`) in
every `{{ output }}` by default when rendering HTML/XML templates -
the single most important XSS defense a template engine provides for
the Flask-style web story this project targets. Ginger had no
mechanism for this at all: a `{{ output }}` was always the raw display
text, and there was no way for a macro/`caller()`/`super()` body (or a
filter result) to say "this text is already safe HTML, don't escape
it" versus "this is a raw value that still needs escaping" - the
distinction real Jinja's `Markup`/`markupsafe` makes everywhere.
ADR-0020 (callables return a real `TGingerValue` instead of plain
text) was a direct prerequisite: without it, there was nowhere to put
a "safe" marker that would survive a macro call.

## Decision
`TGingerValue` gains a `Safe: Boolean` field, meaningful only on
`gvString` - true for an HTML string that is either already escaped
or explicitly trusted (`|safe`). A flag, not a new `TGingerValueKind`,
mirrors how real Jinja's `Markup` is itself a `str` subclass: a Safe
string still behaves as a string everywhere (truthiness, `==`, `in`,
`length`, as a dict key) with no extra `case Kind of` branches needed
anywhere that doesn't specifically care about escaping. Every
`TGingerValue`-returning constructor in `GingerValue.pas` already
starts from `Default(TGingerValue)`, so `Safe` defaults to `False`
with no separate initialization audit needed.

`Ctx.Autoescape: Boolean` (default `False`) is the switch - on
`TGingerContext`, not `TGingerEnvironment`, because `RenderOf` and
other direct `GingerRenderTemplate` callers bypass the environment
entirely. With it off (the default), every existing test's behavior is
unchanged byte-for-byte.

`{{ output }}` (`RenderBody`'s `TGingerTplOutput` case) is the only
place *autoescape itself* escapes anything, and only when
`Ctx.Autoescape` is on and the value is not already a Safe `gvString`.
Nowhere else driven by the autoescape switch - not `{% call %}`, not
`{% include %}`, not block-override concatenation - escapes anything,
because all of those already append text that was itself produced by
rendering (text that passed through `{{ output }}`, literal template
source, or another text producer already marked Safe), never a raw,
not-yet-escaped value. (Separately, `GingerConcatStrings`, the
`escape`/`e` filter, and - as of ADR-0022 - the `join` filter under
autoescape all call `GingerEscapeHtml` directly; `join`'s is the one
other site actually driven by `Ctx.Autoescape` - see below.)

Four kinds of "text producer" - a macro call, a `{% call %}`'s
`caller()`, `super()`, and the block *form* of `{% set %}`
(`{% set x %}...{% endset %}`) - render their body to a plain `string`
exactly as before, then wrap it: Safe when `Ctx.Autoescape` is on
(it's template-authored markup, the same trust level as literal
template text), a plain string otherwise. A shared helper,
`GingerTextResult(S, Ctx)`, makes this one rule instead of four
separate ad-hoc decisions.

String `+` (always `Markup.__add__`/`__radd__` in real Jinja, autoescape
or not, since it fires whenever either operand actually is Markup) and
`~` (which upstream's compiler only routes through the Markup-aware
`markup_join` when autoescape is on - with it off, `~` compiles to
`str_join`, a plain `str()`-and-concatenate that ignores Markup
entirely) both get the same Safe-propagating treatment, but `~` only
when `Ctx.Autoescape` is on: if either operand is Safe, the *other*
operand gets HTML-escaped and the result is Safe; if neither is Safe
(or autoescape is off, for `~`), it's a plain concatenation, unchanged
from before this ADR. A Safe operand is never re-escaped by this rule
- it's already trusted.

Two filters: `safe` (marks its input trusted, unconditionally) and
`escape`/`e` (HTML-escapes, but is a no-op on an already-Safe string,
so `{{ x|e|e }}` never double-escapes). Most other existing filters
are unaffected - `default` returns one of its own arguments unchanged
(Safe or not, same as upstream), list `first`/`last` return a list
item unchanged, and `length` returns an int, so none of those "drop"
anything. At the time this ADR shipped, `upper`, `lower`, `join`, and
the single-character-string path of `first`/`last` built fresh text
via a brand-new `GingerStr(...)`, dropping any `Safe` flag on their
input - a known, deliberate gap, not a harmless one: real Jinja's
`Markup.upper()`/`.join()`/etc. return another `Markup` (staying Safe),
so `{{ m()|upper }}` on a macro that emits `<b>x</b>` would render the
literal text `&lt;B&gt;X&lt;/B&gt;` instead of `<B>X</B>` - visible
breakage a template author would notice immediately, not a
redundant-but-harmless re-escape. **ADR-0022 closed `upper`/`lower` and
`join`**; the single-character-string path of `first`/`last` was
closed in a follow-up (see this ADR's Status) - and turned out to be
two different behaviors, not one gap: upstream's `first` drops Safe on
a string, `last` keeps it (see Status for why).

## Implementation
- `GingerValue.pas`: `Safe: Boolean` field; `GingerSafeStr(V)`
  (`gvString`, `Safe := True`); `GingerEscapeHtml(V)` (escapes `&`,
  `<`, `>`, `'`, `"` in that exact order - verified against Python
  markupsafe's own `_escape_inner` via curl - then returns the result
  via `GingerSafeStr`).
- `GingerContext.pas`: `Autoescape: Boolean` field, default `False`.
  `ImportModuleNamespace` (`GingerRender.pas`) copies it from the
  importing `OwnerCtx` onto the throwaway `ModuleCtx`, alongside the
  load-chain it already copies.
- `GingerRender.pas`: `GingerTextResult(S, Ctx)` helper; used by
  `TGingerMacroCallable.Call`, `TGingerCallerCallable.Call`,
  `TGingerSuperChain.RenderSuperHook`, and the block-form `{% set %}`
  case in `RenderBody`. The `{{ output }}` case in `RenderBody` is the
  sole escape site driven directly by `Ctx.Autoescape` on a raw,
  not-yet-escaped value (the `join` filter, added by ADR-0022, is a
  second one).
- `GingerEval.pas`: `GingerConcatStrings(LStr, RStr, LSafe, RSafe)`
  implements the `Markup.__add__`/`__radd__` rule above; the string-`add`
  (`+`) branch of `EvalBinary` always calls it, the `concat` (`~`)
  branch only when `Autoescape` is true (an explicit parameter threaded
  from `Ctx.Autoescape` at `EvalBinary`'s one call site in
  `GingerEvalExpr`), matching `visit_Concat`'s `markup_join`/`str_join`
  split in upstream's compiler.
- `GingerFilters.pas`: `safe`/`escape`/`e` filters.

## Test strategy
Discriminators, all requiring `Ctx.Autoescape := True` unless noted:
plain output escapes (`TestAutoescapeEscapesPlainOutput`, the only one
that also checks the off-by-default case); `|e|e` doesn't double-escape
(`TestAutoescapeEscapeFilterIsIdempotent`); a macro's own literal
markup isn't escaped (`TestAutoescapeMacroOutputIsNotDoubleEscaped` -
the case that motivated ADR-0020); a macro *argument* still escapes
exactly once, inside the macro body where `{{ x }}` runs
(`TestAutoescapeMacroArgumentEscapesExactlyOnce`); `caller()` and
`super()` output are both Safe while a raw sub-expression inside them
still escapes (`TestAutoescapeCallerAndSuperOutputAreSafe`); block-form
`{% set %}` is Safe (`TestAutoescapeBlockFormSetIsSafe`); concatenation
escapes only the non-Safe side, both operand orders
(`TestAutoescapeConcatenationEscapesTheUnsafeSide`); with autoescape
off, `~` ignores Safe entirely rather than triggering escaping of
either side (`TestConcatIgnoresSafetyWithAutoescapeOff`), while `+`
propagates Safe regardless of autoescape
(`TestAddAlwaysPropagatesSafetyRegardlessOfAutoescape`); the exact
entity set and order (`TestAutoescapeExactEntities`). Two verbatim
upstream ports from `tests/test_filters.py`: `test_escape`
(`TestUpstreamFilterEscape` - `|escape` works with autoescape off,
since it's an explicit filter call) and `test_safe`
(`TestUpstreamFilterSafeUnderAutoescape`). (`upper`/`join`'s own
Safe-preservation tests moved to ADR-0022, which is where that
behavior landed; a test on a plain, non-Safe literal piped through
`|upper` can't distinguish "drops Safe" from "preserves Safe" since
there was never anything to preserve, so it was never a real
discriminator for the gap this ADR originally described.)

## Consequences
Autoescape was opt-in (`Ctx.Autoescape := True`) at the time this ADR
shipped, with neither an `Environment`-level setting nor a
`{% autoescape %}` block tag - both landed in ADR-0023.
`upper`/`lower`/`join` dropping Safe was closed by ADR-0022;
`first`/`last` on a string were closed (differently - see Status)
in a follow-up the same day.
