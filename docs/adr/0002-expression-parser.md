# ADR-0002: Expression lexer, AST, and parser

## Status
Accepted (2026-10-24)

## Context
With the tag-level lexer in place (ADR-0001), the next increment is parsing
the contents of `{{ ... }}` into an expression AST, matching Jinja2's own
grammar and precedence as closely as practical in FPC. Jinja's real
`src/jinja2/parser.py` and `tests/test_lexnparse.py` were pulled down and
read directly (not reproduced from memory) to get the precedence chain and
test cases right.

## Decisions

1. **Three new units**, one per concern, matching the existing lexer/AST
   split: `GingerExprLexer` (tokenizer for the raw text inside a tag),
   `GingerAst` (node class hierarchy plus a `ToSExpr` dump used for
   testing), `GingerParser` (recursive-descent parser).

2. **Precedence chain mirrors Jinja's `parser.py` 1:1**: condexpr → or →
   and → not → compare → math1 (`+ -`) → concat (`~`) → math2
   (`* / // %`) → pow (`**`) → unary (`+ - not`, filters/tests bind here)
   → primary → postfix (`. [] ()`). Filters and tests bind to the single
   unary operand, not the whole binary expression either side of them -
   confirmed against Jinja's own `test_neg_filter_priority`
   (`-1|foo` → `Filter(Neg(1))`, not `Neg(Filter(1))`) and
   `test_filter_priority` (`"foo"|upper + "bar"|upper` filters each side
   before the `+`).

3. **AST nodes carry no evaluation logic** - `ToSExpr` is a debug/test dump
   only (e.g. `(add (int 1) (int 2))`), not a code generator. Each
   composite node's destructor frees its children; there is no reference
   counting, so a node must have exactly one owner in the tree.

4. **Test strategy applied**: `tests/TestGingerExprLexer.pas` and
   `tests/TestGingerParser.pas` port Jinja's `test_lexnparse.py` cases
   (numeric literal spellings with `_`/hex/octal/binary, string escapes,
   `test_math`, `test_compare_compound`, `test_bool`/`test_grouping`,
   `test_tuple_expr`, `test_conditional_expression`, `test_filter_priority`,
   `test_test_chaining`, `test_slicing`, `test_implicit_subscribed_tuple`,
   etc.). Since Ginger has no evaluator yet, each case asserts the parsed
   `ToSExpr` shape instead of rendered output; the upstream test name is
   noted above each Ginger test for traceability.

5. **Known, deliberate gaps** (not yet implemented; each is a candidate for
   its own future ADR when tackled):
   - `*args` / `**kwargs` unpacking in a call's argument list
     (`foo(*a, **b)`) - rejected with a clear parse error for now.
   - String literal escapes beyond `\n \t \r \0 \\ \' \"` (no `\xHH`,
     `\uXXXX`, octal escapes).
   - Namespace attribute refs (`ns.attr` in assignment targets) - not
     relevant yet since there is no statement-level parser or assignment.
   - No source position (line/column) tracking on AST nodes yet - fine
     while there's no error reporting UI, but should be added before one
     exists.

6. **Pascal-specific pitfall worth keeping in mind for future units**: a
   parameterless function calling itself *by bare name, with no `()`*
   inside its own body is read as a reference to that function's own
   `Result` variable, not a recursive call - this silently broke `ParseNot`
   and the conditional-expression `else` branch in `ParseExpression`
   during development (both parse correctly now; recursive self-calls use
   explicit empty parens, e.g. `ParseNot()`). A call with arguments, like
   `ParseUnary(False)`, is unambiguous and was never affected.

## Consequences
- The parser only handles expressions; there is no statement-level parser
  yet (`{% if %}`, `{% for %}`, `{% block %}`, `{% extends %}`). That is
  the next planned increment toward the stated goal of a classic 3-stage
  (Django/Flask-equivalent) web app story on FPC, alongside mORMot/Brook
  for the HTTP layer.
- No evaluator/renderer exists yet, so none of this is runnable against
  real data; `ToSExpr`-based tests are a stand-in until one exists.
