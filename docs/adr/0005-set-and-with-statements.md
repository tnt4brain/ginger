# ADR-0005: `set` and `with` statements

## Status
Accepted (2026-10-25)

## Context
ADR-0004 explicitly deferred `set` and `with` ("no macros, `set`, `with`,
`block`/`extends`/`include` evaluation yet"). This increment adds both,
since they share one mechanism already built for `for`: `TGingerContext`'s
frame stack (`PushFrame`/`PopFrame`/`SetVar`).

## Decisions

1. **`{% set name = expr %}` (inline form).** Parsed as a single-line
   statement (no end tag). `name` must be a plain identifier - no
   `set foo.bar = x` attribute targets and no tuple unpacking
   (`set a, b = x, y`); both are deliberately out of scope (see gap 4
   below). Evaluates `expr` against the current context and calls
   `Ctx.SetVar(name, value)` - writing into whichever frame is currently
   on top, exactly like a `for` loop variable. This is what gives `set`
   its Jinja scoping for free: inside an `if` branch (no frame pushed) a
   `set` is visible after the `endif`; inside a `for` body (a frame *is*
   pushed for the loop) it is not visible after the `endfor`. No special
   casing was needed for either behavior - it falls out of reusing the
   same context.

2. **`{% set name %} ... {% endset %}` (block form).** The body between
   the tags is itself a template body, parsed and rendered exactly like
   an `if`/`for` body, and the rendered string becomes the value bound to
   `name` (`GingerStr(RenderBody(...))`). Filtered block-set
   (`{% set x | upper %}...{% endset %}`) is a deliberate gap (3 below).

3. **`{% with name1=expr1, name2=expr2, ... %} ... {% endwith %}`.**
   Pushes a new frame, then binds each `name=expr` pair **in header order,
   sequentially** - each pair's `expr` is evaluated and bound before the
   next pair's `expr` is evaluated, so a later pair can see an earlier
   one's new binding while an earlier name used on the right-hand side of
   a later pair still resolves to the *outer* value if not yet shadowed.
   This matches upstream Jinja's own `test_with_argument_scoping`
   (`with a=1, b=2, c=b, d=e, e=5` renders `1 = 2 = 2 = E = 5` when `e`
   is `"E"` in the outer context: `c=b` sees the just-bound `b=2`; `d=e`
   still sees the outer `e`, because the with-local `e` is not bound
   yet). No special evaluate-all-then-bind-all step was needed - the
   same per-pair `GingerEvalExpr` then `Ctx.SetVar` loop already produces
   this. `{% with %}` with no pairs is legal (just a new, otherwise-empty
   scope).

4. **Known, deliberate gaps** (deferred, candidates for future ADRs):
   - `set`/`with` targets are plain names only: no attribute assignment
     (`set foo.bar = x`), no tuple unpacking (`set a, b = x, y`), and no
     `namespace()` objects (Jinja's own escape hatch for assigning across
     a `for` loop's iterations) - the value model has no mutable
     reference kind for that yet.
   - Filtered block-set (`{% set x | filter %}...{% endset %}`).

5. **Test strategy, continued**: ported from upstream Jinja's
   `tests/test_core_tags.py` (`TestSet.test_normal`, `TestSet.test_block`,
   `TestWith.test_with`, `TestWith.test_with_argument_scoping`).

## Consequences
Templates can now bind local names, either from an expression or from a
rendered sub-body, and introduce a scoped block of bindings - closing one
more of the gaps ADR-0004 left open.
