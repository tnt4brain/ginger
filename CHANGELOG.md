# Changelog

Pre-1.0: any version may change behavior without a deprecation cycle.
Each entry is a release's `git tag -n` summary; see `docs/adr/` for
the full design history behind any item.

## Unreleased

- Fixed a compile failure in the 32-bit IDE: two `for` loops used an
  `Int64` control variable, which FPC doesn't support as a loop
  counter on 32-bit targets. `RangeFn` (the `range()` builtin) and
  `EvalBinary`'s integer-power loop now use a plain `Integer` counter,
  with the genuinely 64-bit value kept in a separate variable
  (ADR-0057).

## v0.11.1

- Fixed a build failure on FPC 3.2.4 and newer (`identifier idents no
  member "CCC"`): FPC's `unicodedata` unit renamed that field to `C3`
  partway between the 3.2.2 and 3.2.4 releases. `GingerUtf8.pas` now
  reads whichever name the installed FPC actually has (ADR-0056).
- Added `examples/flask-style/`, a runnable extends/block/super()/
  include demo.
- Added `fpmake.pp`, so Ginger can also install via `fppkg` alongside
  the existing Lazarus OPM/`.lpk` route.

## v0.11.0

- `GingerFromObject` (new `GingerRtti.pas` unit) — snapshots a Pascal
  object's published properties into a `gvDict` via `TypInfo` RTTI
  (scalars, enums, nested objects, `TStrings`-as-list), so an existing
  application object can go straight into a template's context with no
  manual `GingerDictSet` boilerplate (ADR-0055). A deliberate
  Ginger-only extension, not a Jinja2 parity item: it's a snapshot, not
  a live view, and calling a method still requires registering it as
  a `GingerCallable` — checked against both FPC 3.2.2 and FPC 3.3.1
  trunk, neither can generically invoke an ordinary class method via
  extended RTTI yet.
- 658 tests, 0 unfreed memory blocks.

## v0.10.0

- `Environment.RegisterGlobal` — Ginger's `env.globals` equivalent,
  per-`Environment` like `TrimBlocks`/`DefaultAutoescape`.
- Octal string escapes (`\ooo`), and a fix for a backslash-dropping
  fallback on an unrecognized escape (ADR-0052).
- Per-Environment filter/test registration, matching `env.globals`;
  `|map('name')` and friends' by-name dispatch now sees them too
  (ADR-0053).
- String/dict RHS unpacking for tuple-target `set`/`for` (closes
  ADR-0050's own last open gap).
- `|items` filter, correcting ADR-0043's conflation of it with the
  pre-existing `.items()` method (ADR-0054).
- Same-day gap-closure ADRs folded into the ADRs they closed
  (docs-only, no behavior change).
- ADR in-code comments compressed across all 21 `src`/`tests` files:
  ground-truthing narrative and upstream source-line citations
  trimmed to a terse ADR pointer; non-ADR and load-bearing algorithmic
  comments (e.g. Unicode `SpecialCasing`) left untouched.
- Added `CLAUDE.md`, `AGENTS.md`, and `CONTRIBUTING.md`.
- 651 tests, 0 unfreed memory blocks.

## v0.9.0

Pre-1.0 freeze: `{% raw %}`, block-form `{% filter %}`, call-site
`*args`/`**kwargs` unpacking, tuple-target `set`, `{% print %}`,
extended string escapes, `lipsum()`, README with provenance/BSD-3.

## v0.8.0

Filters-parity complete: groups A through F (ADR-0042..0047).

## v0.7.0

Render/eval feature batch: loop filters, recursive `for`,
`self.blockname()`, import hiding, sibling macro calls,
`trim_blocks`/`lstrip_blocks`, default globals, `namespace()`, the
`is`-test registry, a parser tag-closer fix (ADR-0032..0041).

## v0.6.0

Unicode casing parity: codepoint-aware indexing, Turkish/Azeri/
Lithuanian locales, `title`/`capitalize`, Final_Sigma/sharp-s/
dotted-I, Dutch "ij" (ADR-0025..0031).

## v0.5.0

Autoescape feature complete: `{% autoescape %}` tag, Environment
default, lexical/dynamic gap closed (ADR-0023/0024).

## v0.4.0

Rendering correctness: extends/`loop.*` fixes, callables return real
values, autoescape output, `Safe`-flag propagation (ADR-0018..0022).

## v0.3.0

Hardening pass: `super()`/`caller()` scoping fixes, whitespace
control, context-after-raise fix, duplicate-block guard
(ADR-0014..0017).

## v0.2.0

Template inheritance: `include`/`extends`/`block`, `super()`, macros,
`import`, call blocks/`caller()`/`varargs`-`kwargs` (ADR-0007..0013).

## v0.1.0

Core pipeline: lexer, parser, expression evaluator, `if`/`for`,
`set`/`with`, template loader and environment.
