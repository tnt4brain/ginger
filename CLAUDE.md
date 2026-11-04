# Ginger — notes for Claude

FPC/Lazarus implementation of Jinja2's template *syntax*, no Python
runtime. Pre-1.0, BSD-3-Clause. `README.md` covers usage; this file
covers working on it.

## Ground-truth discipline

Verify any Jinja2-equivalent behavior against a real, installed
`jinja2==3.1.6` — not memory, not the docs alone (they lag and
sometimes disagree with the package). A later Jinja2 release changing
some edge case doesn't retroactively invalidate 3.1.6-ground-truthed
behavior here.

## ADRs (`docs/adr/`)

Any non-trivial decision (feature, parity fix, deliberate divergence,
a bugfix with real design behind it) gets a numbered ADR —
`NNNN-short-title.md`, sections `Status`/`Context`/`Decision`/
`Verification`/`Consequences`, status includes the acceptance date.
Match an existing recent ADR's shape rather than inventing one.

Fold two ADRs together only when one is a same-day, thin split of the
exact gap the other already scoped, with no decision of its own
(`0050`, `0053` are the two precedents). A "closes ADR-00xx's gap" ADR
with its own real call to make — an algorithm, a signature change, a
corrected first instinct — stays separate. Most do; don't fold on
title-pattern alone.

## Build & test

```
lazbuild src/GingerLib.lpk
lazbuild tests/GingerTests.lpi
tests/GingerTests.exe --all --format=plain
```

Done means the full suite passes with **0 unfreed memory blocks** —
check the heap-trace tail, not just the pass count. Via `lazarus-ide`
MCP tools: `project_build`, then `ide_run_tests` with explicit
`test_project: "<repo>/tests/GingerTests.lpi"` (omit it and it runs
the wrong suite).

## Editing (via `lazarus-ide` MCP tools)

`.pas` edits go through `editor_edit_text` with `auto_save: true`,
never a generic text tool — otherwise disk and the open buffer
desync. `.md`/docs: ordinary edits are fine. Always pass the full
absolute path.

## Comments

`//` comments citing an ADR stay terse: the number plus one sentence
of WHY — not the ADR's ground-truthing narrative or source citations;
that lives in the ADR. Non-ADR comments, and genuinely non-obvious
algorithmic detail (e.g. `GingerUtf8.pas`'s Unicode `SpecialCasing`
rules), aren't subject to this — leave them as detailed as needed.

## Out of bounds

`src/backup/`, `tests/backup/`, and gitignored build output (`lib/`,
`*.exe`, `*.o`, `*.ppu`, …) aren't part of the project. Pascal only —
the `jinja2` install is an external reference, not repo content.
