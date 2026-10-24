# ADR-0003: Template-structure parser (if/for)

## Status
Accepted (2026-10-24)

## Context
With expressions parsing (ADR-0002), the next layer toward the project's
goal - feature parity with a classic 3-stage web app story on FPC
(mORMot/Brook standing in for Flask/Django, Ginger for Jinja) - is
control-flow statements: `{% if %}`/`{% for %}` and eventually
`{% block %}`/`{% extends %}`/`{% macro %}`. This increment covers `if`
(with `elif`/`else`) and `for` (with `else`), grounded against Jinja's
real `tests/test_core_tags.py`.

## Decisions

1. **New units**: `GingerTemplateAst` (node types: `TGingerTplText`,
   `TGingerTplOutput`, `TGingerTplIf`, `TGingerTplFor`, each with a
   `ToSExpr` dump like the expression AST) and `GingerTemplateParser`
   (consumes `GingerLexer`'s flat tag token stream and dispatches on the
   first word of each `{% ... %}` statement).

2. **`GingerParser` gained `GingerParseExprTokens`**, parsing from an
   already-tokenized slice instead of raw source. `GingerParseExpr` is now
   a thin wrapper over it. This lets the `for` header be tokenized once
   and split around its own `in` keyword without re-rendering a
   reconstructed substring.

3. **`for` header parsing**: tokenize the full header text, require the
   first token to be the loop variable name, then scan for an `in` Name
   token at bracket depth 0 (`FindTopLevelIn`) to avoid confusing an `in`
   that might appear nested in the iterable expression. Only a single loop
   variable is supported for now (`for a, b in pairs` is rejected with a
   clear error) - matching Jinja's tuple-unpacking loop vars is deferred.

4. **`for`/`else` and `if`/`elif`/`else` both supported**, matching Jinja's
   own semantics (a for-loop's `else` body runs when the iterable was
   empty - no evaluator yet, so this is purely a parse-time structural
   decision for now).

5. **Test strategy**: `tests/TestGingerTemplateParser.pas` ports Jinja's
   `TestIfCondition.test_simple/test_else/test_elif` and
   `TestForLoop.test_simple/test_else` from `test_core_tags.py`, again
   checking `ToSExpr` AST shape since there is still no evaluator.

6. **Known, deliberate gaps** (candidates for future ADRs):
   - No `{% block %}`/`{% extends %}`/`{% include %}` (template
     inheritance) yet - the next big structural piece.
   - No `{% set %}`, `{% macro %}`, `{% with %}`, `{% raw %}`.
   - No whitespace control (`{%-`/`-%}` trim markers).
   - `for` loop variable is a single name only (no tuple unpacking, no
     `loop.index`/`loop.first` etc. - those need an evaluator to mean
     anything anyway).
   - Still no evaluator/renderer - everything is parse-time structure only.

## Consequences
- The parser can now describe the shape of simple conditional/loop
  templates, but nothing can be *rendered* yet. The next substantial
  milestone is a data model (variant-based context, per ADR-0001) plus an
  evaluator that walks `GingerTemplateAst`/`GingerAst` and produces output
  text, after which the filter/test registry becomes meaningful.
