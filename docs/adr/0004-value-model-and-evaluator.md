# ADR-0004: Runtime value model and expression evaluator

## Status
Accepted (2026-10-24)

## Context
Everything built so far (ADRs 0001-0003) only produces a parse-time AST; no
template can be rendered to text yet. This increment adds the piece the
user calls the "outputter": a runtime value type and an evaluator that
walks `GingerAst`/`GingerTemplateAst` and produces output.

The hard part is not the type tags, it is ownership. A loop variable bound
to a list element, a `getattr` result, or a value returned from a filter
must never need a manual `Free`, or double-frees and leaks follow.

## Decisions

1. **Value representation: a tagged record, not classes/interfaces.**
   `TGingerValue` is a plain record with a `Kind` enum and one field per
   kind (`BoolVal`, `IntVal`, `FloatVal`, `StrVal`, `ListVal: array of
   TGingerValue`, `DictVal: array of TGingerDictEntry`). Verified by a
   standalone probe (compiled directly, not assumed from memory) that FPC
   accepts a record field of type `array of <the record's own type>` -
   dynamic arrays are reference types, so the outer record's size does not
   depend on the (not yet complete) element type.

   This is the key simplification: `string` and `array of T` fields inside
   an FPC record are compiler-managed (refcounted / copy-on-write),
   automatically copied on assignment and automatically released when the
   record goes out of scope. A `TGingerValue` holding a list or dict is
   freed for free, recursively, with **no destructor, no `Free` call,
   anywhere**. This was chosen over a refcounted `IGingerValue` interface
   hierarchy (one class per kind) specifically to avoid that machinery -
   it's simpler and there is nothing to get wrong, which matters given the
   user's "no 80th-level magic" instruction.

   Kinds: `gvUndefined`, `gvNone`, `gvBool`, `gvInt`, `gvFloat`, `gvString`,
   `gvList`, `gvDict`. Undefined and None are kept distinct from day one
   (Jinja distinguishes "name never existed" from "name is `None`").

2. **Scope as an explicit stack of frames**, not a single flat dictionary.
   A `for` loop pushes a frame for its loop variable and pops it on exit,
   so the binding cannot leak past the loop (matches Jinja's own block
   scoping for loop variables). Name lookup walks frames innermost-first;
   an unresolved name yields `gvUndefined`, not an error, matching Jinja's
   default (non-strict) undefined behavior for simple printing.

3. **Python arithmetic/comparison semantics are implemented explicitly**,
   not left to Pascal operators, because they differ:
   - `/` always produces a float (`4/2` -> `2.0`), unlike Pascal's `/`
     which already floats, but needs the Int/Int case routed there instead
     of truncating.
   - `//` (floor division) rounds toward negative infinity; Pascal's `div`
     truncates toward zero. `-7 // 2 = -4`, not `-3`.
   - `%` takes the sign of the divisor; Pascal's `mod` takes the sign of
     the dividend. `-7 % 2 = 1`, not `-1`.
   - String conversion (`ToDisplayString`) follows Python `str()`:
     `True`/`False`/`None` capitalized; floats use a shortest-round-trip
     formatter so `1.0` prints as `"1.0"` (FPC's `FloatToStr` gives `"1"`);
     lists/dicts print as Python `repr`.
   - Truthiness: `gvUndefined`, `gvNone`, `False`, `0`, `0.0`, `""`, empty
     list/dict are falsy; everything else is truthy.

4. **Filters and tests: a minimal name->function registry**, not yet a
   plugin system. `TGingerFilterFunc = function(const Value: TGingerValue;
   const Args: TGingerValueArray; const KwArgs: ...): TGingerValue`,
   registered by name in a package-level list. Just enough builtins to
   port tests land in this increment (`upper`, `lower`, `default`,
   `length`/`count`, `first`, `last`, `join`). This registry is the seam
   for the user's speculative future DLL/SO-pluggable-filter idea; that
   idea is not pursued now.

5. **Test strategy, continued from ADR-0002/0003**: port real upstream
   Jinja expectations (`tests/test_api.py` for Undefined semantics,
   numeric-literal/float-formatting tests in `tests/test_lexnparse.py`,
   rendered-output tests in `tests/test_core_tags.py`) rather than
   inventing output strings. `heaptrc` (`-gh`) is enabled for the test
   project to catch any ownership mistake even though the value model is
   designed to need none.

6. **`keep_trailing_newline` defaults to False** (Jinja's own default): a
   template's single final `\n`, if present, is stripped from rendered
   output. Not configurable yet - there is no environment/config object.
   **Amended by ADR-0037**: the strip moved from the rendered *output* of
   `GingerRenderTemplate` to the template *source*, in `GingerParseTemplate`,
   before lexing - matching where real Jinja does it. The original
   per-render-call placement was wrong whenever a trailing block tag (e.g.
   `{% endfor %}`) left nothing else after it in the output: it then
   stripped a newline that was merely the last character of some
   mid-template line, not the template's own trailing one. See ADR-0037 for
   the full writeup and the TrimBlocks interaction that exposed it.

7. **Known, deliberate gaps** (deferred, candidates for future ADRs):
   - No macros, `set`, `with`, `block`/`extends`/`include` evaluation yet
     (parser support for these doesn't exist either, per ADR-0003).
   - No autoescaping/HTML-safety marking.
   - Undefined's richer behavior (raising on chained attribute access on
     certain operations, per Jinja's `runtime.Undefined`) is only
     partially modeled; only what's needed to pass the ported tests.
   - No custom `TCustomVariantType`/`Variant` integration - values never
     leave `TGingerValue`.

## Consequences
Templates built from literals, names, arithmetic, comparisons, boolean
logic, attribute/item access, conditional expressions, filters and
if/for statements can now actually render to a string against a real
context, closing the gap left open at the end of ADR-0003.
