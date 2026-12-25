# ADR-0055: `GingerFromObject` — RTTI-based snapshot of a Pascal object into a `gvDict`

## Status
Accepted (2026-11-05).

## Context
A comparison against another FPC/Lazarus templating library
(PasTemplates, Go-`text/template`-syntax) surfaced a real convenience
gap: that library reads a live Pascal object's published properties
directly via RTTI, so an existing application object can be handed to
a template with no manual conversion step. Ginger had no equivalent —
every context value had to be built field-by-field via
`GingerStr`/`GingerInt`/`GingerDictSet` etc.

This is **not** a Jinja2 parity item. Python has no RTTI/published-
property distinction — `obj.attr` is just `getattr`, free of any
conversion step, and real Jinja2 templates can also call arbitrary
methods with arguments (`{{ user.get_full_name() }}`), confirmed by
ground-truthing against `jinja2==3.1.6`:

```python
t = env.from_string('x={{ o.x }} greet={{ o.greet("Ada") }}')
```

Both read access and method calls work with no registration step,
and attribute reads are live — a second `render()` call on the same
object reflects mutation in between. Neither half of that is free in
Pascal: RTTI gives a generic *read* mechanism for published
properties, but no generic *call with arguments* mechanism for
published methods (FPC's method RTTI doesn't carry a dynamic
invocation protocol the way Python's call protocol does) — so
"call a method from a template" still means registering it as a
`GingerCallable`, same as today, regardless of which design below is
picked. Only the property-read half was worth closing.

Two designs were prototyped (`prototype/` throwaway project, not
committed) before choosing:

1. **Eager snapshot into `gvDict`** — walk published properties once,
   build a plain `TGingerValue`. Reuses every existing dict/list
   filter, iteration, equality, and display path for free; zero
   changes to `GingerEval.pas` or any other engine file. Loses
   liveness: a mutation after the snapshot isn't seen.
2. **`gvObject`** — a new `TGingerValueKind` holding a raw `TObject`
   reference, resolved lazily on each attribute read. True liveness,
   but `TGingerValueKind` is a closed set switched on exhaustively by
   over a dozen sites (`GetAttr`, truthiness, equality,
   `GingerToDisplayString`, `{% for %}` iteration, several filters) —
   each would need its own deliberate answer for what a bare
   `gvObject` means. It also breaks the one ownership invariant every
   `TGingerValue` kind upholds except `gvNamespace`: a reference Ginger
   must never free, that the caller must keep alive for as long as any
   copy of the value might still be read — a new footgun class.

Both were prototyped end to end against a real `TPersistent` subclass
with scalar/enum/nested-object/`TStringList` published properties,
using the real `GingerValue.pas`. Option 1 was chosen: the liveness
win doesn't matter for the common case (render once from already-
final data), and it doesn't buy method calls either way, so it isn't
worth the closed-enum blast radius. `gvObject` is left as a possible
future ADR if a concrete need for mutation-visible context values
shows up.

### Addendum: checked whether FPC's extended RTTI closes the method-call
gap generically, instead of via a hand-written `GingerCallable` per
method. It doesn't, on either FPC generation actually tested:

- **FPC 3.2.2** (this project's compiler): the `Rtti` unit's
  `TRttiMethod.Invoke` exists, but `TRttiMethod.GetHasExtendedInfo` is
  hardcoded `False` and is only overridden by `TRttiIntfMethod`
  (interface-dispatched methods, e.g. for `TVirtualInterface`
  duck-typing) — never for an ordinary class's methods. Confirmed by
  compiling a real class with `{$RTTI EXPLICIT METHODS([vcPublic])}`:
  `TRttiType.GetMethod('Name')` returns `nil`.
- **FPC 3.3.1 trunk** (built from source at
  `D:\Projects\Pascal\fpc-trunk-build`, the vintage bundled with the
  Lazarus 5.0RC1 install found alongside it): the RTL side moved —
  `TRttiInstanceMethod` now exists specifically for class methods, with
  `HasExtendedInfo` hardcoded `True` — but the compiler's class-RTTI
  codegen (`objectdef_extended_rtti_class` in `ncgrtti.pas`) only ever
  emits the extended *properties* table, never a method table, for
  classes. Confirmed empirically: `GetMethods` on a real compiled class
  returns an empty array. Records do have a codegen call site for an
  extended method table, but testing a record with a public method
  still returned zero methods from `GetMethods`, while `GetFields` on
  the same record correctly found its field — so the method path is
  unfinished/non-functional end to end on this snapshot, for classes
  and records alike.

No action taken as a result (the point was to check for a cheaper
alternative to the status quo, not to build one): `GingerCallable`
wrapper functions remain the only working way to expose a method to a
template. Worth re-checking on a future stable FPC release if extended
method RTTI lands and actually round-trips through `GetMethods`/
`Invoke`.

## Decision

### `GingerFromObject(Obj: TObject; MaxDepth: Integer = 3): TGingerValue` in new unit `GingerRtti.pas`
Walks `Obj`'s published properties via `TypInfo.GetPropList`, building
a `gvDict`:

- Scalar kinds (`tkInteger`/`tkInt64`/`tkQWord`, `tkBool`, `tkFloat`,
  `tkChar`/`tkWChar`, every string kind) convert directly.
- `tkEnumeration` converts to its raw Pascal identifier via
  `GetEnumProp` (e.g. `psActive`) — no cleaned-up label, since no
  naming convention exists to derive one.
- `tkClass` recurses via `GingerFromObject` at `MaxDepth - 1`, except
  a `TStrings`-descended property, converted to a `gvList` of
  `gvString` instead (so `{% for %}`/`|length` work on it immediately,
  matching how real app code already uses `TStrings` as a sequence).
  A nil object property converts to `GingerNone`.
- Any other kind (`tkMethod`, `tkDynArray`, `tkSet`, `tkRecord`, ...)
  is silently omitted from the dict, not raised — one unsupported
  field shouldn't fail the whole conversion, matching how an
  `Undefined` context variable already behaves rather than erroring.
- `MaxDepth <= 0` returns `GingerStr('<ClassName>')` instead of
  recursing further — the only cycle/runaway-depth guard; a
  self-referencing object graph still terminates (as an increasingly
  truncated dict), not an infinite loop, since Pascal object graphs
  are typically shallow trees rather than Python-style arbitrary
  cycles. A dedicated seen-object cycle guard was deliberately left
  out as a known simplification, not a silent gap.

New unit, not folded into `GingerValue.pas`: it depends on `Classes`/
`TypInfo`, which the core engine has no reason to need otherwise. This
is a convenience layer on top of the public value-construction API
(`GingerStr`/`GingerDictSet`/etc.), not a core engine capability — a
Ginger consumer who doesn't need it pays nothing for its existence.

## Verification
Prototyped against a `TPersistent` descendant with scalar, `Boolean`,
`Double`, enum, nested-object, and `TStringList` published properties,
rendered through real Ginger templates (`{{ p.Name }}`,
`{{ p.Address.City }}`, `{% for t in p.Tags %}`, `{{ p.Tags|length }}`),
confirming nested recursion, `TStrings`→list conversion, and existing
filter/iteration machinery all work against a converted value with no
engine changes. Snapshot semantics confirmed explicitly: mutating the
source object after calling `GingerFromObject` does not change an
already-rendered result. 7 new tests in `TestGingerRtti.pas`. Full
suite: 658 tests, 0 unfreed memory blocks.

## Consequences
- An application can hand an existing Pascal object straight to a
  template's context (`Ctx.SetVar('p', GingerFromObject(Obj))`) with no
  manual per-field `GingerDictSet` boilerplate, closing the real
  convenience gap PasTemplates' RTTI binding has over Ginger.
- This is explicitly a snapshot, not a live view — mutating the source
  object after conversion has no effect on an already-converted value.
  Call `GingerFromObject` again to see new state. Documented here and
  in the unit's own comments so it's never assumed to be live.
- Calling a method from a template still requires registering it as a
  `GingerCallable` — `GingerFromObject` only ever reads data, matching
  its name; it never wires up behavior. Checked, not just assumed:
  neither FPC 3.2.2 nor FPC 3.3.1 trunk can generically invoke an
  ordinary class method via extended RTTI today (see the addendum
  above), so there is currently no cheaper alternative to the manual
  wrapper.
- `gvObject` (live, reference-based binding) remains unimplemented. If
  a real need for mutation-visible context values surfaces later, it
  gets its own ADR measuring the actual `case Kind of` blast radius
  first, not a retrofit of this one.
