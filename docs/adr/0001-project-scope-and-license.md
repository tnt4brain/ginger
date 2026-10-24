# ADR-0001: Project scope, license, and test-parity strategy

## Status
Accepted (2026-10-24)

## Context
Ginger is a template engine for FPC/Lazarus aiming to be syntax-compatible
with Jinja2 (`{{ }}`, `{% %}`, `{# #}`, filters, control structures,
template inheritance), the way Twig (PHP) and Nunjucks (JS) already are.
No such library exists for FPC today (see sibling survey work on the
Flask/Jinja ecosystem gap).

## Decisions

1. **License: BSD 3-Clause (classic).** Matches the license used on the
   author's other published FPC libraries (lazarus-mcp-assistant,
   prometheus_fpc), keeping redistribution terms consistent across the
   author's ecosystem.

2. **Syntax vs. semantics split.** Jinja's grammar (delimiters, filter
   pipe syntax, control blocks, inheritance) is a portable, language-neutral
   format and is the compatibility target. Jinja's *semantics* lean on
   Python's dynamic typing and duck-typing (attribute/key fallback,
   truthiness, implicit string conversion) and will need an explicit
   variant/RTTI-based data model in Pascal rather than a literal port.

3. **Test-parity strategy.** Where practical, port Jinja's own test cases
   (from its `tests/` suite) into FPCUnit tests, rather than inventing our
   own fixtures from scratch, so behavior can be checked against upstream
   Jinja's documented and tested behavior case by case. Hand-written tests
   fill gaps where Python-specific semantics don't have a direct port.

4. **Architecture (initial increment).** Build bottom-up: a flat lexer
   first (`GingerLexer`, raw `tkText` / `tkOutput` / `tkStatement` /
   `tkEOF` tokens, comments consumed silently), then an expression/statement
   parser and AST, then a renderer. Each stage gets its own unit and test
   project rather than one monolithic engine unit.

5. **Repository layout.** `src/` holds the `GingerLib` runtime package;
   `tests/` holds an `FPCUnit Application` test project (`GingerTests`);
   `docs/adr/` holds architecture decision records like this one.

## Consequences
- Full Jinja feature parity (macros, template inheritance, the complete
  filter/test library) is a long-tail goal, not a v0.1 deliverable.
- Because Jinja's tests assume Python semantics, some upstream test cases
  will need adaptation or will be marked as intentionally unsupported;
  such decisions should get their own ADR entries as they come up.
