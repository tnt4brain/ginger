# ADR-0049: `*args`/`**kwargs` unpacking at a call site

## Status
Accepted (2026-10-26).

## Context
`GingerParser.pas`'s `ParseCallArgs` already had a placeholder: `if
CurIsOp('*') or CurIsOp('**') then Fail('*args/**kwargs in a call are
not supported yet')`. This was the last tag/expression-level Jinja2
gap from the earlier inventory besides `{% raw %}`/block-form
`{% filter %}` (ADR-0048, closed separately). Ground-truthed against a
real `jinja2 3.1.6` install (`E:\Python`), reading `parser.py`'s
`parse_call_args` and `compiler.py`'s `signature` directly.

## Decision

### Grammar and ordering, copied from `parse_call_args`
A call's argument list may contain, in this order: positional args,
then at most one `*DynArgs`, then `name=value` keyword args, then at
most one `**DynKwargs`. A positional arg after `*DynArgs` or any
keyword arg, a keyword arg after `**DynKwargs`, or a second `*`/`**`
is a parse error (`'invalid syntax for function call expression'`,
matching upstream's own message for the same shape). `TGingerArgs`
(`GingerAst.pas`) gained two nilable fields, `DynArgs`/`DynKwargs:
TGingerNode`, alongside the existing `Positional`/`KwNames`/`KwValues`
— shared by calls, filters, and `is` tests, since all three already
go through the same `ParseCallArgs`/`TGingerArgs` plumbing.

`FreeArgs`/`DumpArgs`/`ArgsReferenceName` (`GingerAst.pas`) were
extended to cover the two new fields. `DumpArgs`'s `ToSExpr` shape
gained a trailing `(dynargs ...) (dynkwargs ...)` unconditionally
(`none` when absent) — this changed 9 pre-existing parser/
template-parser tests' expected strings (mechanical, no behavior
change).

### Evaluation: unpack after explicit args, same as upstream's codegen
`compiler.py`'s `signature()` just emits `f(args, kwargs, *dyn_args,
**dyn_kwargs)` and relies on Python's own call semantics. `GingerEval.pas`'s
`GingerEvalArgs` (the single function every call/filter/test site
already routes through) does the equivalent by hand: `*DynArgs`'s
value is coerced to items and appended after the explicit positional
args (not prepended); `**DynKwargs`'s value is merged into
`KwNames`/`KwValues`, raising if a key collides with an existing
explicit keyword arg (ground-truthed: `f(c=5, **{'c':3})` raises
Python's own "got multiple values for keyword argument 'c'" — Ginger
raises the same shape of error).

**`*DynArgs` coercion** (`DynArgsToPositional`) reuses the same
list/string/dict-keys coercion `GingerIterableToItems` (`GingerRender.pas`)
already uses for `{% for %}`, including that function's leniency of
iterating `Undefined` as empty rather than raising (ground-truthed:
real Jinja's base `Undefined.__iter__` also yields nothing, so
`*missing_var` correctly unpacks to zero items, falling through to
each macro param's own default). A concrete non-iterable value (int,
float, bool, None, a callable) raises `'value after "*" must be an
iterable'`.

**`**DynKwargs` coercion** (`ApplyDynKwargs`) only accepts a dict —
including `Undefined`, unlike `*DynArgs`'s leniency, since real
Jinja's `**` also fails on an undefined mapping (it calls `.keys()`,
which `Undefined` doesn't provide). Raises `'argument after "**" must
be a mapping'` otherwise.

These two helpers duplicate rather than reuse `GingerIterableToItems`
directly: that function lives in `GingerRender.pas`, which depends on
`GingerEval.pas`, not the other way around, so calling it from
`GingerEval.pas` would be circular. The duplication is small (~15
lines) and intentionally diverges in one respect: a non-iterable
value for `*DynArgs` raises here, whereas `GingerIterableToItems`
silently iterates such a value as empty for `{% for %}` — an
established, separate leniency for that tag that this ADR does not
disturb or extend.

### Wiring: no new AST node, every existing walker updated
No new `TGingerNode` subtype was needed — `DynArgs`/`DynKwargs` are
just two more optional child-expression fields on the existing,
already-shared `TGingerArgs` record, so every site that already walks
`Args.Positional`/`Args.KwValues` for "does this expression reference
name X" (`ArgsReferenceName`, which backs ADR-0010's catch-all
`varargs`/`kwargs` opt-in detection) needed the same two extra
`ExprReferencesName` calls to see names used only inside `*`/`**`.
Confirmed necessary (not merely thorough) via a mutation test: deleting
those two lines and rebuilding reproduced exactly the failure a real
missing-wiring bug would cause — a wrapper macro forwarding its own
catch-all via `inner(*varargs)` or `inner(**kwargs)` stopped
qualifying for the catch-all at all and raised "too many positional
arguments"/"unexpected keyword argument" — then the lines were
restored and the suite went green again.

## Verification
Ground-truthed per behavior against a real Jinja render: ordering
rules and error shapes (positional-args-order Python script, this
session), `*dict`/`*string`/`*Undefined` unpacking, `**dict` merging,
duplicate-keyword raising, non-iterable/non-mapping raising, the
wrapper-macro-forwarding-catch-all shape. 19 new tests: 5 parser
(`ToSExpr` shape plus the 4 ordering-error rejections), 14 render
(positional/keyword unpacking, dict/string/Undefined coercion,
non-iterable/non-mapping/duplicate-key errors, filter- and
test-call-site unpacking, the two wrapper-macro-forwarding cases). One
dense-expression entry (`'f(1, *a, k=2, **kw)'`) added to the existing
`TestEveryPrefixOfDenseExpressionsParsesOrRaisesCleanly` heaptrc sweep,
so every truncation of the new parse path is leak-checked too.

Full suite: 591 tests, 0 unfreed memory blocks.

## Consequences
- `*args`/`**kwargs` unpacking now works uniformly at every call site
  that already shared `TGingerArgs`: plain function/macro calls,
  `|filter(...)`, and `is test(...)`.
- **Accepted, documented gap, not fixed here**: `is` tests only ever
  receive `Positional` at the call site (`TestFunc(V, Positional)` in
  `GingerEval.pas`) — `KwNames`/`KwValues` are evaluated (so a
  duplicate-keyword error still fires correctly) but then silently
  dropped before reaching the test function. This predates this ADR
  and was already true for an ordinary `name=value` keyword argument
  to a test; `**kwargs` unpacking at a test call site inherits the
  same pre-existing gap rather than introducing a new one. Revisit
  only if a built-in test that takes a keyword argument is ever added
  (none currently do).
- Still open, out of scope for this ADR: `*args`/`**kwargs` at a
  *macro definition*'s own parameter list (Python's `def f(*args,
  **kwargs)`) — this ADR only closes the *call-site* unpacking gap;
  Ginger's existing catch-all `varargs`/`kwargs` (ADR-0010) already
  covers the definition side via a different, opt-in mechanism.
  Extended string escapes (`\xHH`/`\uXXXX`), tuple-target `{% set a, b
  = ... %}`, plain `{% print %}`, and `lipsum()` remain open per the
  earlier gap inventory.
