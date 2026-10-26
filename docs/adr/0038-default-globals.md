# ADR-0038: Default globals (range, dict, cycler, joiner)

## Status
Accepted (2026-10-26). Partially superseded by ADR-0039 (namespace()):
the lifetime deviation described below (a cycler/joiner's Binder freed
when its creating frame pops) no longer holds -- ADR-0039 moved Binder
ownership to `Ctx.OwnObjectAtRoot`, so these objects now live for the
whole render instead.

## Context
A sweep of Ginger against a real `jinja2 3.1.6` (`E:\Python`, not memory)
found that Ginger implements none of Jinja's default global namespace
(`jinja2.defaults.DEFAULT_NAMESPACE`): `range`, `dict`, `cycler`, `joiner`,
`namespace`, `lipsum`. `range()`/`namespace()` in particular are extremely
common in real templates.

This ADR implements `range`, `dict`, `cycler`, and `joiner`. `namespace`
and `lipsum` are deliberately out of scope:

- **`namespace()`** needs a real mutable-reference value (its whole
  purpose is surviving a `{% for %}`/`{% if %}` frame pop via
  `{% set ns.attr = value %}`), which also needs a NEW assignment-target
  syntax Ginger's `{% set %}` doesn't have at all today (`ParseSet` only
  accepts a single bare name -- confirmed by reading it, not assumed).
  That is ADR-0039, next.
- **`lipsum()`** generates random lorem-ipsum text, which can't be
  ground-truthed byte-for-byte the way everything else in this project
  is. Backlogged, not pursued here.

All behavior below was ground-truthed against a real `jinja2.Environment()`
before writing any code.

## Decision

### Resolution order (`GingerEval.pas`)
Globals are a **fallback in name lookup**, consulted only when
`GingerContext.GetVar` finds nothing bound under that name in any frame --
ground-truthed: `render(range="shadowed")` makes `{{ range }}` print
`"shadowed"`, not the builtin, matching upstream's context-over-globals
resolution order exactly. New `GingerGlobals.GingerLookupGlobal` is the
single entry point; it returns `False` for any other name, leaving the
existing `Ctx.GetVar` → `gvUndefined` behavior untouched.

### `GingerGlobals.pas` (new unit)
Every global is a method of one `TGingerGlobalBinder` instance created
fresh per name resolution (not per call) -- `TGingerCallableFunc` is
declared `of object` (an "of object" call passes a hidden Self, which a
plain function has nothing to supply -- confirmed as a real compile error
when `RangeFn`/`DictFn` were first written as plain functions, not
assumed). The Binder is owned by whatever `Ctx` frame was live when the
name was resolved (`Ctx.OwnObject`), same lifetime deviation already
accepted for macros defined inside a loop body (ADR-0009).

- **`range([start,] stop[, step])`**: materialized eagerly into a
  `gvList` of `gvInt` (no lazy-range value kind exists). Arguments must
  be `gvInt` -- ground-truthed: upstream's `range(2.5)` raises
  `"'float' object cannot be interpreted as an integer"`, no numeric
  coercion at all, unlike the rest of Ginger's arithmetic. A zero step
  raises (`"range() arg 3 must not be zero"`, matching upstream's own
  wording this once since it's a direct, well-known message). Element
  count computed up front, one `SetLength` call.
- **`dict(**kwargs)` / `dict(mapping)`**: a single positional `gvDict`
  argument copies it; kwargs win on a key collision with that mapping
  (matches Python's own `dict(mapping, **kwargs)`).
- **`cycler(*args)`**: returns a `gvDict` with `next`/`current`/`reset`
  keys, each a method of a new `TGingerCyclerObject`.
  - `next()` returns the current item and advances.
  - `current` is a bare attribute (no `()`), ground-truthed as a true
    *live* property, not a value snapshot taken when `cycler()` was
    first called -- `"{{ c.next() }}{{ c.current }}"` prints `"ab"`, not
    `"aa"`. This needed a new mechanism (see `AutoInvoke` below), since
    nothing in Ginger's value model previously supported a dict entry
    that re-computes on every bare read.
  - `reset()` returns `None` and restarts at the first item --
    ground-truthed: `"{{ c.reset() }}"` literally prints `"None"`, not
    `""` or the cycler itself.
  - `cycler()` with no items raises (`"cycler() needs at least one
    item"`); `c.current()` (an explicit call, upstream has no such
    method) raises Ginger's generic "function calls are not supported
    yet" -- the `AutoInvoke` GetAttr already consumed the call before
    the `Call` node sees anything `gvCallable` to invoke. Matches
    upstream's own shape (calling a non-callable also raises there),
    just with a different message.
- **`joiner(sep=", ")`**: first call returns `''` (never Safe -- ground-
  truthed: a joiner's own first-call output is never Markup upstream
  either way); every later call returns `Sep` **unchanged**, as a whole
  value, not re-wrapped as a plain string -- ground-truthed:
  `joiner("<br>"|safe)` under autoescape keeps the separator unescaped
  (`Joiner.__call__` returns `self.sep` verbatim upstream, so a Markup
  separator stays Markup all the way through, even though the text
  joined around it is still plain and would be escaped if it contained
  markup itself).

### `GingerValue.pas` -- new `AutoInvoke` flag
`TGingerValue` gains `AutoInvoke: Boolean` (same shape as ADR-0021's
`Safe` flag: meaningless except on a `gvCallable`, always `False` unless
a constructor sets it). `GingerAutoInvokeCallable` is the matching
constructor. `GingerEval.pas`'s bare-`GetAttr` path (not a `Call`) now
invokes an `AutoInvoke` callable with zero arguments and returns that,
instead of handing back the raw callable -- the only way to give
`cycler(...)`'s `current` live-property semantics without inventing a
whole new value kind.

## Tests
All in `TestGingerRender.pas`, 22 new cases:
- `range`: two-arg half-open interval, single-arg starts at 0, negative
  step, zero-step raise, context-variable shadowing the global, `is
  defined`, passed around as a first-class value (`{% set r = range %}`),
  the display-deviation pin (`{{ range(3) }}` → `"[0, 1, 2]"`, not
  upstream's `"range(0, 3)"`), float-argument rejection.
- `dict`: kwargs form, mapping-copy form.
- `cycler`: next-cycles-in-order, current-is-live (a real discriminator:
  a stored-at-creation snapshot would print `"aa"`, not the asserted
  `"ab"`), reset-returns-None-and-restarts, no-items raise (asserting
  the message mentions "cycler", not just "some exception" -- without
  that, removing the explicit guard would still "pass" via an
  accidental `EDivByZero` from `Pos mod 0`), `current()` explicit-call
  raise.
- `joiner`: first-call-empty-then-separator, default separator,
  Safe-separator-stays-Safe-under-autoescape.
- **Import-boundary lifetime, 3 cases** (see Consequences below for why
  these exist): a module-level `{% set c = cycler(1,2,3) %}` read via
  both `{% import %}` and `{% from import %}` after the module's own
  `ModuleCtx` is freed; a module re-exporting the bare `cycler` global
  itself (`{% set mk = cycler %}`), called by the *importer*.
- **Mutation-confirmed**: the three import-lifetime tests were run
  against a deliberately reintroduced version of the original (buggy)
  design -- `TGingerGlobalBinder` holding the `Ctx` live at
  `cycler()`-call time and delegating `OwnObject` to it, rather than
  owning its own built objects -- and `TestImportedCyclerFactoryCalled-
  ByImporterStillWorks` crashed with `EAccessViolation` in
  `TGingerContext.OwnObject`, plus 2 unfreed blocks, exactly as
  predicted; restoring the real design brought the suite back to
  385/385 green, 0 unfreed. The other 21 new tests were not separately
  mutation-run.
- Full suite: 385 tests, 0 unfreed memory blocks.

## Consequences
- `range`/`dict`/`cycler`/`joiner` now work anywhere real Jinja allows
  them, including as first-class values (`{% set r = range %}`) and
  across `{% import %}`/`{% from import %}` boundaries.
- **Display deviation, deliberate**: `range()` prints as a plain list
  (`"[0, 1, 2]"`), not upstream's `range` object repr (`"range(0, 3)"`).
  Iterating it, `|length`, `|first`, `|last` etc. all behave identically
  either way -- the deviation only shows up if a template literally
  prints an un-indexed, un-iterated `range(...)` result, which no
  realistic template does.
- **`dict()` gap, narrower than upstream**: a list-of-pairs argument
  (Python's `dict([(k, v), ...])`) is not supported, only a single
  mapping argument or kwargs.
- **A real use-after-free bug was found and fixed before this shipped,
  caught by advisor review, not by any test that existed at the time**:
  the first design gave `TGingerGlobalBinder` a stored `Ctx` reference
  (captured at `cycler()`/`joiner()` call time) and had it delegate
  `OwnObject` calls to that `Ctx` directly. For a module-level cycler
  exported through `{% import %}`, that `Ctx` is the import's own
  throwaway `ModuleCtx`, freed immediately after
  `ImportModuleNamespace` finishes rendering the module -- a later
  `.next()`/`.current` call from the *importer* then dereferenced freed
  memory. `ImportModuleNamespace`'s `TakeOwnedObjects` transfer loop
  re-owns a `TGingerGlobalBinder` under the real, live `OwnerCtx` (the
  generic fallback path, since `TGingerGlobalBinder` isn't special-cased
  the way `TGingerMacroCallable`/`TGingerSelfBlockCallable` are), but
  nothing patches the Binder's own internal `Ctx` field to match -- so
  it kept pointing at the now-freed `ModuleCtx` regardless. Fixed by
  having `TGingerGlobalBinder` own the objects it builds *itself*
  (`FOwned`, freed in its own destructor) instead of delegating to
  whatever `Ctx` happened to be live at creation time -- this sidesteps
  the retargeting problem entirely, since the Binder's own lifetime (not
  its contents' lifetime) is the only thing any `Ctx` needs to track.
  Reproduced via mutation testing (see Tests above) before and after the
  fix to confirm it was both real and actually closed.
- **Logged to the backlog, not pursued here** (ground-truthed during
  this ADR's own sweep, out of scope for this slice):
  - `namespace()` -- ADR-0039, next. Needs `{% set ns.attr = value %}`
    (a real new assignment-target syntax) plus a genuine mutable-
    reference value, not just a Ctx-ownership fix like this ADR's.
  - `lipsum()` -- non-deterministic output, can't be ground-truthed;
    backlogged indefinitely.
  - `{% set a, b = 1, 2 %}` (tuple-target `{% set %}`) -- ground-truthed
    as valid upstream syntax (`Environment().from_string('{% set a, b =
    1, 2 %}{{ a }}{{ b }}').render()` → `"12"`); Ginger's `ParseSet`
    only accepts a single bare name. Unrelated to this ADR's own scope,
    noted for a future ADR.
