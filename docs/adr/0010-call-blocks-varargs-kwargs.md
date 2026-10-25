# ADR-0010: `{% call %}`/`caller()`, and catch-all `varargs`/`kwargs`

## Status
Accepted (2026-10-25)

## Context
ADR-0009 deferred two gaps on purpose: a macro accepting a block of
caller-supplied markup (`{% call %}`/`caller()`), and a macro accepting
more arguments than it declared (`varargs`/`kwargs`). Both are extensions
of the same thing - `TGingerMacroCallable.Call`'s argument-binding step -
and both need the same new piece of machinery: knowing, once and at
macro-definition time, whether the macro's own body actually asks for
`caller`, `varargs`, or `kwargs`. That is what ties them into one ADR
rather than two.

## Decisions

1. **A name-reference walker decides what a macro accepts.**
   `ExprReferencesName(Node, Name)` (`GingerAst.pas`) recursively checks
   whether an expression subtree contains a `TGingerNameNode` with that
   spelling, covering every expression node kind (tuples/lists/dicts,
   unary/binary/compare, conditional, getattr/getitem/slice, call,
   filter, test). `TplNodesReferenceName(Nodes, Name)`
   (`GingerTemplateAst.pas`) does the same walk over template nodes,
   descending into every body a node carries (`if` branches, `for`
   body/else, `set`'s block form, `with`, `block`, `extends`' collected
   block bodies, a nested `macro`'s own body, a nested `call` block's
   body). Over-detecting a reference (e.g. a `{% for %}` loop variable
   that happens to be named `varargs`, shadowing the catch-all inside
   its own body) is harmless: the inner binding still wins by the normal
   innermost-frame-first lookup rule, so no incorrect behavior follows
   from the walker being conservative rather than scope-exact.
   `TGingerMacroCallable` computes `UsesVarargs`/`UsesKwargs`/`UsesCaller`
   once, when the `{% macro %}` node is bound (`RenderBody`'s
   `TGingerTplMacro` case), not on every call.

2. **`varargs`/`kwargs` catch-alls.** `TGingerMacroCallable.Call`'s
   existing binding (positional left-to-right, then keyword-by-name,
   then defaults) is unchanged in the common case. What changes:
   - Positional args beyond the declared parameter count no longer
     unconditionally raise - they do only when `not UsesVarargs`,
     preserving `TestMacroTooManyPositionalArgsRaises`. When
     `UsesVarargs`, they are collected into a `gvList` and bound to
     `varargs` (empty list when there is no overflow, so `{{ varargs }}`
     is always a list, never undefined, inside a macro that references
     it).
   - A keyword arg matching no declared parameter no longer
     unconditionally raises - again only when `not UsesKwargs`,
     preserving `TestMacroUnknownKeywordArgRaises`. When `UsesKwargs`,
     unmatched keywords are collected into a `gvDict` and bound to
     `kwargs`.
   - This mirrors real Jinja: whether a macro's compiled body references
     `varargs`/`kwargs` is a static, compile-time decision about what
     extra arguments that specific macro accepts, not a per-call choice.

3. **`{% call(params) macro_call_expr %} Body {% endcall %}`.** New AST
   node `TGingerTplCallBlock` (`GingerTemplateAst.pas`): `ParamNames`
   (no defaults - real Jinja allows them, Ginger does not need them for
   the shapes this ADR covers), `CallExpr` (must parse to a
   `TGingerCall`; the parser rejects anything else), `Body`. Rendering
   (`RenderBody`'s new case in `GingerRender.pas`):
   - Evaluates `CallExpr`'s `Callee` and args exactly like an ordinary
     call expression would (`GingerEval.pas`'s `EvalArgs`, now exported
     as `GingerEvalArgs` so `GingerRender.pas` can reuse it instead of
     re-implementing arg evaluation).
   - Builds a `TGingerCallerCallable` (next to `TGingerMacroCallable`)
     wrapping `Body`/`ParamNames` and the *call site's* `Ctx`/`Lookup`/
     `Overrides`, owns it in the call site's current frame
     (`Ctx.OwnObject`), and passes it to the invoked macro as an extra
     `caller` keyword argument alongside whatever `CallExpr` itself
     already supplies.
   - A macro's `Call` treats a `caller` keyword specially, independent
     of `UsesVarargs`/`UsesKwargs`: it is never "unexpected" (a `{% call
     %}` always supplies it, whether or not the macro reads it - the
     macro ignoring it is not an error, matching how a Python function
     ignores an argument it never names), and is bound to `caller` only
     when `UsesCaller`.
   - **`caller()`'s own scope** is the call site's, not the macro's.
     Dynamic scoping (ADR-0009, point 3) means the macro's frame, with
     the macro's own parameters bound, is on top of the stack by the
     time `caller()` runs inside the macro body - without correction,
     a macro parameter would shadow a same-named call-site variable
     inside the passed-in block, which is wrong (the block's variables
     are whatever was visible when `{% call %}` was written, nothing
     the macro adds). `TGingerCallerCallable` records the call site's
     frame depth (`TGingerContext.FrameDepth`, new) at the moment it is
     built, and `Call` temporarily removes every frame pushed since
     (`TGingerContext.HideFramesAbove`/`UnhideFrames`, new) for the
     duration of rendering `Body`, restoring them before `Call` returns
     - not `PopFrame`, which would free the hidden frames' owned objects
     outright instead of temporarily setting them aside.
   - Parser: `call` dispatches to `ParseCallBlock`, which optionally
     parses a `(name, ...)` parameter list (reusing the same
     bracket-depth parameter-list scan `ParseMacro` already has), then
     parses the rest of the header as an expression and requires it to
     be a `TGingerCall`. `endcall` is added to the stray-end-tag
     rejection list. `{% call(user) f() %}` has no space between `call`
     and its param list, unlike every other keyword here (`{% macro
     f(a) %}` always has one before the name); `FirstWord`/
     `RestAfterFirstWord` (`GingerTemplateParser.pas`) now also stop at
     `(`, not just whitespace, so `call` is recognized as the keyword
     instead of being swallowed into `call(user)` and rejected as
     unknown.

4. **Known, deliberate gaps** (deferred, candidates for future ADRs):
   - Default values for `{% call(params) %}`'s own parameters.
   - A nested `{% call %}` inside another `{% call %}`'s body calling
     `caller()` more than once, or `caller()` itself taking arguments
     that bind inside `Body` - untested, though the implementation does
     not special-case against it.
   - Circular `include`/`extends`/`import` detection - still not done
     (ADR-0009's gap 6 carries over unchanged; out of scope here).

5. **Test strategy**: hand-written tests in `tests/TestGingerRender.pas`
   and AST-shape tests in `tests/TestGingerTemplateParser.pas`, same
   reasoning as prior ADRs. Covering: a basic `{% call %}` with no
   params; `{% call(user) %}` passing a param into the block; a macro
   using `varargs`/`kwargs` to accept extra positional/keyword args, with
   `TestMacroTooManyPositionalArgsRaises`/`TestMacroUnknownKeywordArgRaises`
   re-run unchanged to confirm non-`varargs`/`kwargs` macros still raise;
   `caller()` seeing the call site's variable, not a same-named macro
   parameter (the scoping fix in point 3); `{% call %}` through
   `{% import %}` (guards the existing `TGingerMacroCallable(Taken[I])`
   cast in `ImportModuleNamespace` against a non-macro owned object).

## Consequences
Macros can now accept a block of caller-supplied markup
(`{% call %}`/`caller()`) and an open-ended argument list
(`varargs`/`kwargs`), closing the two gaps ADR-0009 called out by name.
Circular-import/include/extends detection remains the one carried-over
gap from ADR-0009 and is still not addressed.
