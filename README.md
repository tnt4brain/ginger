# Ginger

Ginger is a template engine for Free Pascal / Lazarus that implements
Jinja2's template syntax — the same `{{ }}`, `{% if %}`, `{% for %}`,
filters, macros, and template inheritance that Python/Flask/Django
developers already know — as a native FPC library, with no Python
runtime involved.

It exists so an FPC web application can render HTML (or any other
text format) the same way a modern Python or Node app does: designers
and frontend developers write `.html` templates in a syntax that is
widely documented and tool-supported, and the backend renders them
through a fast, native, memory-checked library.

## Status

Pre-1.0, unpublished, no external users yet. The engine itself is
solid: 658 automated tests, 0 unfreed memory blocks on every run, and
every feature is implemented against a ground-truthed reading of real
Jinja2's own source (not guessed from documentation) — see
`docs/adr/` for the full, numbered design history, including every
accepted gap versus upstream Jinja2. Licensed BSD-3-Clause (see
`LICENSE`).

**Feature parity target: Jinja2 3.1.6 specifically**, not "whatever
Jinja2 does" in the abstract. Every ADR's ground-truthing was done
against a real, installed `jinja2==3.1.6`, and every behavior this
README or an ADR calls "matching upstream"/"ground-truthed" means
matching that exact release — not a later or earlier Jinja2 version,
and not the Jinja2 docs, which lag and occasionally disagree with the
installed package's actual behavior. A future Jinja2 release changing
some edge case does not retroactively make Ginger's 3.1.6-ground-
truthed behavior wrong; revisiting the target version is a deliberate
decision for a future ADR, not something that happens silently.

## Why Jinja2 syntax, specifically

Jinja2 is the most widely used template language in the Python web
world (Flask's default, and Django's own syntax is a close cousin).
Implementing that *syntax* in Pascal — rather than inventing a new
template language — means:

- Existing `.html`/`.txt`/`.xml` templates, editor syntax highlighting,
  and documentation written for Jinja2 mostly apply as-is.
- A team with any Python/Flask/Django background can write Ginger
  templates on day one.
- Design decisions (operator precedence, autoescaping rules,
  whitespace control, how `{% for %}` handles a missing variable,
  and so on) have a known-correct reference implementation to check
  against, instead of being invented from scratch.

Ginger is **not** a Python binding and does not embed Python. It is a
from-scratch Pascal implementation of the lexer, parser, and
evaluator for that syntax.

## 101: getting started with no Python or Jinja background required

A *template* is a text file with ordinary content plus a small number
of special markers:

- `{{ expression }}` — prints a value.
- `{% statement %}` — control flow: conditionals, loops, variable
  assignment, reusable blocks.
- `{# comment #}` — removed from the output entirely.

That's the whole syntax surface for everyday use. A minimal template:

```
Hello, {{ name }}!

{% if items %}
<ul>
{% for item in items %}
  <li>{{ item }}</li>
{% endfor %}
</ul>
{% else %}
<p>No items.</p>
{% endif %}
```

### Rendering it from Pascal

Ginger's own package unit is `GingerLib` (`src/GingerLib.lpk`); add it
as a dependency of your project (or add its individual units,
listed below, to your project/package manually). The units you'll
touch directly for basic rendering are `GingerLoader`, `GingerContext`,
and `GingerValue`.

```pascal
program HelloGinger;

{$mode objfpc}{$H+}

uses
  SysUtils, GingerLoader, GingerContext, GingerValue;

var
  Loader: TGingerDictLoader;
  Env: TGingerEnvironment;
  Ctx: TGingerContext;
  Items: TGingerValueArray;
begin
  // A TGingerDictLoader keeps templates in memory by name -- handy
  // for embedding templates in your binary or for quick experiments.
  // For templates that live as files on disk, use
  // TGingerFileSystemLoader(BaseDir) instead; both expose the same
  // Load method shape, so either can be assigned to Env.Loader.
  Loader := TGingerDictLoader.Create;
  Loader.SetTemplate('hello.html',
    'Hello, {{ name }}!' + LineEnding +
    '{% for item in items %}- {{ item }}' + LineEnding + '{% endfor %}');

  Env := TGingerEnvironment.Create;
  Env.Loader := @Loader.Load;
  Env.DefaultAutoescape := True; // escape HTML-unsafe characters by default

  Ctx := TGingerContext.Create;
  try
    Ctx.SetVar('name', GingerStr('World'));

    Items := nil;
    SetLength(Items, 2);
    Items[0] := GingerStr('first');
    Items[1] := GingerStr('second');
    Ctx.SetVar('items', GingerList(Items));

    WriteLn(Env.RenderTemplate('hello.html', Ctx));
  finally
    Ctx.Free;
    Env.Free;
    Loader.Free;
  end;
end.
```

That's the entire integration surface for a basic use case: a loader
to find template source by name, an environment to parse/cache
templates and drive the render, a context to hold the variables a
template sees, and `GingerValue`'s `Ginger*` constructors (`GingerStr`,
`GingerInt`, `GingerFloat`, `GingerBool`, `GingerList`,
`GingerEmptyDict`/`GingerDictSet`, `GingerNone`) to build those
variables' values.

### What's supported

#### Expressions

Arithmetic, comparisons, `and`/`or`/`not`, string concatenation with
`~`, attribute/index access, ternary `a if b else c`.

```
{{ 1 + 2 * 3 }}                 {# arithmetic #}
{{ a == b and not c }}          {# comparisons, and/or/not #}
{{ "foo" ~ bar }}                {# string concatenation #}
{{ user.name }}  {{ items[0] }} {# attribute / index access #}
{{ "yes" if cond else "no" }}   {# ternary #}
```

Source: `GingerExprLexer.pas` (lexing), `GingerParser.pas` (parsing),
`GingerEval.pas`/`GingerValue.pas` (evaluation).

#### Control flow

`if`/`elif`/`else`, `for`/`else`, `set` (inline and block forms),
`with`, `autoescape`.

```
{% if user %}
  Hello, {{ user.name }}!
{% elif guest %}
  Hello, guest!
{% else %}
  Please log in.
{% endif %}

{% for item in items %}
  {{ item }}
{% else %}
  No items.
{% endfor %}

{% set total = price * qty %}
{% with x = 1 %}{{ x }}{% endwith %}
```

Source: `GingerTemplateParser.pas` (parsing), `GingerRender.pas`
(execution).

#### Template composition

`extends`/`block`/`super()`, `include`, `import`/`from import`.

```
{# layout.html #}
<title>{% block title %}Default title{% endblock %}</title>

{# page.html #}
{% extends "layout.html" %}
{% block title %}{{ super() }} - Page{% endblock %}
{% include "_nav.html" %}
{% from "macros.html" import greet %}
```

Source: `GingerTemplateParser.pas` (parsing), `GingerRender.pas`
(execution, including `extends`'s block-resolution and `super()`).

#### Macros

Including the catch-all `varargs`/`kwargs` parameters and
`*args`/`**kwargs` unpacking at any call site: a plain call, a
`|filter(...)`, or an `is test(...)`.

```
{% macro greet(name, greeting="Hello") %}
  {{ greeting }}, {{ name }}!
{% endmacro %}

{{ greet("World") }}
{{ greet(*names, **opts) }}
```

Source: `GingerRender.pas` (macro definition, argument binding, and
`varargs`/`kwargs`/unpacking at call sites).

#### Assignment

Tuple-target `{% set a, b = ... %}` / `{% for a, b in ... %}` (a
string or dict RHS unpacks per-character/per-key, same as a list);
plain `{% print %}`.

```
{% set a, b = 1, 2 %}
{% for key, value in mydict.items() %}{{ key }}={{ value }}{% endfor %}
{% print "debug: " ~ value %}
```

Source: `GingerRender.pas` (tuple/string/dict unpacking for `set` and
`for`).

#### Built-ins

A library of filters and tests, plus globals `range`/`dict`/
`cycler`/`joiner`/`namespace`/`lipsum`.

```
{{ name | upper | truncate(10) }}
{% if x is even %}even{% endif %}
{% for i in range(5) %}{{ i }}{% endfor %}
{{ dict(a=1, b=2) }}
```

Source: `GingerFilters.pas` (filters and tests), `GingerGlobals.pas`
(`range`/`dict`/`cycler`/`joiner`/`namespace`/`lipsum`).

#### Whitespace control

`{% raw %}`, `-`/`+` trim markers, `trim_blocks`/`lstrip_blocks`.

```
{% raw %}{{ not evaluated here }}{% endraw %}

{%- if x -%}
trimmed
{%- endif -%}
```

Source: `GingerLexer.pas` (`{% raw %}`, `-`/`+` markers,
`TrimBlocks`/`LstripBlocks` — ADR-0037, ADR-0048).

#### String literals

`\n`/`\t`/`\r`/`\a`/`\b`/`\f`/`\v`, `\'`/`\"`/`\\`, 1-3-digit `\ooo`
octal escapes, and `\xHH`/`\uXXXX`/`\UXXXXXXXX` Unicode escapes; any
other `\` is kept literally (`\q` stays `\q`, matching upstream).

```
{{ "line1\nline2\t\x41\u00e9" }}
```

Source: `GingerExprLexer.pas` (string-literal escape handling).

Every accepted gap versus real Jinja2 — what's deliberately not
implemented yet, and why — is listed in the "Consequences" section of
the relevant ADR under `docs/adr/`; nothing is silently missing
without a documented reason.

## Example: a Flask-shaped template layout

`examples/flask-style/` is a runnable example of the composition
features above used together the way a real site would: a
`templates/` directory with a base `layout.html` (blocks for
`title`/`content`/`footer`), a shared `_nav.html` pulled in via
`{% include %}`, and two pages (`index.html`, `about.html`) that
`{% extends %}` the layout — `about.html`'s `footer` block also calls
`{{ super() }}` to keep the base's copyright line. `lazbuild
flasksite.lpi && ./flasksite.exe` builds the context in Pascal and
prints both rendered pages. See that directory's own `README.md`.

### Deliberate divergences (opt-in)

A handful of behaviors depart from upstream Jinja2 on purpose, gated
behind an explicit opt-in so a template that doesn't ask for them
behaves exactly like real Jinja:

- `Ctx.TitlecaseWords` — the `title` filter uses true Unicode
  titlecasing instead of a plain uppercase-first rule, only when set.
  This also covers the Latin digraphs used in Serbian/Croatian
  orthography (dž/lj/nj) and Czech/Slovak dz, each mapped to its own
  distinct titlecase codepoint rather than plain uppercase — no
  separate locale needed, since these are specific precomposed
  codepoints, not a language-wide rule.
- `Ctx.Locale = 'tr'` / `'az'` — Turkish/Azeri "dotted/dotless I"
  casing exceptions (plain ASCII `I`/`i` map differently than
  Unicode's locale-independent default).
- `Ctx.Locale = 'lt'` — Lithuanian casing exceptions (dot-above
  preservation/removal around accented letters).
- `Ctx.Locale = 'nl'` — Dutch "ij" digraph capitalization rules for
  `title`/`capitalize`.

See the relevant ADRs under `docs/adr/` (ADR-0027 through ADR-0031)
for the ground-truthed details of each.

### Custom filters and tests

`GingerFilters` exports the same registration calls the built-ins
themselves are wired up through, so a user-defined filter or `is`
test is a first-class citizen, not a workaround:

```pascal
uses GingerValue, GingerFilters;

function FilterShout(const Value: TGingerValue;
  const Args: TGingerValueArray; const KwNames: array of string;
  const KwValues: TGingerValueArray): TGingerValue;
begin
  Result := GingerStr(UpperCase(GingerToDisplayString(Value)) + '!!!');
end;

function TestIsTheAnswer(const Value: TGingerValue;
  const Args: TGingerValueArray): Boolean;
begin
  Result := GingerToDisplayString(Value) = '42';
end;

GingerRegisterFilter('shout', @FilterShout);
GingerRegisterTest('theanswer', @TestIsTheAnswer);
```

Once registered, `{{ "hello" | shout }}` and `{% if x is theanswer %}`
work exactly like a built-in. A filter that needs to know whether
autoescape is on (or the active locale/titlecasing setting) registers
instead as a `TGingerEvalCtxFilterFunc` via
`GingerRegisterEvalCtxFilter` — see `upper`/`lower`/`join` in
`GingerFilters.pas` for worked examples of that signature.

Registration through `GingerRegisterFilter`/`GingerRegisterEvalCtxFilter`/
`GingerRegisterTest` is global and process-wide, not scoped to a single
`Environment` — call one of these once at startup, and it applies to
every `Environment` in that process, including ones created later. For
two `Environment`s with two different filter/test sets, see
`Env.RegisterFilter`/`RegisterEvalCtxFilter`/`RegisterTest` below.

### Per-Environment filters and tests

Real Jinja2's `env.filters`/`env.tests` are plain dicts scoped to one
`Environment` — two `Environment`s in the same process can register
different filters, even though `GingerRegisterFilter` above cannot.
`TGingerEnvironment` has the matching per-instance calls:

```pascal
Env.RegisterFilter('shout', @FilterShout);
Env.RegisterEvalCtxFilter('loud', @EvalCtxFilterLoud);
Env.RegisterTest('theanswer', @TestIsTheAnswer);
```

These use the same `TGingerFilterFunc`/`TGingerEvalCtxFilterFunc`/
`TGingerTestFunc` types as the process-wide registration above. A
filter or test registered on `Env` shadows a process-wide one of the
same name (of either kind) for every render through that `Env`,
including one reached via `{% include %}` or `{% import %}` — but
two different `Environment`s never see each other's registrations.
Registering the same name twice on the same `Env` overwrites the
earlier value, same as `RegisterGlobal`.

`|map('name')`/`|select(...)`/`|reject(...)`/`|selectattr(...)`/
`|rejectattr(...)`'s by-name filter/test dispatch also sees
Environment-registered filters/tests, same precedence as above (see
ADR-0053).

### Custom globals

This is Ginger's equivalent of real Jinja2's `Environment.globals` —
a value (or callable) available in every template rendered through a
given `TGingerEnvironment`, without passing it as render data each
time:

```pascal
Env.RegisterGlobal('appName', GingerStr('Ginger'));
Env.RegisterGlobal('now', GingerCallable(@CurrentTimestamp));
```

`{{ appName }}` and `{{ now() }}` then work in any template rendered
through `Env`, including one reached via `{% include %}` or
`{% import %}`. Unlike `GingerRegisterFilter`/`GingerRegisterTest`
above, this is scoped to the one `Environment` — two `Environment`s in
the same process can register different globals — because
`TGingerEnvironment` already owns exactly this kind of per-instance
configuration (`TrimBlocks`, `DefaultAutoescape`, …).

Two precedence rules, both matching real Jinja:

- A plain context variable of the same name always wins over a
  registered global (`Ctx.SetVar('appName', ...)`, or data passed into
  render, beats `Env.RegisterGlobal('appName', ...)`).
- A registered global *can* shadow one of the six hardcoded names
  (`range`/`dict`/`cycler`/`joiner`/`namespace`/`lipsum`) — real Jinja's
  `env.globals` is a plain dict those six live in too, and reassigning
  one of its keys overrides it the same way.

Registering the same name twice overwrites the earlier value, matching
a dict's own semantics — there is no separate "unregister" call.

### Binding an existing Pascal object

`GingerRtti.GingerFromObject` converts a real Pascal object's published
properties into a plain `gvDict`, via RTTI, so an object your
application already has can go straight into a template's context with
no manual per-field `GingerDictSet` call:

```pascal
uses GingerRtti;

Ctx.SetVar('user', GingerFromObject(CurrentUser));
```

```
Hello, {{ user.Name }}! Your city: {{ user.Address.City }}.
```

A nested object property recurses the same way (up to a configurable
depth, default 3); a `TStrings`-descended property converts to a
`gvList` so it's immediately usable with `{% for %}`/`|length`; a nil
object property reads back as Ginger's `None`.

This is a **snapshot taken at the moment you call it**, not a live
view — mutating the Pascal object afterward doesn't change an
already-converted value. Call `GingerFromObject` again to pick up new
state. It also only ever reads data: calling a method from a template
still means registering it with `Env.RegisterFilter`/a global callable,
same as any other custom behavior. See ADR-0055 for the full design
rationale, including why a live-reference alternative (`gvObject`) was
considered and not built.

## Integrating with a web framework: mORMot2 / Brook

Ginger renders a template to a `string`. It has no dependency on any
particular web framework, HTTP stack, or I/O model — which means
wiring it into **mORMot2** or the **Brook Framework** is the same
small amount of glue either way: build a `TGingerContext` from the
request/route data, call `Env.RenderTemplate`, and write the result
to whatever response object that framework gives you.

No ready-made adapter package exists for either framework yet — this
is a conceptual sketch of the integration shape using Ginger's real,
existing public API, not a claim that `GingerMormot`/`GingerBrook`
units ship today.

### mORMot2 sketch

A mORMot2 HTTP server method typically ends by setting a response
body string. A Ginger-backed handler would look like:

```pascal
function TMyServer.RenderHello(Ctx: THttpServerRequest): Cardinal;
var
  TplCtx: TGingerContext;
begin
  TplCtx := TGingerContext.Create;
  try
    TplCtx.SetVar('name', GingerStr(Ctx.InURI)); // whatever your route data is
    Ctx.OutContent := GingerEnv.RenderTemplate('hello.html', TplCtx);
    Ctx.OutContentType := 'text/html; charset=utf-8';
    Result := 200;
  finally
    TplCtx.Free;
  end;
end;
```

`GingerEnv` here is a single, long-lived `TGingerEnvironment` created
once at server startup (its template cache is why: creating it per
request would reparse every template on every hit).

### Brook Framework sketch

Brook's request handlers typically write directly to a response
stream/writer. The same pattern applies — build a context, render,
write the string:

```pascal
procedure TMyHelloAction.Get;
var
  TplCtx: TGingerContext;
begin
  TplCtx := TGingerContext.Create;
  try
    TplCtx.SetVar('name', GingerStr(Request.Params.Values['name']));
    Response.ContentType := 'text/html; charset=utf-8';
    Response.Write(GingerEnv.RenderTemplate('hello.html', TplCtx));
  finally
    TplCtx.Free;
  end;
end;
```

In both cases, the integration point is exactly one call —
`Env.RenderTemplate(Name, Ctx)` — so adapting Ginger to a framework
you already use is mostly a question of where that framework wants
you to read inbound request data from, and where it wants the
rendered string written to. If there's real appetite for a
ready-made adapter unit for either framework, that's a natural
follow-up contribution — see `docs/adr/` for the project's design
process if you're considering one.

## Notes for library consumers

A few things that are easy to assume wrongly, confirmed by reading
the actual implementation rather than guessing:

- **Autoescaping is opt-in, not inferred from context.** Set
  `Env.DefaultAutoescape := True` explicitly if you're rendering HTML;
  Ginger never guesses this from a template name's extension.
- **`TGingerEnvironment`'s template cache is not thread-safe.**
  `RenderTemplate` populates the cache (`GingerLoader.pas`) with an
  unsynchronized read-then-append on each template name's first use.
  Both framework sketches above assume one long-lived `Env` shared
  across requests — if your server is multi-threaded, guard
  concurrent `RenderTemplate` calls with your own lock (at minimum
  around each template's first render), or render every template once,
  single-threaded, at startup to warm the cache before serving traffic.
- **There is no common Ginger exception base class.** Lexing, parsing,
  and evaluation each raise their own class descended directly from
  `Exception`: `EGingerLexError`, `EGingerTagLexError`,
  `EGingerParseError`, `EGingerTemplateParseError`, `EGingerEvalError`,
  `EGingerTemplateNotFound`. Catching "any Ginger error" in one handler
  means catching `Exception` itself (or all six explicitly), not a
  single `EGinger`-rooted type.
- **`GingerRegisterFilter`/`GingerRegisterTest` are process-wide**, not
  scoped to one `Environment` — see "Per-Environment filters and
  tests" above if you need two `Environment`s with different filter
  sets in the same process.
- **`GingerRtti.GingerFromObject` takes a snapshot**, not a live view
  — mutating the source object afterward doesn't change an
  already-converted value; call it again to pick up new state.
- **No bundled web-framework adapter ships today.** Ginger only
  renders a `string`; wiring it into mORMot2/Brook/anything else is
  the small amount of glue sketched above, not a ready-made unit.
- **A behavior gap from real Jinja2 may be deliberate, not a bug** —
  check the "Consequences" section of the relevant ADR under
  `docs/adr/` before working around something that might already be
  an intentional, documented divergence.

## Authorship / provenance

Most of this codebase — lexer, parser, AST, evaluator, renderer,
filters, the test suite, and every ADR under `docs/adr/` — was written
by Claude (Anthropic) as my coding agent. I set scope, made the design
decisions it surfaced, reviewed and ground-truthed behavior against
real Jinja2, and decided what shipped. Not hand-written with AI
polish; substantially AI-generated under continuous human direction
and review. `docs/adr/` is the dated record of that process.

## Project layout

- `src/` — the engine itself, one Pascal unit per pipeline stage
  (lexer → parser → AST → evaluator → renderer), plus `GingerLoader`
  (template sources) and `GingerLib.lpk` (the installable package).
- `tests/` — the full automated test suite.
- `examples/` — runnable usage examples, e.g. `examples/flask-style/`.
- `fpmake.pp` — installs Ginger via `fppkg` (FPC's own package
  manager), as an alternative to the Lazarus OPM/`.lpk` route above.
  See "Building via fppkg" below for a gotcha on Windows.
- `docs/adr/` — Architecture Decision Records: every non-trivial
  design choice, ground-truthed against real Jinja2 where applicable,
  numbered and dated.

## Building via fppkg

`fpmake.pp` mirrors `GingerLib.lpk`'s unit list, for installing via
`fppkg` instead of (or alongside) the Lazarus OPM:

```
fpc fpmake.pp
./fpmake build --searchpath="<fpc install root>"
./fpmake install --searchpath="<fpc install root>"
```

The `--searchpath` is needed because `fpmkunit` resolves the `rtl`
dependency by looking for a legacy `Package.fpc` marker file at
`<searchpath>/units/<target>/rtl/` — not every FPC install has one.
Point it at an install whose RTL was registered the old
(Makefile-based) way; the common `--globalunitdir` flag you'll see
suggested online does not fix this, since `fpmkunit` never consults it
for dependency resolution. A full Lazarus-bundled FPC (e.g.
`<lazarus>/fpc/<version>`) has the marker; a bare fpcupdeluxe-built
compiler may not.
