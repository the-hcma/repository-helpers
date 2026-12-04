---
description: dep-updater nested npm (a package.json at any depth) detection invariants
globs: scripts/dep-updater,tests/dep-updater.test,tests/dep-updater-npm-manifest-discovery.test
alwaysApply: false
---

# dep-updater nested npm detection (required)

Python-first consumer repos may ship a single frontend under one child directory (`web/package.json`, `frontend/package.json`, …) with **no** root `package.json`. `detect_ecosystem` enables npm when exactly one `package.json` exists below the root, **at any depth** (`scripts/diagrams/package.json` counts, #910), found by `npm_nested_manifest_dirs`. Dependency, build and fixture directories (`node_modules`, `vendor`, `dist`, `build`, `coverage`, `tmp`, `out`, `fixtures`, `__fixtures__`, `testdata`, `.git`, `.worktrees`) are not projects. Nesting does not establish workspace membership, so a manifest under another candidate is still listed and reported. Only the **shallowest** candidates compete: a lone `web/package.json` still wins over deeper unrelated manifests (`docs/site/package.json`), and a lone deep one is found when nothing is shallower. More than one candidate at the shallowest depth is ambiguous and skipped, **never silently**: one `NOTE: NPM_MANIFESTS_SKIPPED reason=multiple_projects count=N paths=…` line on stderr (it survives `--report-json`, which turns `log` off) names every candidate, deeper ones included. When one shallow project is selected, the manifests that are not scanned are named too, with `NOTE: NPM_MANIFESTS_SKIPPED reason=deeper_than_selected selected=<dir>/package.json count=N paths=…`.

## Must support

- **Single nested npm project** at `**/package.json` (any depth) when it is the only candidate under the repo root.
- **Never skip silently**: every manifest that is not scanned is named in a `NOTE: NPM_MANIFESTS_SKIPPED` line (`multiple_projects` or `deeper_than_selected`), so a missed scan is visible in the batch log.
- **Last `git ls-tree` line**: the nested directory often sorts last (e.g. after `uv.lock`). `git ls-tree --name-only` frequently omits a trailing newline on the final entry; feeding that into `while read` without a terminating `\n` **drops the last line** and silently disables npm for the whole repo.
- **Runner-captured git stdout**: nested discovery uses `dep_runner_git_c_stdout` (not bare `git`). Any fix must preserve runner adoption — do not reintroduce bare `git` for line-oriented probes.

## Known failure mode

- Symptom: batch log shows `Detected: python/uv, github-actions` only — no `npm (pnpm)` — while Dependabot still opens bumps under the nested directory.
- Tracking: [issue #330](https://github.com/the-hcma/repository-helpers/issues/330).

## Fix / test checklist

1. Ensure line-oriented git stdout helpers terminate with `\n` before `while read`, or use `read -r line || [[ -n "$line" ]]` at call sites.
2. Keep the regression test in `tests/dep-updater.test` where the sole nested `*/package.json` path is the **last** line of synthetic `ls-tree` output without a trailing newline (#330); discovery depth, workspace members and the skip note are covered by `tests/dep-updater-npm-manifest-discovery.test`.
3. Verify with `scripts/dep-updater --dir <python-first-clone-with-web/> --dry-run --batch` — expect `Using nested package.json at: …` and npm in `Detected:`.

## Do not

- Remove nested npm support in favour of requiring root `package.json`.
- Hardcode consumer repo names in shared libs or rules (discover at runtime; see `no-hardcoded-org-repos.mdc`).
