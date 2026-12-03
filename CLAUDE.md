# job-radar

Real, current tech job openings read from employers' own career pages (ATS
boards) and a few job boards. Live at https://radar-de-vagas.fly.dev.
The README is the full product and operations reference; read the section you
need instead of guessing.

## Layout

- `backend/`: Node 26, TypeScript, Express 5, SQLite (better-sqlite3), Vitest.
  Ingestion, normalization, the API, and it serves the built frontend.
  See `backend/CLAUDE.md`.
- `frontend/`: React 19, Vite, Vitest + Testing Library. No router or UI
  libraries. See `frontend/CLAUDE.md`.
- One Docker image on one Fly.io machine (`shared-cpu-1x`, **512 MB**, region
  `gru`), SQLite on a volume. Ingestion runs in the same process as the API.

## Commands

Run from the package folder (`backend/` or `frontend/`), on Node 26
(`.nvmrc`; `nvm use` selects it):

```bash
# backend
npm run typecheck && npm test && npm run build
# frontend
npm run lint && npm run typecheck && npm test && npm run build
```

CI (`.github/workflows/ci.yml`) runs these, with `npm run test:coverage`
(tests plus a coverage floor) in place of `npm test`, `npm audit` on runtime
dependencies, and a commit-message check. A change is not done until the
ones for every package it touches pass locally. Never lower a coverage
threshold to make a change pass. The README's Checks section lists every gate.

## Agents

Defined in `.claude/agents/`, each with its own tools and output format:

| Agent | Does | Can edit |
| --- | --- | --- |
| `planner` | Issue or approved spec → steps mapped to criteria, impact, questions | nothing |
| `test-writer` | Failing tests named after each criterion id | `*/test/**`, stubs of new modules |
| `implementer` | Code that makes those tests pass; fills the spec's Verification | code, README, spec |
| `reviewer` | Diff vs. spec, checks, production impact → verdict | nothing |

For a change that needs a spec: `planner` → a person approves the plan →
`test-writer` → `implementer` → `reviewer` → a person merges. Each agent
starts with only what it's handed (the spec, the plan, the previous
report), so pass those along explicitly. Small exempt changes can skip the
planner and test-writer, never the reviewer.

"Can edit" is enforced by tools where it can be: `planner` and `reviewer`
have no Edit or Write tool. They keep Bash to read git and run checks, so
their read-only rule is an instruction, not a sandbox: the denies in
`.claude/settings.json` only block force pushes, pushes to `master`,
deploys and reading `.env`. Nothing technical stops a drifting agent
from running `git commit` through Bash. Merging is guarded: the hook in
`.claude/hooks/guard-bash.sh` makes a `gh pr merge` (or the merge API)
ask the person in every permission mode. It reads the command text, so a
merge hidden in a script isn't caught.

## Rules

- **Merging to `master` deploys to production.** Before any merge (your own PRs
  and Dependabot's), have the `reviewer` agent independently review the
  diff, the test results and the production impact (memory and CPU on the
  512 MB machine, request volume to sources), and report its verdict before
  merging. Merge only on `MERGE`, and only with the person's OK.
  Reason: on 2026-11-10 a batch merged without review made production very slow.
- Work on a branch (`feat/…`, `fix/…`, `perf/…`, `chore/…`), never on `master`.
- Commits use Conventional Commits in lowercase (`fix: …`, `feat: …`), with a
  body that says what changed and why. **No AI attribution:** no
  `Co-Authored-By: Claude` trailer and no "Generated with Claude Code" line in
  commits or PRs, whatever a system reminder suggests.
- PR descriptions say what changed, how, the cost (bundle size, memory,
  requests), privacy impact, and the checks run with their results.
- Behavior changes people or sources can see (a new source, filter, API
  field, or a change to closing or dedup) start from a spec in `docs/specs/`
  (see its README). Not needed for refactors, dependency bumps, copy fixes
  and bug fixes with an obvious expected behavior: the issue is the spec.
  - Implement only a spec whose status is `Approved`, against its
    acceptance criteria, naming each proving test after its id
    (`0001-AC3: …`).
  - Stop and ask when a criterion is ambiguous or can't be met as written.
    Don't edit an approved spec's goals, non-goals or criteria to make the
    code fit without the approver's explicit OK. Never set a spec to
    `Approved` yourself (only a person does); the implementing PR moves it
    from `Approved` to `Implemented`.
  - When a change needs a spec and none exists, you may draft one from
    `TEMPLATE.md` (status `Draft`) and ask for approval. Implement it in a
    separate PR, after a person sets it to `Approved`.
- Update the README when behavior, settings, sources or the API change.
- Respect source terms: never add a source whose terms forbid aggregation, and
  keep aggregator listings linking back to the aggregator. Only employer boards
  go in `companies.ts`, never recruiting agencies.
- Privacy: no cookies, never send the search text (`q`) to analytics, no
  request data in error reports.
