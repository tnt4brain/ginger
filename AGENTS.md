# AGENTS.md

(Claude Code reads `CLAUDE.md`, same content.)

## Project

FPC/Lazarus implementation of Jinja2's template *syntax*, no Python
runtime. Pre-1.0, BSD-3-Clause, no external users yet. See
`README.md` for usage.

## Setup / build

Requires Lazarus (`lazbuild` on `PATH`), no other dependency.

```
lazbuild src/GingerLib.lpk
lazbuild tests/GingerTests.lpi
```

## Test

```
tests/GingerTests.exe --all --format=plain
```

Done means 0 unfreed memory blocks in the console's heap-trace tail —
not just the pass count.

## Ground-truth discipline

Any Jinja2-equivalent behavior is verified against a real, installed
`jinja2==3.1.6`, not memory or the docs alone. Say what you checked
and against what version.

## Design records

Non-trivial decisions (features, parity fixes, deliberate
divergences, bugfixes with real design behind them) get a numbered
ADR under `docs/adr/` (`NNNN-short-title.md`), shaped like an existing
one. Fold two ADRs only when one is a same-day thin split of the
other's already-scoped gap with no decision of its own — most
"closes a gap" ADRs still earn their own number.

## Code comments

`//` comments citing an ADR number stay terse: the number plus one
sentence of WHY; ground-truthing narrative and source citations
belong in the ADR, not the comment. Non-ADR comments and genuinely
non-obvious algorithmic detail are unaffected.

## Out of scope

`src/backup/`, `tests/backup/`, and gitignored build output (`lib/`,
`*.exe`, `*.o`, `*.ppu`, …). Don't restore or edit them.

## Commits

Small and scoped: `feat(area): ...`, `fix(area): ...`,
`docs(area): ...`. Build and run the full suite first; note the test
count and memory-leak result for anything touching `src/` or
`tests/`.
