# ADR-0022: `upper`/`lower`/`join` preserve `Safe`

## Status
Accepted (2026-10-25)

## Context
ADR-0021 (autoescape) shipped with a known gap: `upper`, `lower`, and
`join` each built fresh text via a brand-new `GingerStr(...)`, which
drops any `Safe` flag on their input. That gap is visible breakage,
not a harmless redundancy - `{{ m()|upper }}` on a macro that emits
`<b>x</b>` rendered the literal text `&lt;B&gt;X&lt;/B&gt;` instead of
`<B>X</B>`. `join` is the one most likely to matter in practice
(joining macro outputs, a realistic pattern for list rendering), and
the harder of the two to fix: upstream's `sync_do_join` needs
`eval_ctx.autoescape` to decide whether to escape anything at all, but
`TGingerFilterFunc` (the public filter signature `GingerRegisterFilter`
takes) has no `Ctx`/`Autoescape` parameter - and widening that
signature would break every already-registered user filter.

## Decision
`upper`/`lower` keep `Value.Safe` unconditionally, autoescape or not -
matching upstream, where `soft_str(s).upper()` on a `Markup` value
returns another `Markup` via `Markup.upper()` regardless of context.
No signature change needed: they already receive `Value` and can just
check its `Safe` flag before deciding whether to wrap the result via
`GingerSafeStr` or `GingerStr`.

`join` needs to know `Ctx.Autoescape` to decide whether to escape at
all, so it gets a second, opt-in filter signature instead of widening
the existing one - mirroring upstream's own `@pass_eval_context`
decorator, which only some filters opt into:
```pascal
TGingerEvalCtxFilterFunc = function(const Value: TGingerValue;
  const Args: TGingerValueArray; const KwNames: array of string;
  const KwValues: TGingerValueArray; Autoescape: Boolean): TGingerValue;
```
registered via a parallel `GingerRegisterEvalCtxFilter`/
`GingerLookupEvalCtxFilter` pair, alongside (not replacing) the
existing plain-filter table. The one dispatch site
(`GingerEvalExpr`'s `TGingerFilter` case) checks the eval-ctx table
first, falling back to the plain table - so a user filter registered
via `GingerRegisterFilter` under any name other than `join` is
unaffected. A user filter that happens to register under the name
`join` would now be shadowed by the built-in eval-ctx one (the eval-ctx
table is checked first) - the same kind of name collision as
redefining any other builtin, not a new hazard this ADR introduces.

`join`'s semantics, read off `sync_do_join` and `Markup.join` in
upstream's own source (`filters.py`, `markupsafe/__init__.py`):
- Autoescape off: plain join of display strings, never Safe -
  unchanged from before this ADR.
- Autoescape on, but neither the separator nor any item is Safe: still
  a plain join, not Safe. `{{ output }}` will escape the whole result
  anyway, so this produces the same output as escaping per-item would.
- Autoescape on, and the separator or any item is Safe: every non-Safe
  part (separator included) gets HTML-escaped, Safe parts pass through
  unescaped, and the result is Safe. This matches `Markup.join`'s own
  implementation (`self.__class__(super().join(map(self.escape,
  iterable)))` - `self.escape` is idempotent on an already-Safe
  part), which is what upstream's `sync_do_join` falls through to once
  it decides any Markup is involved.

## Implementation
- `GingerFilters.pas`: `TGingerEvalCtxFilterFunc` type;
  `GingerRegisterEvalCtxFilter`/`GingerLookupEvalCtxFilter`, backed by
  a parallel `EvalCtxFilters` array alongside the existing `Filters`
  array. `FilterUpper`/`FilterLower` check `Value.Safe` before choosing
  `GingerSafeStr` vs. `GingerStr`. `FilterJoin` moved to the new
  signature and rewritten per the semantics above; registered via
  `GingerRegisterEvalCtxFilter('join', @FilterJoin)` instead of
  `GingerRegisterFilter`.
- `GingerEval.pas`: `GingerEvalExpr`'s `TGingerFilter` case tries
  `GingerLookupEvalCtxFilter` first (passing `Ctx.Autoescape`), then
  falls back to `GingerLookupFilter` as before.

## Test strategy
`TestAutoescapeUpperPreservesSafety` (renamed from ADR-0021's
`TestAutoescapeTransformFilterDropsSafety`, which no longer describes
what the filter does): a plain literal through `|upper` still escapes
at `{{ output }}` (unchanged, `|upper` doesn't launder anything); a
`|safe` literal through `|upper` stays Safe (`"<b>"` -> `<B>`, not
`&lt;B&gt;`); and, as a discriminator independent of `{{ output }}`
escaping, `{{ "<b>"|safe|upper + "<i>" }}` with autoescape *off* must
give `<B>&lt;i&gt;` - "+" always propagates Safe (ADR-0021), so this
only comes out right if `|upper` actually preserved it.
`TestAutoescapeLowerPreservesSafety` is the same shape for `|lower`.
`TestAutoescapeJoinEscapesSeparatorAndItems` covers what the verbatim
upstream port can't: a Safe *separator* (reaching `Markup.join`'s own
escape-every-item step, escaping otherwise-plain items) and a Safe
*item* with a plain separator (triggering `d = escape(d)` on a
separator that was never itself marked Safe) - the port below only
ever uses the default empty separator, where escaping it is invisible
either way, so neither path was exercised without this test.
`TestUpstreamFilterJoin` is a verbatim port of
`tests/test_filters.py::TestFilter.test_join` (plain join with a
custom separator and autoescape off; the autoescape-on case with one
`|safe` list item and no separator).

## Consequences
The single-character-string path of `first`/`last` (when the input is
a string rather than a list) was left open rather than folded into
this ADR, since upstream's own behavior there needed checking, not
guessing. Closed the same day as ADR-0024, in a small follow-up (see
ADR-0021's Status): confirmed against a real Jinja render that
upstream's `first` and `last` behave *differently* on a string -
`first` drops Safe (`str.__iter__`, never overridden by `Markup`),
`last` keeps it (`reversed()` falls back to `__getitem__`, which
`Markup` does override) - so only `FilterLast` needed a change.

The eval-ctx filter table adds a second lookup per `{{ x|filter }}`
call (`GingerLookupEvalCtxFilter` before falling back to
`GingerLookupFilter`) - a linear scan over a handful of entries,
negligible next to the rest of evaluation, not worth optimizing before
there's any evidence filter dispatch is ever hot.
