---
description: Block PR submit until pre-pr-checks pass (shellcheck, tests, clean main wt)
alwaysApply: true
---

# Pre-PR checks (required)

Before **`scripts/dev/submit-stack`** or opening a PR in this repository:

1. Run **`scripts/dev/pre-pr-checks`** from the feature worktree (must exit 0).
   - Prefer **`scripts/dev/submit-stack`** (marker-aware submit via `.github/stacking-tool`) instead of a bare submit command alone.

2. Do **not** submit if pre-pr-checks failed or was skipped (including missing `shellcheck`, `rg`, failing `tests/*.test`, or a failing **secret-scan** when that job is planned). Escape hatch only: `PRE_PR_CHECKS_SKIP=job1,job2` (e.g. `secret-scan`).

3. In the PR **Test plan**, note that `scripts/dev/pre-pr-checks` passed (or paste the final `==> pre-pr-checks passed` line).

4. Scripts must not leave changes on the **primary (main) worktree**; pre-pr-checks verifies that automatically.

Bare submit without a successful pre-pr-checks run is not acceptable unless the user explicitly overrides.

## End-to-end smoke test (when the repo ships it)

When the repo has `.github/ci/e2e-smoke`, `pre-pr-checks` plans an `e2e-smoke` job that runs it on the branch's own code. Do not open the PR while it fails. A missing prerequisite (such as a container runtime) is a failure with a message, not a skip. When the wrapper wrote screenshots, traces or logs, a failing run prints the `e2e-smoke artifacts:` path: read them there. A wrapper that wrote nothing prints no path. The gate skips the job, and logs why, for a docs-only diff. Use `PRE_PR_CHECKS_SKIP=e2e-smoke` only when the change cannot affect the product, and say so in the PR.

## Desloppify (required in every repo)

Desloppify is required in every repository (repository-helpers#1037): `pre-pr-checks` always plans a `desloppify` job that runs the canonical quality gate (`scripts/lib/ci-desloppify`). In the default `ratchet` mode it checks only the files you changed against the merge-base with `main`. In `full` mode (set by `mode` in `.github/ci/desloppify.json` or by `DESLOPPIFY_MODE`) it scans the whole repository. Do not open the PR while it fails: fix the findings it prints (in the changed files for `ratchet`, anywhere for `full`), commit, and re-run. Do not raise the repo's `.github/ci/desloppify.json` `allowlist` or `excludes`, or delete the wrapper, to make a finding go away, and use `PRE_PR_CHECKS_SKIP=desloppify` only with the user's approval, recorded in the PR **Test plan**. Scripts here have no extension by rule, so the language of a file is read from its first line (the `#!` pragma, including `env -S` and versioned interpreters such as `python3.12`) whenever its name gives no language: a shell script with no `.sh` is bash, one with an unknown suffix such as a `tests/*.test` harness is judged the same way, and the result does not depend on the file size (only the first line is read). A file that cannot be read fails the run with `ERROR: DESLOPPIFY_CLASSIFY_FAILED <path>` instead of dropping out of the scan. A repo with no code in any language desloppify supports, or a diff with no such files, passes with a `SKIPPED:` notice, which is not a clean pass: nothing was checked. A repo that holds source files of a supported language (an extensionless shell script counts, by its shebang) but whose scan read none of them fails with `DESLOPPIFY_NO_FILES_SCANNED`, and a repo with bash scripts needs `shellcheck` installed (`DESLOPPIFY_TOOL_MISSING`). A repo that has not added `.github/ci/desloppify` yet is gated by the canonical wrapper of the helpers clone (`NOTE: DESLOPPIFY_NOT_ADOPTED`) and `github-repo-lint` reports the missing copy: add it with `scripts/github-repo-lint --repo OWNER/NAME --apply-fix`. The version is pinned in `scripts/lib/ci-desloppify`, and `scripts/github-repo-lint` warns when the pin falls behind the newest release-age-eligible desloppify: bump it there, then re-sync any consumer `.github/ci/desloppify`.

## Apply formatters before check (required)

`pre-pr-checks` is **check-only** by default (e.g. `ruff format --check`, `cargo fmt -- --check`). After review-fix edits — especially string literals — **apply** formatters first, then run the gate:

```bash
# Python (match CI paths; adjust for the repo)
uv run ruff format .
# Rust
cargo fmt --all
# Then the gate
scripts/dev/pre-pr-checks
# Or apply + check in one shot (mutates the worktree):
scripts/dev/pre-pr-checks --fix
```

Commit any format-only diff before `submit-stack`. Do **not** treat a green `pytest` / `ruff check` / partial job as a pre-PR pass.

## No truncated pre-PR output

Do **not** pipe `pre-pr-checks` to `tail` / `head`. Require exit **0** and the final `==> pre-pr-checks passed` line from the full run.

```bash
# ❌ Truncated — hides failures above the last few lines
scripts/dev/pre-pr-checks 2>&1 | tail -8

# ✅ Full output + exit status
scripts/dev/pre-pr-checks
```

## No partial shellcheck (CI scope)

CI runs **`shellcheck -S info`** on **all** of:

- `scripts/*`, `scripts/dev/*`, `scripts/lib/*`, `scripts/lib/*/*` (nested libs like `agent-review-profiles/`; non-script suffixes such as `.snippet` / `.yml` filtered out)
- `tests/*`, `tests/lib/*` — including `tests/*.test` harness files

Do **not** treat “I shellchecked the script I edited” as a substitute for `pre-pr-checks`. A green `shellcheck scripts/dep-updater` does **not** cover test-file findings (e.g. SC2016 in `tests/dep-updater.test`).

The version is **pinned** via `scripts/lib/ci-shellcheck` (CI and `pre-pr-checks` install the same SHA-256-verified release binary), so local and CI findings agree. Do not lint with an ad-hoc `shellcheck` off `PATH` — run `pre-pr-checks`. `scripts/github-repo-lint` warns when the pin (`ci_shellcheck_version` / `ci_shellcheck_sha256`) falls behind the newest release-age-eligible shellcheck — bump both, then re-sync any consumer `.github/ci/shellcheck`.

```bash
# ❌ Incomplete — misses tests/*.test
shellcheck scripts/dep-updater

# ✅ Matches CI
scripts/dev/pre-pr-checks
```

When adding static assertions in `tests/*.test` that grep for literal `$var` strings in source under test, add `# shellcheck disable=SC2016` with a one-line reason (see existing patterns in `tests/dep-updater.test`).
