# ADR-0035: underscore-prefixed names are hidden from import

## Status
Accepted (2026-10-25).

## Context
Real Jinja hides any top-level name starting with `_` -- a macro or a
`{% set %}` variable alike -- from both import forms. Four facts, each
ground-truthed directly against a real `jinja2.Environment()`, define
the exact shape:

1. **There is no wildcard import in Jinja at all.**
   `{% from "mod.html" import * %}` is a hard
   `TemplateSyntaxError: expected token 'name', got '*'`. This closes
   out the premise this gap was previously filed under ("moot until a
   wildcard import exists") -- that premise was wrong: the underscore
   rule is fully exercisable through the two import forms Jinja
   actually has, with no wildcard form needed.
2. **`{% from %}` rejects the *source* name at parse time, before
   anything is looked up.** `{% from "mod.html" import _m %}` raises
   `TemplateAssertionError: names starting with an underline can not be
   imported` -- ground-truthed to fire even when `"mod.html"` does not
   exist (`{% from "nonexistent.html" import _m %}x` raises the same
   error without ever resolving the template). The check is against the
   name being imported, not the local alias it is bound to:
   `{% from "mod.html" import _m as y %}` still raises (checks `_m`),
   but `{% from "mod.html" import pub as _p %}{{ _p() }}` renders fine
   -- a public source name aliased *to* an underscore-prefixed local
   name is unrestricted.
3. **`{% import %}` never raises; the module namespace just never
   contains the name.** `{% import "mod.html" as mod %}` always
   succeeds regardless of what the module defines. `mod._m()` raises
   (attribute access returns Undefined, then calling Undefined is a
   call on a non-callable), but a plain read, `{{ mod._x }}`, renders
   empty -- Undefined by itself is not an error, only calling it is.
4. **The rule covers all top-level bindings, not just macros.**
   `{% set _x = 5 %}` at a module's top level is hidden from both
   import forms exactly the same way `{% macro _m() %}` is.

## Decision

### `GingerTemplateParser.pas`
- `TTplParser.ParseFromImport`: before each parsed `(name, alias)` pair
  is appended to `Node.ImportNames`/`Node.ImportAliases`, reject
  `SegTokens[0].Text` (the source name token, read before the optional
  `as alias` is even consumed) if it starts with `_`, via the existing
  `Fail()` helper (`EGingerTemplateParseError`, auto-prefixed
  `'Ginger: '`). This is a pure parse-time check with no dependency on
  template resolution -- point 2 above -- and checking the pre-alias
  token directly is what gives the alias-direction asymmetry from point
  2 for free: the alias, parsed afterward, never enters into it.
- `{% import %}` (`TTplParser.ParseImport`) needed no change -- point 3
  is a namespace-shape fact handled entirely on the render side.

### `GingerRender.pas`
- `ImportModuleNamespace`'s existing ADR-0034 filter (which already
  drops the `'self'` key out of the harvested `DumpFrame(0)` dict
  before returning it as the module's namespace) is extended with a
  second condition: also drop any key whose first character is `_`.
  One loop, one filter, no new code path -- the same mechanism ADR-0034
  already put in place for excluding a different kind of name from the
  same dict. This gives point 3 and point 4 together: the filter runs
  over every top-level binding's key regardless of whether it came from
  a `{% macro %}` or a `{% set %}`, and the resulting absence from the
  namespace dict is exactly what makes `mod._m()` raise through the
  same generic "no such callable" fallback ADR-0034's `self.nope()`
  path already relies on, with no dedicated check added for it (pinned
  by `TestImportModuleCallUnderscoreMacroRaises`, which checks that an
  exception is raised, not which exact class).

### Tests
- `TestGingerTemplateParser.pas`: `{% from "nonexistent.txt" import _m %}`
  raises without the template existing (point 2); `{% from "forms.txt"
  import _m as y %}` still raises with an alias present (point 2's
  alias direction); `{% from "forms.txt" import input as _input %}`
  parses clean, no raise (point 2's other alias direction).
- `TestGingerRender.pas`: `{{ mod._x }}` on an underscore macro's
  module renders empty, no raise (point 3); `{{ mod._m() }}` raises
  (point 3's call case); `{{ mod._secret }}` on an underscore `{% set
  %}` variable also renders empty (point 4 -- the filter is keyed on
  the name, not on whether the binding came from a macro).

## Consequences
- Shares `ImportModuleNamespace`'s one filtering mechanism between two
  independent reasons to hide a name (`'self'` from ADR-0034, `_`-prefix
  from this ADR) -- no new function, no new dispatch branch.
- **Found, not fixed, while ground-truthing this ADR: a public macro
  cannot call a sibling macro by its bare name.** `{% macro h() %}H
  {% endmacro %}{% macro pub() %}[{{ h() }}]{% endmacro %}`, imported
  either as `{% import "mod.txt" as mod %}{{ mod.pub() }}` or
  `{% from "mod.txt" import pub %}{{ pub() }}`, raises
  `'Ginger: function calls are not supported yet'` in both forms --
  confirmed with `h` as a plain public name, so this is independent of
  the underscore filter above, not a regression it introduces.
  `TGingerMacroCallable.Call` runs the macro's body dynamically against
  its own (rebound-at-import-time) `Ctx`, and only the dict bound to
  the import's own local name (`mod`, or the one name a `{% from %}`
  pulls in) ever receives the module's other bindings -- a sibling's
  bare name is never spread into that `Ctx`'s frames the way the
  defining module's own render once saw it. This makes the underscore
  convention largely pointless today: a private helper can be *called*
  only by something that reaches it as `mod._h()` would, which is
  exactly the access this ADR exists to block, or from inside the
  *same* template that defines it (where ordinary dynamic scoping still
  applies). Fixing it is out of scope for this ADR -- it needs a real
  decision about how (or whether) an imported macro's body should close
  over its own defining module's namespace, not a one-line filter
  tweak. Pinned by
  `TestPublicMacroStillCallsPrivateSiblingViaImport[FromImport]` in
  `TestGingerRender.pas` (currently asserting the raise, as a known gap,
  not the `'[H]'` upstream gives).
- Not otherwise implemented (genuinely out of scope, no other upstream
  gap found while ground-truthing this ADR): nothing. Wildcard import
  does not exist upstream (point 1 above), so there is no further case
  this ADR needs to cover.

## Correction to a prior tracked-gap note
- This project previously tracked this gap as "macro visibility
  (`_`-prefixed private) -- moot until a wildcard import exists." That
  premise is wrong (point 1 above): Jinja has no wildcard import form
  at all, yet the underscore-visibility rule is fully real and fully
  implementable through the two import forms that do exist, independent
  of any wildcard form ever existing.
