# ADR-0033: `{% for ... recursive %}` and `loop(...)`

## Status
Accepted (2026-10-25). Closes the gap ADR-0032 deliberately deferred.

## Context
Real Jinja's `{% for item in seq recursive %}` makes `loop` itself
callable: `loop(iterable)` re-enters the *same* for-tag one level
deeper, rendering its body again against a new iterable, with its own
fresh `index`/`first`/`last`/`cycle()`/etc. This is how a tree (nested
dicts/lists) gets walked without a separate macro.

Three things, each ground-truthed directly against a real
`jinja2.Environment()` (not assumed), turned out to matter and are easy
to get wrong by analogy with Ginger's existing, already-shipped
features:

1. **`loop` is not a dict that happens to also be callable via duck
   typing.** Reading `runtime.py`'s `LoopContext` directly: it is an
   ordinary Python class with `@property` accessors (`index`, `first`,
   `depth`, …) and a separate `__call__` method — two unrelated
   protocols on one object, nothing dynamic about it. Ginger's
   `TGingerValue` is a **flat record** (`GingerValue.pas`): every field,
   including `CallableVal`, physically exists on a value regardless of
   `Kind`. So the Pascal equivalent is simpler than the Python original,
   not harder — a `gvDict`-kind value can just also carry a
   `CallableVal`, no new `TGingerValueKind` needed.
2. **Even the *outermost* pass of a recursive for goes through the same
   output-escaping decision as `{{ expr }}`.** `compiler.py::visit_For`
   compiles `{% for item in seq recursive %}...{% endfor %}` to a
   `loop()` function plus one call to it — `write(await loop(seq,
   loop))`, i.e. an ordinary `start_write`/`end_write` pair, the exact
   mechanism `{{ expr }}` itself uses. A non-recursive for instead calls
   `self.blockvisit(node.body, loop_frame)` directly — no write/escape
   step, no buffer, no Safe-wrap decision at all. This is a real
   behavioral difference between the two forms, not just "recursive
   adds a callable" — the entire output path differs.
3. **The for-tag's own lexical position governs escaping identically at
   every recursion depth, immune to a nested `{% autoescape %}`
   wrapping only a `loop(...)` *call site*.** Two renders settle this
   (full source in `0032`'s sibling ground-truth scripts, same method):
   with `tree=[{"t":"A","c":[{"t":"<li>","c":[]}]}]`,
   - for-tag's own site `false`, a nested `{% autoescape true %}`
     wrapping only `{{ loop(x.c) }}` → `'A&lt;li&gt;'`
   - for-tag's own site `true`, a nested `{% autoescape false %}`
     wrapping only `{{ loop(x.c) }}` → `'A&lt;li&gt;'`

   Both renders land on the *for-tag's own* site's answer for the
   deeper `{{ x.t }}` (`'A&lt;li&gt;'` either way — the for-tag's own
   site is `true` in one case and the nested nothing-wraps-anything-at-
   depth-2 default in the other works out the same by coincidence of
   the test values; the controlling fact is that in neither case does
   the *call-site* wrapping change what the deeper body's own `{{ }}`
   does). A naive "inherit whatever's live at the call site" model
   would get the `false`-site/`true`-wrap case wrong (predicting
   unescaped `'A<li>'`); it doesn't happen. The call site's wrapping
   only ever affects the *returned text*, crossing back through
   `{{ loop(x.c) }}`'s own output — ordinary, already-correct `{{ }}`
   behavior, no new mechanism needed for that half.

   This is exactly the "definition site, not call site" pattern
   Ginger's macro/`caller()`/block bodies already use for `{{ }}`
   output (ADR-0024's `Ctx.LexicalAutoescape`) — but it does **not**
   mean `Ctx.Autoescape` (the dynamic field filters/Safe-wrap read)
   needs pinning too: `LoopContext.__call__` (`runtime.py:574-585`)
   never touches `context.eval_ctx` at all. Recursion's only job is to
   re-run the same compiled body; the lexical/dynamic split that
   already exists is what makes that body behave identically at every
   depth with no extra state threading for the dynamic half.

A fourth point, `extra_end_rules`, was already closed by ADR-0032's own
Consequences note once ground-truthed precisely: upstream's
`parse_tuple(..., extra_end_rules=("name:recursive",))` stops a
bare-tuple iterable right after a comma if the next token is literally
`recursive` — and `if` is deliberately **not** in that list (a trailing
comma right before `if` is a real `TemplateSyntaxError` upstream, not a
second valid stop point).

## Decision

### Parsing
- `TGingerTplFor` gains a `Recursive: Boolean` field (`GingerTemplateAst.pas`).
  `ParseFor` (`GingerTemplateParser.pas`) sets it instead of failing
  once the `recursive` keyword is seen after the optional `if` test.
- `GingerParser.pas`'s `ParseTupleOrExpr` gains an `ExtraEndName: string`
  parameter: `AtTupleEnd` also stops right after a comma if the current
  token is that exact name. `GingerParseIterableTokens` passes
  `'recursive'`; every other call site passes `''` (unaffected) — in
  particular, `{{ 1, 2, recursive }}` in an output expression still
  treats `recursive` as an ordinary (if oddly named) variable, since
  that call goes through `ParseTop`, not `GingerParseIterableTokens`.

### Rendering (`GingerRender.pas`)
- A new `RenderForLevel` function renders **one level** of a recursive
  for — either the initial pass or a `loop(iterable)` re-entry — and
  returns a `TGingerValue` (Safe or not), never appends directly. It:
  1. Pins `Ctx.LexicalAutoescape` to `ForBaseline` (captured once, at
     the for-tag's own lexical position, *before* the iterable is even
     evaluated) for the whole call — covering both the body's own
     `{{ }}` statements and the final wrap decision, identically at
     every depth. `Ctx.Autoescape` (the dynamic field) is left
     untouched throughout, same as the macro/`caller()` pattern.
  2. Renders `ElseBody` (not `Body`) when `Items` is empty — including
     at a recursive leaf, so `loop([])` renders the else text rather
     than `''` (ground-truthed: `loop(x.c)` with `x.c=[]` and an
     `{% else %}E{% endfor %}` renders `'E'` at that leaf — upstream
     shares the *same* buffer/else-handling between the generated
     `loop()` function and the top-level for;
     `else_frame.buffer is loop_frame.buffer` in `compiler.py`).
  3. Otherwise builds `loop.*` per item exactly as the existing
     non-recursive path does, plus two new entries present on **every**
     loop dict regardless of `Recursive` (ground-truthed: a plain,
     non-recursive loop's own `loop.depth` is `1` upstream too, not
     something only a recursive loop has): `depth0` (this level's
     `Depth0` parameter) and `depth` (`Depth0 + 1`).
  4. Sets the loop dict's own `CallableVal` directly (`TGingerValue` is
     a flat record — this field already exists on a `gvDict` value;
     `GingerDictSet`'s whole-record-copy semantics carry it through
     every subsequent `GingerDictSet` call in the chain "for free") to
     `TGingerLoopCallable.Call`, on **every** loop, not only a recursive
     one's — cheaper than threading a second "is this one callable"
     branch through `GingerEval.pas`'s dispatch. A non-recursive loop's
     `TGingerLoopCallable.Node` is left `nil`; `Call` checks that first
     and raises upstream's exact message,
     `"The loop must have the 'recursive' marker to be called
     recursively."`, before touching anything else.
  5. Wraps the finished body text via `Ctx.EffectiveAutoescape` — laTrue/
     laFalse used directly, laDefer falling through to the live, dynamic
     `Ctx.Autoescape` — evaluated *while* the `ForBaseline` pin from
     step 1 is still in effect. **Deliberately not `GingerTextResult`**:
     that helper (used by macro/`caller()`/block-form `{% set %}`)
     always reads `Ctx.Autoescape` only, which is the call site's live
     value for those callers by design (ADR-0024) — exactly the thing
     ground-truthed point 3 above shows is *wrong* for a recursive for's
     own wrap decision.
- `TGingerLoopCallable` (already existed, for `cycle()`/`changed()`) is
  extended rather than replaced with a new class (it is already created
  once per level and already owns that level's `cycle`/`changed` state —
  matching upstream's one-`LoopContext`-per-level design) with `Node`,
  `Lookup`, `Overrides`, `Ctx`, `ForBaseline`, `Depth0`, and a new `Call`
  method: `loop(iterable)`. `Call` pushes/pops `Ctx`'s existing
  `PushLoad`/`PopLoad` recursion-chain guard (ADR-0011/0014, previously
  macro/include/extends/import-only) **around the re-entry only** — the
  initial, depth-0 call from `RenderBody`'s own `TGingerTplFor` branch
  never pushes one. Ground-truthed via `LoopContext.__call__`
  (`runtime.py:574-585`): it does nothing resembling a guard push itself
  — that's purely a Ginger-side safety net, same budget as everything
  else sharing `PushLoad` — and scoping it to the actual re-entry only
  (not every level's render) keeps an ordinary for loop's existing
  budget unchanged; a mutation check confirmed pushing on every level
  instead would roughly double `TestMacroRecursionNearDepthCapThroughForWithFilterSucceeds`'s
  effective chain length.
- `RenderBody`'s own `TGingerTplFor` branch dispatches on `Recursive`:
  when `True`, it calls `RenderForLevel` once (`Depth0 = 0`, no
  `PushLoad`) and appends the result through the *same*
  `Ctx.EffectiveAutoescape`-driven escape-or-concat logic the
  `TGingerTplOutput` case already uses for `{{ expr }}` — matching
  ground-truth point 2 above. The non-recursive path is otherwise
  byte-for-byte unchanged except for also setting `depth`/`depth0`/
  `CallableVal` on its `LoopDict` (point 3 above).
- `GingerEval.pas`'s `TGingerCall` dispatch gains one more branch after
  the existing `gvCallable` check: `(V.Kind = gvDict) and
  Assigned(TMethod(V.CallableVal).Code)` dispatches the same way. Every
  `gvDict`-constructing site in the codebase (`GingerEmptyDict`,
  `DumpFrame`, the dict-literal evaluator) was checked and confirmed to
  start from `Default(TGingerValue)` first, so `CallableVal.Code` is
  never garbage on an *ordinary* dict that was never meant to be
  callable — this new check can't accidentally jump through a stale
  function pointer.
- `GingerIterableToItems` (new, shared): the list/string/dict → items
  coercion the main for-loop already did inline, factored out so
  `loop(iterable)`'s argument goes through the exact same rules.

## Consequences
- A plain (non-recursive) `{% for %}` nested inside a recursive one's
  body shadows the outer `loop` with its own — ordinary scoping,
  nothing new — and calling *that* inner `loop(...)` raises the same
  non-recursive error, since it shadows rather than merging with the
  outer, recursive one. Its own `loop.depth` is `1` regardless of how
  deep the outer recursion currently is (ground-truthed).
- `loop.depth`/`loop.depth0` now exist on every for-loop, a small,
  intentional widening of ADR-0019/0020's original `loop.*` surface,
  justified purely by upstream parity (ground-truthed, not guessed).
- A genuinely unbounded recursive-for (e.g. `loop(...)` fed the same
  never-shrinking value every time via a careless `{% set outer = loop
  %}`-style template) is exactly as real a hazard as unbounded macro
  recursion — ground-truthed: real Jinja raises a bare `RecursionError`
  there, an uncaught native-stack hazard, not a clean template error.
  Ginger's existing `PushLoad`/`MaxLoadDepth` budget (ADR-0011/0014)
  now covers this case too, scoped to the actual re-entry per the point
  above, so it raises a catchable `EGingerEvalError` well before any
  FPC stack overflow.
- `{% set outer = loop %}` then calling `outer(...)` later works with no
  special-casing at all — `GingerDictSet`'s whole-record-copy semantics
  already carry a value's `CallableVal` through every subsequent
  `GingerDictSet` call "for free" (the same mechanism ADR-0020 relies on
  for `cycle`/`changed`), so a loop dict assigned to another name stays
  callable.
- Not implemented (genuinely out of scope, no upstream gap found while
  ground-truthing this ADR): nothing. The `extra_end_rules`
  comma-before-`recursive` case ADR-0032 flagged as a known, narrow gap
  is now closed by the same change that implements `recursive` itself.
