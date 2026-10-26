# ADR-0009: Macros, `import`, and `from ... import`

## Status
Accepted (2026-10-25). Narrowed by ADR-0039 (namespace()): the
macro-defined-inside-a-for-loop lifetime deviation documented below is
now closed for an *imported* macro specifically (its ownership moved to
`Ctx.OwnObjectAtRoot`); it remains open for an inline macro defined in
the same template that calls it.

## Context
ADR-0008's minimal `gvCallable` was deliberately narrow - just enough
to make `super` a real value. Macros are the feature that finally
needs the thing repeatedly deferred since ADR-0007: calling something
with real arguments. `import`/`from ... import` are what make a macro
useful across files rather than only within the template that defines
it, and are naturally the same increment - a macro with no way to
share it outside its own template is a much smaller feature than
Jinja's actual `import` is built entirely around.

## Decisions

1. **`TGingerCallableFunc` grows arguments.** ADR-0008's
   `function: string of object` becomes
   `function(const Positional: TGingerValueArray; const KwNames: array
   of string; const KwValues: TGingerValueArray): string of object` -
   the same shape `EvalArgs` already produces for filters and tests.
   `GingerEval.pas`'s `TGingerCall` handling now evaluates `Callee`,
   and if it is `gvCallable`, evaluates `Args` via `EvalArgs` and
   passes them through, instead of rejecting any args outright. The
   `super` hook (ADR-0008) is updated to the new signature and ignores
   its arguments (nothing has ever passed it any; "`super()`" stays
   call-with-no-args in practice).

2. **`{% macro Name(a, b=expr, ...) %} Body {% endmacro %}` binds
   `Name` to a callable, the same way `{% set %}` binds a name** - an
   ordinary `Ctx.SetVar`, visible from the definition point onward in
   the current scope, leaking or not exactly as `set` already does
   (ADR-0005). Calling it (`TGingerMacroCallable`, a small class next
   to `TGingerSuperChain` in `GingerRender.pas`) binds arguments
   Python-style:
   - Positional args fill parameters left to right.
   - Remaining parameters are filled from matching keyword args.
   - Anything still unfilled uses its default expression, evaluated at
     *call* time inside the macro's own new frame (so a later default
     can reference an earlier parameter already bound in the same
     call: `{% macro f(a, b=a) %}`) - raises if unfilled with no
     default.
   - Too many positional args, or an unrecognized keyword name, raises.
   - Recursion works for free: the macro's own name lookup, from
     inside its body, finds the `SetVar` binding on whichever frame is
     still on the stack below the call's own pushed frame.

3. **Macros get dynamic, not lexical, scope.** Real Jinja macros close
   over their defining module's globals only, never the caller's local
   variables. `TGingerContext` has one frame stack with no separate
   "globals vs. locals" split, and building a lexical-closure snapshot
   mechanism is a much bigger change than this ADR is about. Instead,
   calling a macro pushes a fresh frame *on top of whatever frame stack
   is active at the call site* - a macro can see the caller's current
   scope, not just the defining template's top level. **Documented,
   deliberate deviation**: the common case (a macro using only its own
   parameters) is unaffected; a macro relying on an ambient variable
   happens to work here where Jinja would raise undefined - a loosening
   of behavior, not a silent breakage, so no known template shape stops
   working, only a hypothetical one that used to fail now succeeds.

4. **`{% import NameExpr as Alias %}`**: renders the named template in
   total isolation - a brand-new `TGingerContext`, never the caller's
   - discarding its text/output entirely and keeping only whatever
   ended up bound in its top-level frame once rendering finishes. This
   needs one new primitive on `TGingerContext`:
   `function DumpFrame(FrameIndex: Integer): TGingerValue`, returning a
   `gvDict` of that frame's names/values (reusing `GingerDictSet` - no
   new value-kind needed). The importing template pushes a frame on the
   fresh `TGingerContext` first (so `DumpFrame(0)` is well-defined even
   for a module with zero top-level statements), renders the module's
   body against it (discarding the returned string), and binds `Alias`
   to `DumpFrame(0)` in the *caller's* `Ctx`. Since `gvDict` already
   supports dotted attribute access (`TGingerAttr` is dict-key lookup,
   ADR-0004), `{{ forms.input(...) }}` falls out for free - a `gvDict`
   of callables already behaves like a namespace object, no new value
   kind required.
   This mirrors Jinja's real default (`import` is "without context";
   `include`'s default, ADR-0007, is the opposite, "with context") -
   intentional, not an inconsistency between the two tags.

5. **`{% from NameExpr import A, B as C, ... %}`**: same isolated
   render as `import`, but instead of binding one dict under an alias,
   looks up each requested name in the rendered module's `DumpFrame(0)`
   dict (`GingerDictGet`) and binds it directly into the caller's `Ctx`
   under its own name or its `as` alias. A requested name the module
   never defined raises clearly (`EGingerTemplateNotFound`-style, not a
   silent `gvUndefined`).

6. **Known, deliberate gaps** (deferred, candidates for future ADRs):
   - `{% call %}` blocks and the macro-body `caller()` function - a
     macro that wants to accept a block of caller-supplied content, not
     just values.
   - Catch-all `varargs`/`kwargs` inside a macro body for args beyond
     its declared parameters.
   - Macro-only visibility rules (Jinja macros starting with `_` are
     private to their module on `import *`-like usage) - Ginger has no
     wildcard import at all yet, so this does not apply.
   - Circular imports (`a.txt` imports `b.txt` which imports `a.txt`)
     - not detected; will stack-overflow via `TGingerEnvironment`
     recursion exactly like an equivalent `{% extends %}` cycle would,
     neither of which has a cycle guard yet.

7. **Test strategy, continued**: hand-written tests in
   `tests/TestGingerRender.pas`, same reasoning as ADR-0007/0008.
   Covering: a simple macro call with defaults; positional and keyword
   argument binding together; a missing required argument raising; an
   unknown keyword raising; recursion; a macro reading a caller-scope
   variable (proving the dynamic-scoping deviation, 3 above); `{% import
   %}` exposing a macro via dotted access and *not* leaking the module's
   plain text output; `{% from %}` with a plain name and with `as`;
   `{% from %}` raising for a name the module never defines.

## Consequences
Reusable template libraries become possible: a "forms.txt"-style
template of macros, imported by name or selectively by `from`, callable
with real positional/keyword/default arguments, recursively if needed.
The real remaining gap is `{% call %}`/`caller()` - passing a block of
markup into a macro rather than only values - which stays out of scope
here, along with any closure-snapshot machinery that would make macro
scoping fully lexical rather than dynamic.
