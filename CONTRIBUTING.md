# Contributing to Ginger

Pre-1.0, no external contributors yet, but set up to take them.

## Before you start

Open an issue first, except for small obvious fixes (typo, off-by-one,
a wrong error message). For a feature, parity fix, or behavior change,
describe what you found and how you confirmed it — this becomes the
seed of the ADR. Check `docs/adr/` first: an apparent gap or wrong
behavior may already be documented as deliberate, with why.

## Ground-truth against real Jinja2

Target is **Jinja2 3.1.6 specifically** — not "whatever Jinja2 does"
in the abstract, and not the docs alone (they lag and sometimes
disagree with the installed package). Before claiming a match or
divergence:

```
pip install jinja2==3.1.6
python3 -c "from jinja2 import Environment; print(Environment().from_string('...').render(...))"
```

Quote the actual output in your issue/PR. "I believe Jinja does X"
without having run it isn't enough — several ADRs document a first
instinct that turned out wrong on inspection.

## Design records

Any non-trivial change (feature, parity fix, deliberate divergence, a
bugfix with real design behind it) needs an ADR under `docs/adr/`
(`NNNN-short-title.md`: `Status`/`Context`/`Decision`/`Verification`/
`Consequences`), shaped like an existing one. A typo or comment fix
doesn't need one.

## Build & test

```
lazbuild src/GingerLib.lpk
lazbuild tests/GingerTests.lpi
tests/GingerTests.exe --all --format=plain
```

Requires Lazarus. A PR must pass the full suite with **0 unfreed
memory blocks** (check the heap-trace tail, not just the pass count),
add tests for new or fixed behavior, and leave `src/backup/`,
`tests/backup/`, and gitignored build output untouched.

## Code comments

`//` comments citing an ADR number stay terse: the number plus one
sentence of WHY. The reasoning, evidence, and discovery story belong
in the ADR — the durable record — not duplicated in the comment.

## Commits

Small and scoped: `feat(area): ...`, `fix(area): ...`,
`docs(area): ...`. One logical change per commit where reasonable.

## License

Contributions are licensed under this project's BSD-3-Clause license
(`LICENSE`).
