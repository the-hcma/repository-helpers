# AGENTS.md — Ground Rules for repository-helpers

This file defines the non-negotiable standards for all contributors (human or AI) working on this codebase. Every change must comply with these rules before it is considered complete.

---

## Session startup

At the **start of every agent session**, before acting from assumed conventions:

1. Read this `AGENTS.md` in full.
2. Read every rule under `.agents/rules/*.md` with `alwaysApply: true` in its front matter, plus any rule whose `globs` match files you will touch. `AGENTS.md` and `.agents/rules/` together are the contract — neither alone is complete. `.cursor/rules/*.mdc` files are Cursor injection shims only (frontmatter
   + pointer to the matching `.agents/rules/` file); do not treat the shim body as the rule.

`CLAUDE.md` (a `@AGENTS.md` import), `.github/copilot-instructions.md` and `.github/instructions/agents-rules.instructions.md` are thin shims so Claude Code and Copilot reach this same guidance — do not put rules in them.

Markdown files you commit, this one included, use one physical line per paragraph, list item and blockquote, with no hard line breaks (see `.agents/rules/github-content-formatting.md`; check with `scripts/lint-github-markdown --repo-files`).

Skills live under `.agents/skills/<name>/SKILL.md` (Cursor and other harnesses that follow [agentskills.io](https://agentskills.io) discover that path).

---

## Signed commits and clean attribution (check this first, on every PR)

**Every commit on every PR in this repository must be signed (GitHub shows it as Verified) and must carry no agent attribution.** This holds for your own commits and for a contributor's, fork PRs included. It is enforced in several places, so a violation is never something to leave for later:

- **Server side:** the `protect-main` ruleset has `required_signatures`, so GitHub rejects an unverified commit at merge.
- **CI:** `scripts/dev/check-signed-commits` runs on every PR (forks included) and every merge-queue group, and is part of the required `shellcheck + tests` rollup. A first-time contributor's CI waits for a maintainer's approval (`action_required`), so a PR can sit with no CI result at all: do not read a missing result as a clean one.
- **At landing:** `scripts/dev/merge-stack` re-checks every commit that would land and refuses an unverified or unreadable one.
- **Locally:** the `verified-commits` job of `scripts/dev/pre-pr-checks` runs `git verify-commit` and compares GitHub's `verified` flag, and also rejects the attribution below.

Attribution that is never allowed in a commit message or author identity: a `Co-authored-by:` trailer (a coding agent such as Copilot included), `Made-with:`, a `Signed-off-by:` from anyone but the committer, a `Generated with [...](...)` footer, and an agent author address. Only `scripts/dev/pre-pr-checks` checks this today, not CI, so it is on you to catch it.

**Agents must flag it, not wait for CI.** When you open, review, triage or resume a PR (your own or someone else's), look at its commits before anything else:

```bash
scripts/dev/check-signed-commits --repo OWNER/NAME --pr <n> --head <head-sha>
scripts/gh-api api --paginate "repos/OWNER/NAME/pulls/<n>/commits" --jq '.[] | "\(.sha[0:7]) \(.commit.author.email)\n\(.commit.message)"' | rg --ignore-case '^(co-authored-by|made-with|signed-off-by):|generated with|noreply'
```

These read the PR's own commits from GitHub, so they work for a fork PR and do not depend on what is checked out locally. A match on `noreply` is only a lead: a contributor's own private noreply address is fine, an agent's is not.

If any commit is unsigned or carries attribution, say so to the user in the first message you write about that PR, name the commits, and (for a contributor's PR) post one comment asking for them to be re-signed or reworded and force-pushed. Do not describe a PR as clean, ready or addressed while this is open, and do not push to a contributor's branch to fix it without the user's explicit go-ahead, because rewriting their commits replaces their signatures.

---

## Utilities overview

Top-level scripts (see [README.md](./README.md) for operator-oriented summaries):

| Area | Script | Role |
| --- | --- | --- |
| Dependencies | `scripts/dep-updater` | Open one combined dependency-update PR (npm, Python, Rust, Actions); `--per-package` stacks one PR per package (#908). It also lists every dependency-bearing file in the tracked files (the `origin/main` tree when it exists; `scripts/lib/dep-discovery`) with a scanned, skipped, excluded or unsupported status (`NOTE: DEP_PLACE_<STATUS>`, `discovery.places` in `--report-json`) and cross-checks it against `.github/dependabot.yml` (`NOTE: DEPENDABOT_GAP`, `DEPENDABOT_ORPHAN`, `DEPENDABOT_CONFIG_MISSING` / `UNREADABLE`), so a Dockerfile or a second project is never skipped silently (#918). |
| Batch automation | `scripts/dep-updater-batch-run` | Daily `--batch --all` across a scan root; email report. |
| Dep-updater CI | `scripts/dep-updater-ci-org-dry-run` | Clone org repos and `--batch --all --dry-run` for PR validation. |
| Repo practices | `scripts/github-repo-lint` | Audit/onboard org repos (merge queue, `protect-main`, workflows). |
| Secret audit | `scripts/secret-audit` | TruffleHog deep scan (full git history); intake marker (see [docs/secret-audit-trufflehog.md](./docs/secret-audit-trufflehog.md)). |
| Secret audit batch | `scripts/secret-audit-batch-run` | Daily org TruffleHog sweep; email report (systemd timer). |
| Merge settings | `scripts/check-merge-settings` | Thin wrapper (merge + GitHub MQ only). |
| Lockfile drift | `scripts/check-lockfile-drift` | Compare lockfiles to registry constraints. |
| Credentials | `scripts/check-token-expiry` | Preflight a CI environment PAT's expiry; warn before it dies. |
| Credentials | `scripts/lib/github-app-auth` | Run the timer jobs under an org GitHub App installation token (`GITHUB_APP_SECRET_SOURCE=local\|azure-keyvault`, fail closed, no PAT fallback); see [docs/github-app-auth.md](./docs/github-app-auth.md) (#958). |
| GitHub API | `scripts/gh-api` | Throttled `gh` passthrough (primary/secondary rate-limit backoff) for ad-hoc agent calls; a hand-run `gh pr merge`, `gh stack merge`, `gh pr comment` or GraphQL `resolveReviewThread` prints one `NOTE: GH_API_BYPASS_HINT` naming `merge-stack` / `reply-thread` instead (a warning, the call still runs; `GH_API_BYPASS_HINT=0` silences it; repository-helpers#936). |
| pnpm cutover | `scripts/grandfather-pnpm-release-age` | One-time `minimumReleaseAgeExclude` for existing lockfiles. |
| Systemd | `scripts/setup-service`, `scripts/setup-github-repo-lint`, `scripts/setup-secret-audit`, `scripts/show-services` | Install timers/units; status summary. |
| Deploy hook | `scripts/on-deploy` | Example hook; consumer repos implement their own. |
| Agent review | `scripts/wait-for-agent-review`, `scripts/trigger-agent-review` | PR review loop, triage, operator email (no self-approve; with no SMTP or report variable set anywhere, the default `AGENT_REVIEW_NOTIFY=auto` prints the summary to the terminal instead of emailing and records `emailed=0`, while any one such variable makes email mandatory; `AGENT_REVIEW_NOTIFY=stdout` or `--no-email` always prints, `email` always sends; repository-helpers#966); `hold` / `release` pause and resume CodeRabbit around a series of fix pushes (loop exit 14 while held). The loop prints a heartbeat line on every pass that reaches the review wait (what it waits for, until when, what comes next; the CI, hold and transient-retry waits print their own line), prints the exact `reply-thread` / `reply-comment` and `resolve-*` command for each pending item when it exits 3 (repository-helpers#936), writes its own log under `~/scratch/repository-helpers/agent-review-loop-logs` (path printed at start; `AGENT_REVIEW_LOOP_LOG=0` turns it off), and a watchdog posts the gated full-review ask once CodeRabbit's cooldown plus grace has passed with no review or ask on the head (`AGENT_REVIEW_CODERABBIT_WATCHDOG=0` turns it off; an ask that stays unposted `AGENT_REVIEW_STALL_NOTIFY_S` seconds, default 600, past due emails the operator once per head; repository-helpers#886). The "Agent review loop stopped" comment carries a hidden `<!-- wait-for-agent-review:loop-stopped head=… code=… emailed=… -->` marker (`emailed=1` once the email went out, so a failed send is retried), so the loop never reads its own comment back as operator feedback, and a stop on a head and reason already reported sends no second email, and posts no second comment unless the email was retried after a failed send (then one comment records `emailed=1`), on the loop's own stop path and on `give-up` alike; only comments by the loop's own login count as a record, so a pasted marker cannot silence a stop (repository-helpers#934). CI that stays pending is not waited on for the whole PR cap: once the loop has seen it pending `AGENT_REVIEW_CI_STUCK_AFTER_S` seconds (default 1800, counted from the loop's first pending pass on the current head, so a restarted loop or a new push starts the count again) the loop looks for a check whose job is done but still shown as pending and ends with exit 15 and `ERROR: CI_STUCK ... rerun="gh run rerun <run> --job <job> --repo <repo>"` (a job is reported only when two looks, 5 minutes apart, find it stuck), and past `AGENT_REVIEW_CI_PENDING_TIMEOUT_S` (default 7200) it ends with exit 15 and `ERROR: CI_PENDING_TIMEOUT ... checks="..."`; `0` turns either off, and the job is not re-run for you (repository-helpers#934). A reviewer that reviewed the head and then stays silent is accepted as signed off after `AGENT_REVIEW_SILENT_SIGNOFF_S` seconds (default 900, `0` turns it off, counted from the loop's first pass that finds the head reviewed, CI green, nothing unanswered, the head check free of findings, no other configured reviewer outstanding and the PR merge ready, and restarted by any pass that does not find all of that, such as a push, a pending CI run or a hold): the loop prints what it waits for and how long, then ends as a success with one `NOTE: AGENT_REVIEW_SILENT_SIGNOFF pr=#N repo=... head=... waited_s=... limit_s=... reason=silent-signoff` line and an operator email, with no approve and no merge (repository-helpers#934). A Copilot `### 🔵 Needs a closer look` verdict with `No open issues` is never an approval (`complete_ready=false`, `human_review_requested=true`, `human_review_summary` quotes the reviewer) and stops `check` and `loop` cleanly with exit 16 (`HUMAN_REVIEW_REQUESTED`), printing `NOTE: AGENT_REVIEW_HUMAN_REVIEW_REQUESTED` instead of stalling; repositories where CodeRabbit is inactive log a generic sign-off wait message rather than naming the CodeRabbit workflow (repository-helpers#968). |
| Dev workflow | `scripts/dev/start-development` | Worktree + session sync entry point. `--refresh` exits 1 with one `ERROR: REFRESH_FETCH_FAILED repo=... remote=origin branch=main reason=failed\|timeout exit=N` line when the fetch of `main` fails, so a caller can rely on the exit status (a run that opens a worktree only warns and goes on with the local `main`, #947). A branch whose tip has not moved since it was created, less than `START_DEVELOPMENT_EMPTY_BRANCH_GRACE_S` seconds ago (default 86400, `0` turns it off), is not swept as merged, stale or already on `main` by the no-PR rules, with or without a worktree, because a branch cut a moment ago is an ancestor of `main` and its HEAD commit can be old (read from its reflog: the creation entry is still the tip; a branch cut from an unmerged commit is kept for the grace period too; #949). It does not outlast a PR that is MERGED or CLOSED, a `dep-updates/*` branch with no PR (always machine-generated), or a reflog that cannot be read (expired, or logging off): those are cleaned up as before. |
| Dev workflow | `scripts/dev/pre-pr-checks` | Detect-first local CI gates (bash + Python/TS/Rust when present; secret-scan and `e2e-smoke` when the repo ships the wrapper). |
| Dev workflow | `scripts/dev/desloppify` | Run the canonical desloppify quality gate (`scripts/lib/ci-desloppify`, ratchet or full mode) locally; consumers adopt it as `.github/ci/desloppify`, which plans the `desloppify` job of `pre-pr-checks`. |
| Dev workflow | `scripts/dev/run-tests` | Run `tests/*.test` by file, optionally one CI shard (`--shard I/N`) and in parallel (`--jobs`); shared by CI and `pre-pr-checks`. |
| Dev workflow | `scripts/dev/secret-scan` | Local gitleaks via canonical `ci-secret-scan` (same as CI / pre-pr secret-scan job). |
| Dev workflow | `scripts/dev/coderabbit-cli-review` | Optional pre-push review with the CodeRabbit CLI (own allowance, never `--use-credits`, each head once, at most 2 per branch; a connection error is retried once and then skipped, and findings can be answered with a logged `--decline`); runs as the `coderabbit-cli` job of `pre-pr-checks` when `cr` is installed. The CLI's agent skills are installed at user level with `coderabbit skills` under `.agents/rules/coderabbit-skills.md`; `start-development` prints one `NOTE: CODERABBIT_SKILLS_MISSING` when it opens or resumes a worktree (not with `--refresh`) and the CLI is present and no skill is (`CODERABBIT_SKILLS_NOTICE=0` silences it). |
| Dev workflow | `scripts/dev/model-review` | Pre-push review of the committed changes by a model other than the author (reviewer command on stdin, findings gate, logged `--decline`, each head once, incremental, at most 8 heads per branch); runs as the `model-review` job of `pre-pr-checks` when a reviewer command is available. |
| Dev workflow | `scripts/dev/submit-stack` | Register the branch as a gh stack (gh-stack marker), refuse a branch whose PR is already in the merge queue (`ERROR: QUEUED_BRANCH`), then `pre-pr-checks` → `gh stack submit` → `post-pr-submission-checks`; `--title` and `--body-file` (validated up front) replace the generated PR title and body right after the PR opens (`gh stack submit` has no title option, so the generated text shows for a moment), and a title that is still a branch-name placeholder such as `strict mode wt` is replaced by the commit subject or the cleaned branch name; `--no-open` drops `--open` so a repair push leaves the other layers of a stack as drafts (repository-helpers#900). |
| Dev workflow | `scripts/dev/merge-stack` | Land a PR through the merge queue: `gh stack merge` for a PR in a gh stack (auto-merge is unavailable for stacked PRs), `gh pr merge --auto` (merge queue on the base branch) or `gh pr merge --auto --squash` (auto-merge only) otherwise, and, with neither (a plan without rulesets or branch protection), merges directly with `gh pr merge --squash --match-head-commit <the head it checked>` only when the PR targets the default branch and is confirmed not to be in a gh stack (an unreadable stack refuses), `mergeStateStatus` is `CLEAN` and every check is green, all read in one response so the head cannot change between check and merge (a pending or failing check, or no reported check, is refused with nothing merged; `--allow-no-checks` lets a clean PR with no reported check through, for a repository that has no CI, and the note then ends in `checks=none`, and one `NOTE: MERGE_STACK_DIRECT` line is printed), and refuses when the marker is `graphite`; when a merge queue exists but repository auto-merge is off (gh then fails with `Auto merge is not allowed`, cli/cli#13398) it enqueues with the `enqueuePullRequest` mutation; confirms the enqueue. Before anything merges it runs `check-signed-commits`, taken from freshly fetched `main` of its own checkout (never the working tree), on every PR that would land, and refuses an unverified or unreadable commit; plain merges are pinned to the checked head (repository-helpers#929). Refuses (exit 2) a PR (or any open PR of its stack) whose enabled agent reviewer has not finished reviewing the current head, naming the `wait-for-agent-review loop --pr <n>` command to run, and fails closed when the review state cannot be read (an unreadable Bugbot or CodeRabbit check, or a Bugbot review requested with no check yet, counts as outstanding); `--allow-pending-agent-review` merges anyway with one `NOTE: MERGE_STACK_AGENT_REVIEW_ALLOWED` line (repository-helpers#967). Refuses a PR (or any open PR of its stack) with an unresolved review thread, or whose thread count cannot be read, naming the `list-feedback` / `reply-thread` / `resolve-thread` commands that answer it (`--allow-unresolved-threads` merges anyway with one `NOTE: MERGE_STACK_THREADS_ALLOWED` line, repository-helpers#936). |
| Dev workflow | `scripts/dev/approve-pending-deployments` | Approve WAITING environment jobs on the operator's behalf. |
| Dev workflow | `scripts/dev/post-pr-submission-checks` | Wait for PR CI; print agent-friendly failure excerpts. A failure that comes from a cancelled Actions run whose workflow has a newer run on the head (an aggregate job failing because a duplicate run cancelled its dependencies) is not a result while that newest run is unfinished (the row stays pending and the gate keeps waiting) or once it completed with success (the row is dropped); a newest run that ended any other way leaves the failure standing. Each such row is named once per wait and reason by `NOTE: CI_FAILURE_SUPERSEDED pr=… check=… run=… reason=…`, at the cost of one extra `gh pr view` and one `gh run list` per poll while a failing row exists (repository-helpers#884). A run whose only failures are a runner that was never acquired (an outage, not a flake) is re-run with `gh run rerun --failed` and the wait continues (`ci_rerun_runner_outage_runs` in `scripts/lib/ci-check-rollup`, shared with the review loop's CI status): at most `CI_RUNNER_RERUN_MAX` reruns per run (default 2, read from the run's attempt number), `CI_RUNNER_RERUN_BACKOFF_S` times the attempt between them (default 60), one `NOTE: CI_RUNNER_RERUN` per rerun; a run with any real failure, or any failing check that is not one of those runs (a commit status, a third-party check app), is never re-run, an attempt is claimed atomically so two pollers re-run it once, the recovery state lives in a private directory under `~/scratch/repository-helpers` (`CI_RUNNER_RERUN_STATE_DIR`), and a spent budget ends with one `ERROR: CI_RUNNER_NOT_ACQUIRED ... url=...` line (the review loop repeats it at most every `CI_RUNNER_RERUN_NOTE_EVERY_S` seconds, 300 by default; the process that fails the gate always prints it) naming an infrastructure outage, not a CI failure (repository-helpers#922). The wait budget (`POST_PR_CHECKS_TIMEOUT`) does not count time the poll spent waiting on GitHub (the pace gate, the rate-limit wait and the transient-network backoff): each of those sleeps appends its wait, in milliseconds, to the file named by `GITHUB_API_PACED_MS_FILE`, the wait subtracts the total, and `ERROR: WAIT_TIMEOUT` carries `paced_s=<seconds>` (repository-helpers#943). |
| Dev workflow | `scripts/dev/ship-and-review` | Submit + CI wait + `wait-for-agent-review loop`. |
| Dev workflow | `scripts/dev/check-signed-commits` | CI fails a PR (forks included) or merge-queue range with any commit GitHub does not report as verified; part of the required `shellcheck + tests` rollup (repository-helpers#927). |
| Dev workflow | `scripts/dev/with-tmp-layout` | Run a command with temp files under `$TMPDIR/<project>/<branch>/<tool>` (test tools removed on success, kept on failure; uv/pnpm caches kept; 3-day stale sweep); shared lib `scripts/lib/tmp-layout`. Consumer CI gets it through the composite action `actions/setup-tmp-layout` (exports `REPOSITORY_HELPERS_DIR`; nothing is copied into consumers). |

Shared libraries live under `scripts/lib/` (runner, repo-practices, agent-review, on-deploy-deps, release-age-defaults, …).

---

## Language & Runtime

- Scripts live in `scripts/` (e.g. `scripts/dep-updater`, `scripts/setup-service`). Sub-directories are allowed (e.g. `scripts/dev/start-development`).
- Tests live in `tests/` and mirror the script name (e.g. `tests/dep-updater.test`).
- Target **bash ≥ 5.x** (every script declares `#!/usr/bin/env bash` and uses `set -euo pipefail`).
- External runtime dependencies: `git`, `gh` (GitHub CLI, with the `gh stack` extension), `jq`, `rg` (ripgrep), `timeout` (GNU coreutils; `gtimeout` also satisfies it — the shared GitHub API executor caps every `gh` attempt with it and refuses to run uncapped without it), `actionlint`, the optional CodeRabbit CLI (`coderabbit` / `cr`, see `scripts/dev/coderabbit-cli-review`), plus the ecosystem tools being managed (`pnpm`, `pip`, `uv`, `poetry`, `cargo` + `cargo-outdated` + the `clippy` component) as optional callees. Rust is required for any repo dep-updater detects as a Cargo project — it shells out to `cargo outdated` and `cargo add`, and the Rust post-bump clippy recovery invariant below assumes a toolchain.

 ```bash
  rustup component add clippy             # absent under rustup's minimal profile
  cargo install cargo-outdated --locked   # same line CI uses
  ```

 Provisioning notes for the batch host:
 - apt's Rust is too old for current `cargo-outdated` — install via rustup. On Debian/Ubuntu `build-essential pkg-config libssl-dev` are also needed for `openssl-sys` / `libgit2-sys`.
 - `~/.cargo/bin` is not on a systemd/cron `PATH` by default, so a timer-run batch can still report the tool missing after a successful interactive install (see `tooling_path_ensure_gnu_userland` / the cron bootstraps).

 A host missing one of these no longer fails the whole run: `--batch --all` skips those repos and reports them under **Skipped (missing tooling)** in the email (see the batch-all invariant below).
- No Node.js helpers, and no Python as a general scripting language: scripts under `scripts/` stay pure Bash. Python is allowed only for embedded evaluators and CI helpers, where parsing or evaluating structured data is poor in Bash (today `scripts/lib/ci-desloppify` and `scripts/lib/ci-desloppify-policy`, which embed Python evaluators run through `python3`, and the `assert-uv-lock-version` workflow snippet, which runs its Python with `uv run --no-project`). Such a helper still follows the Bash conventions below (`set -euo pipefail`, quoting, `shellcheck`), keeps to standard-library imports, and has its behaviour tested from a `tests/*.test` Bash harness.
- Test harnesses are plain Bash — no test framework installs required.

---

## Formatting & Style

- **No automated formatter.** Consistency is enforced by the conventions below and by `shellcheck`.
- Indentation: **2 spaces**. Never tabs.
- Line length: soft limit of **100 characters**; hard limit of **120**. Comments may exceed only when a long URL would otherwise be broken.
- Function definitions use the `name() {` form (no `function` keyword).
- Opening `{` stays on the same line as the function name or control keyword.
- Always quote variable expansions: `"$var"`, `"${array[@]}"`.
- Prefer `[[` over `[` for conditionals.
- Use `$(...)` for command substitution, never backticks.

---

## Linting

- **`shellcheck`** is mandatory. CI and `scripts/dev/pre-pr-checks` both run `shellcheck -S info` over the full `scripts/**` + `tests/**` globs, at a **pinned version** resolved through `scripts/lib/ci-shellcheck` (currently `0.11.0`) so a developer's local shellcheck can never diverge from CI (repository-helpers#594). The `shellcheck` job downloads the pinned release binary (SHA-256-verified, HTTPS) when the pinned version is not already resolvable — locally into `~/.cache/repository-helpers/bin`, in CI (`CI` set) into `/usr/local/bin` with `sudo -n`, and never with sudo by default on a developer host (only an explicit `CI_SHELLCHECK_BIN_DIR=/usr/local/bin` asks for it, and then as `sudo -n`; `CI_SHELLCHECK_SUDO_UNAVAILABLE` when passwordless sudo fails; `CI_SHELLCHECK_BIN_DIR` overrides; #948) — so a machine with no shellcheck, or the wrong version, still passes. Override the version for local experiments with `SHELLCHECK_VERSION` (checksum check is skipped then). `scripts/github-repo-lint` warns when `ci_shellcheck_version` / `ci_shellcheck_sha256` fall behind the newest release-age-eligible shellcheck (same gate as the gitleaks pin); bump both together and re-sync consumers.
- Zero findings at the `info` level is the bar. No `# shellcheck disable=` suppressions unless absolutely unavoidable; every suppression must have a comment explaining why.
- Key rules that are always errors:
  - **SC2155** — never combine `local`/`readonly` with a command substitution assignment; declare separately to preserve the exit code.
  - **SC2015** — never use `A && B || C` as a substitute for `if/then/else`; C will run whenever B fails.
  - **SC2086** — always double-quote expansions unless word-splitting is explicitly intended.

---

## Testing

- Test files live in `tests/` with no extension (e.g. `tests/dep-updater.test`).
- **Keep every test file under ~60s** so CI can run files as parallel shards (#692). A file that grows past that is split into several files, never filtered by section name. The `github-repo-lint` / `repo-practices` tests are already split into `tests/github-repo-lint-part-*.test`: add new sections to the lightest part, and read the how-to at the top of `tests/lib/github-repo-lint-part-init` first.
- Run with: `bash tests/<script-name>.test`
- Tests are grouped into sections (`=== section name ===`). Each test prints `[PASS]` or `[FAIL]` and the suite exits non-zero if anything fails.
- **Every new behaviour or bug fix must be accompanied by a test**, even if that test is a dry-run smoke test or a static-analysis assertion (`awk`/`grep` over the source).
- Tests must be **deterministic**: no `sleep` for timing, no real network calls, no real git operations on remote state.
- Tests never wait on or write to the host-wide GitHub API pace state (#942): `scripts/dev/run-tests` sets `GITHUB_API_PACING=0` and a per-test `GITHUB_API_STATE_DIR`, and `tests/lib/no-host-pacing` (sourced by `tests/lib/test-assert`) does the same default for a file run directly; a test file that sources neither must set `GITHUB_API_PACING` itself, enforced by `tests/test-pace-isolation.test`. A test that exercises the gate opts in with its own `GITHUB_API_PACING=1` and state directory.
- Tests never scan the host's sibling clones (#975): `tests/lib/no-host-pacing` (and so `scripts/dev/run-tests`' files, through `tests/lib/test-assert`) points `GITHUB_REPO_LINT_SCAN_ROOT` at a path that cannot exist (nothing is created, so nothing leaks) unless the file sets one, because an audit otherwise indexes every checkout next to the repository (about a third of a `github-repo-lint` test file's time) and a test's result would depend on the developer host. A test that needs clones sets `GITHUB_REPO_LINT_SCAN_ROOT` itself.
- Static analysis tests (e.g. "no `local -r` inside loops") live in a dedicated `=== static: ... ===` section.
- Shared libs must not hardcode sibling org repo names; discover via `rp_DEFAULT_ORG` (`the-hcma`) helpers (`rp_discover_org_repos`, etc.). Enforce with `rp_assert_no_hardcoded_consumer_repo_names` in `tests/lib/test-assert` (see `.cursor/rules/no-hardcoded-org-repos.mdc`).
- Test names must read as sentences: `output contains "[worktree] Creating worktree at:"`.
- Do not write tests that only assert a function was reached — assert the observable output or exit code.

---

## Repository

- Remote: `https://github.com/the-hcma/repository-helpers` (public).
- Do not change the repository's visibility without explicit approval.
- Never commit secrets, credentials, or API keys — use environment variables.

---

## dep-updater Behavioral Invariants

- **Stacking backend follows `.github/stacking-tool`.** Consumer repos declare `gh-stack` in `.github/stacking-tool`. dep-updater uses `gh stack submit`. **When the marker is absent, dep-updater selects `gh-stack`** (logged as the missing-marker default); invalid markers still fail. Other helpers (`github-repo-lint --apply-fix`, `start-development`) also use `gh-stack` as the org default when the marker is missing. Graphite is retired org-wide (repository-helpers#772): `scripts/lib/stacking-tool` and dep-updater refuse a leftover `graphite` marker, so migrate such a repo to `gh-stack` (the marker cutover checklist below) instead of running `gt` by hand. Merge enqueue uses `gh pr merge --auto --squash` (GitHub native merge queue — org default). Leftover `merge-it` / `merge-mq` labels are ignored and must not select Graphite MQ enqueue.
- **Never introduce `==` pins (Python).** dep-updater always writes `>=` floor constraints when bumping a Python dependency. It must never lock a package to an exact version.
- **Respect existing pins for pip / pipenv / poetry.** For these ecosystems, `==` signals a deliberate user decision to lock a specific version. dep-updater skips those packages entirely (`py_is_pinned`).
- **uv `==` pins are not treated as intentional freezes.** dep-updater updates them and promotes the constraint to `>=` on bump. The transitive constraint check (`uv pip install --dry-run`) still gates upgrades that would violate real transitive constraints.
- **npm exact pins are updated in place, not skipped.** An exact version in `package.json` (e.g. `"vitest": "4.1.4"`) is bumped to the new version while preserving the exact style (no promotion to `^`). This matches Dependabot's behaviour. Local/git references (`workspace:`, `file:`, `link:`, `git`) are still skipped.
- **Release age (dep-updater 9 days, Dependabot 10 days).** dep-updater does not propose bumps to registry versions published less than **9 days** ago (`scripts/lib/release-age-defaults`). Dependabot `cooldown` on managed repos is **one day longer** (10 days) so dep-updater lands updates first. When the target project sets a higher `minimumReleaseAge` in `pnpm-workspace.yaml`, the larger value is used for npm. The same 9-day gate applies to Python/PyPI, GitHub Actions and Rust (crates.io) bumps.
- **npm picks the newest eligible version, not only dist-tags.latest.** When `dist-tags.latest` is still inside the release-age window, dep-updater walks stable registry versions (newest-first) and proposes the newest one that passes release-age and closure checks — matching Dependabot cooldown behaviour and GitHub Actions `_gha_pick_eligible_new_ref`.
- **Platform-marked uv deps are discovered from `uv.lock`, not the environment.** Deps carrying a PEP 508 environment marker that excludes the batch host (e.g. `sys_platform == 'darwin'` under the Linux timer) never install there, so `uv pip list --outdated` cannot see them and the `>=` floor scan skips them as uninstalled. `py_uv_marker_gated_rows` seeds them from the **universal** `uv.lock` (which records every marker branch) so `==`/`>=` specifiers in `[project.optional-dependencies]` and `[dependency-groups]` still get bumped. These candidates also skip `py_uv_probe_transitive_upgrade` — that dry-run is current-platform only and would always reject them — and are gated by the batch `uv lock` filter instead. No macOS runner is required: `uv lock` resolves darwin-only upgrades from Linux (repository-helpers#532).
- **Python (uv) picks the newest eligible version, including floor-only bumps.** When `uv pip list --outdated` latest or a stale `>=` floor’s installed target is still inside the release-age window, `py_pick_eligible_new_version` walks PyPI (newest-first) and proposes the newest age-eligible stable version newer than the current floor/installed baseline — same idea as npm/GHA (e.g. raise `ruff>=0.15.17` to `>=0.15.21` when `0.15.22` is too new).
- **Rust picks the newest eligible version, not only what `cargo outdated` proposes.** `rust_outdated` asks the crates.io versions API (`rust_pick_eligible_new_version`) for each row and proposes the newest stable, non-yanked version that is newer than the current one, no newer than `cargo outdated`'s target (its in-range compat version, else the latest) and at least 9 days old, so a freshly published `0.40.0` falls back to the newest older eligible version. When none is old enough the row is skipped with one log line saying how many days remain. After `cargo add` the lockfile is held at exactly that version with `cargo update --precise` (`rust_pin_locked_version`), because Cargo otherwise re-resolves to the newest release matching `^X`, which can still be inside the window; a lock that cannot be held there refuses the bump with `ERROR: RUST_LOCK_DRIFT crate=... wanted=... locked=...` and reverts the Rust changes. The lookup reads the newest 100 versions by semver and the picker works over that page; the row is skipped with a log line only when no version on it qualifies (a page whose versions are all prereleases or yanked included). A crates.io lookup that fails, a crate it does not list, or a version with no usable publish time keeps the target (fail open, like PyPI), and `DEP_UPDATER_SKIP_CRATES_REGISTRY=1` turns the lookup off. Rust has no CVE exemption, because dep-updater has no `cargo audit` data to key one on (repository-helpers#819).
- **TypeScript major bumps are held.** dep-updater does not propose `typescript` major upgrades (e.g. 6.x → 7.x). TypeScript 7 removed the programmatic APIs that `typescript-eslint` needs, so majors break ESLint CI until upstream supports them. Same-major patch/minor bumps still land; CVE-driven majors are still allowed.
- **CVE / security bumps can land early.** Dependabot **security** PRs ignore the version-update `cooldown` and may open immediately. **dep-updater** skips the 9-day gate when `npm audit` or `pip-audit` reports a CVE fix (`npm_pkg_has_cve_fix_in_audit` / `py_pkg_has_cve_fix_in_audit`). The uv floor lock (`py_uv_floor_lock`) applies the same exemption: a CVE-fix package gets no `--exclude-newer-package` gate, because its fix version is usually inside the window and the lock would be unsatisfiable by construction (repository-helpers#758). Routine **version-update** PRs from Dependabot still wait 10 days (weekly scan + cooldown); dep-updater usually lands those first — close redundant Dependabot version PRs when appropriate.
- **pnpm grandfathering (cutover only).** When enabling `minimumReleaseAge` on a repo with an existing lockfile, run `scripts/grandfather-pnpm-release-age` once to write `pnpm-workspace.yaml` with `minimumReleaseAgeExclude: ["*"]` so the current lockfile keeps passing CI under pnpm 11.1.3+. No registry file or prune step—**forward** bumps are gated by dep-updater (9 days) and Dependabot cooldown (10 days).
- **GitHub Actions pins follow their own style.** `@v6` (major-only) bumps to the latest release semver when newer—patch within the same major (`v6` → `v6.0.2`) or major jump (`v7` → `v8.1.0`), matching Dependabot. `@v1.7.12` / `@0.36.0` (full semver) is bumped on any newer release. The `v`-prefix style of the existing pin is preserved. A commit-SHA pin with a bare version comment (`@<sha> # v1.2.3`) is bumped to the SHA of the newer eligible tag and keeps its SHA form; a SHA pin with no version comment (no baseline to compare) and local actions (`./path`) are never touched. **One action pinned both ways at one version** (`@v1.2.3` in one workflow, `@<sha> # v1.2.3` in another) moves as one: `gha_outdated` emits the SHA pin and `gha_patch_workflow_pins` moves the tag pins of that version in the same pass, so a batch never leaves one style behind for Dependabot to bump as a duplicate PR; pins at other versions wait for the next run. The same pins in a composite action (`action.yml` / `action.yaml` anywhere in the repository except the directories discovery skips or excludes: `.git`, `.worktrees`, `node_modules`, `vendor`, `dist`, `build`, `coverage`, `tmp`, `out`, `fixtures`, `__fixtures__` and `testdata`) are scanned and patched with the workflows, and a sub-path `uses:` (`owner/repo/sub/dir@ref`, a reusable workflow `owner/repo/.github/workflows/x.yml@ref`) is looked up in its `owner/repo` (`_gha_repo_slug`) (#918).
- **Pre-commit `rev:` pins are bumped with the Actions pins (#918).** `precommit_outdated` reads the root `.pre-commit-config.yaml` / `.yml` (never a nested one, never an excluded one) and returns `<owner/repo> <cur> <new>` rows through `gha_outdated`, so the single, per-package, batch and dry-run paths all see them; `precommit_patch_pins` (called from `gha_patch_workflow_pins` when it has the repository root) rewrites the `rev:` in place, keeping the quote style and trailing comment, and `_gha_stage_composite_changes` stages the file. The picker and the 9-day gate are `_gha_pick_eligible_new_ref`. Only GitHub-hosted repos with a version-shaped `rev:` are touched: a frozen pin (`rev: <sha>  # frozen: vX.Y.Z`) moves to the new tag's SHA and `# frozen: <new>` comment, a branch, a SHA with no frozen comment, a `local` / `meta` repo or another host is left alone. A repo with a pre-commit config enables the `github-actions` ecosystem (`has_gha`), and discovery reports the file `scanned`.
- **Tool-version pins are reported, not rewritten (#918).** `dep_updater_read_tool_versions` reads every `tool-version` place discovery found (`.python-version`, `.nvmrc`, `.tool-versions`, `rust-toolchain`, `rust-toolchain.toml`; `dep_discovery_tool_version_pins` parses them) from the ref the file list came from, skips an `excluded` file, prints one `NOTE: TOOL_VERSION_PIN path=... tool=... value=...` per pin and puts the rows under `discovery.tool_versions` in `--report-json`. Nothing is rewritten, because a floating pin (`3.12`, `24`, `stable`) has no patch to bump and moving its minor or major is a support decision. Only a regular file is read (on `origin/main` its tree mode must be `100644` or `100755`; in a work tree no component of the path may be a symlink and it must stay inside the repository; on `origin/main` every read inside `dep_updater_discover_places`, the file list and `dependabot.yml` included, uses the one commit `discovery_ref` named (`tree_ref`), never the moving ref; the exclude rules are loaded before it, in their own step, so a rule that changes in between can still decide which files are read), and a symlink, a file with a symlinked parent or a file that cannot be read is `NOTE: TOOL_VERSION_UNREADABLE`, never a pin and never an empty result. A file that declares several versions gives one pin each. A `rust-toolchain.toml` channel is read only as a `channel` key at the start of a line inside `[toolchain]` with a single-line string value; a dotted key, an inline table, a multiline string (its lines are skipped, and a file with any TOML header or key reads no legacy bare-word version) or a value with a backslash escape gives `NOTE: TOOL_VERSION_UNREADABLE` rather than a guess. Setup-action `version:` inputs are not read yet.
- **Dockerfile base images are reported, not rewritten (#918).** `dep_updater_read_dockerfiles` reads every `docker` place discovery found (`Dockerfile`, `Dockerfile.*`, `*.Dockerfile`, not an `excluded` one) through the same regular-file reader as the tool-version files (`dep_updater_read_place_file`: a regular file only, from the one commit `discovery_ref` named, a symlink or symlinked parent is unreadable), parses each `FROM` with `dep_discovery_dockerfile_images`, prints one `NOTE: DOCKER_BASE_IMAGE path=... image=... tag=... digest=... kind=...` per base image (`-` for an empty tag or digest) and puts the rows under `discovery.docker_images` in `--report-json`. `kind` is `versioned` (a tag that starts with a digit, `v` prefix allowed), `pinned` (a digest and no versioned tag, an exact pin), `floating` (no tag or digest, or a name such as `latest`, `alpine`, `bookworm`), `variable` (the reference holds a `$` expansion, so the file does not say), `scratch` (`FROM scratch`, nothing to update) or `unparsed` (a heredoc never closed, so the rest of the file cannot be read reliably; image, tag and digest are `-`). A `FROM` of an earlier stage is no image and gives no row. The parser handles `--platform` flags, `AS` names (matched exactly, so `FROM base AS base-dev` is read right), registry ports, digests, any case of the keyword, comments, continuation lines joined with no separator as Docker joins them, the `# escape=` directive (backtick; honored only among the leading `# key=value` directives, and an unknown key ends them), an escaped escape character at the end of a line (no continuation) and the bodies of heredocs on `RUN`, `COPY` and `ADD` lines, also behind `ONBUILD` (several per line, quoted delimiters included; a marker attached to the command such as `cat<<EOF` counts; quoted text, a here-string and a shift inside `$(( ... ))` are not heredocs; the closing line is the delimiter alone at column 0, or after tabs for `<<-`). Nothing is rewritten. For a `versioned` base image with no digest the reader also asks Docker Hub (`docker_pick_eligible_tags`, the newest 100 pushed tags, fetched once per Docker Hub repository per scan; the age is the tag's last push, so a re-pushed tag only looks younger (a frequently rebuilt current patch may never pass the gate, and a busy image can fill the page with recent pushes, which withholds a proposal and never hastens one) and a tag with no push time is not proposed; `DEP_UPDATER_SKIP_DOCKER_REGISTRY=1` turns it off; other registries are never looked up) and prints one `NOTE: DOCKER_BASE_IMAGE_UPDATE path=... image=... tag=... available=... change=patch|minor` per result: `patch` is the newest tag of the same shape (v-prefix, component count, suffix) in the same major.minor that is at least 9 days old, `minor` the newest such tag in a newer minor or major, reported only. A failed or undecodable lookup (a response with no `results` array included; both the request and the decode run as runner probes, so neither is recorded as a command failure of the run) prints one `NOTE: DOCKER_HUB_LOOKUP_FAILED image=... reason=request|undecodable-response` line straight to stderr (so `--report-json`, which implies `--quiet`, still shows it) and proposes nothing. Writing the bump into the Dockerfile is the next slice. A Dockerfile that cannot be read, or that has no `FROM` line, is `NOTE: DOCKER_BASE_IMAGE_UNREADABLE`, never an empty result. Compose image tags are not read yet, and a reference built from an `ARG` is `variable`, not resolved. Known limit: a heredoc delimiter is read as `[A-Za-z_][A-Za-z0-9_]*`, so one with other characters (`<<EOT-1`, `<<END.sh`) is cut short, the heredoc then never closes (or closes early on a body line equal to the prefix), and the file is reported `unparsed` or a body line may be read as an instruction; this is a logged decline of a model-review finding, because such delimiters are rare in Dockerfiles and the report-only output cannot change a file.
- **Test fixture paths are never bumped (#919).** Discovery skips a file under a `tests`, `test`, `corpus` or `examples` directory (`excluded`, `test_path_<name>`; a Cargo workspace member there is still scanned), `.github/dep-updater.yml` (read from `origin/main`) adds `exclude-paths` (`- path: <glob>` with a `reason:`, Dependabot glob syntax; one without a reason is applied and reported) and `include-paths`, and each `exclude-paths` of a `dependabot.yml` entry applies under that entry's directory, for every ecosystem; an exclude always wins over an include. `--include-tests` / `DEP_UPDATER_INCLUDE_TESTS=1` (forwarded to `--batch --all` children) turns the default skip off for `tests`, `test`, `corpus` and `examples` (never for `fixtures`, `testdata` or build output). The rules load at the top of `detect_ecosystem` so every scanner sees them, and a root manifest or lockfile an exclude rule names drops its ecosystem (`DEP_UPDATER_ECOSYSTEM_EXCLUDED`); an exclude matching a file edited elsewhere (a Cargo workspace member) fails loudly at commit time. Exclude rules also filter workflow files. An invalid `DEP_UPDATER_INCLUDE_TESTS` is an error. `_worktree_commit` runs `dep_updater_guard_excluded_paths` first and dies with `ERROR: EXCLUDED_PATH_CHANGED paths=...` when a staged dependency file (manifest, lockfile, Dockerfile, workflow, composite action; never a source file; a Cargo manifest is exempt from the test-path default only) is under a test path or matches an exclude rule; composite actions in excluded paths are left out of the scan (`_gha_composite_action_files`).
- **Rust post-bump clippy recovery.** After `cargo add` bumps (batch or single), dep-updater runs `cargo clippy --all-targets -- -D warnings`. On failure it tries `cargo clippy --fix` (mechanical suggestions only) and re-checks. Unrecovered failures log machine-parseable `ERROR: RUST_CLIPPY_RECOVER_FAILED`, revert the Rust bump (keeping other ecosystems), and continue (repository-helpers#433).
- **A Rust bump follows the crate to every direct declaration.** `cargo outdated` reports one row per crate, so after the row's own `cargo add` dep-updater lists every declaration of that crate with `cargo metadata` (the root table, `[dev-dependencies]`, `[build-dependencies]`, each `[target.'cfg(...)'.dependencies]` table and every workspace member) and runs the same `cargo add` for each, so the direct declarations of one crate never sit on two majors (the E0464 on the target's CI); a transitive dependency that requires another major can still add a second one to the lockfile, which this does not touch. After the bumps it re-reads the declarations and refuses the bump unless they all end on one requirement. A refusal is one machine-parseable line, `ERROR: RUST_DUAL_PIN_DIVERGED crate=... package=... kind=... target=...` when a declaration cannot be bumped or `ERROR: RUST_DUAL_PIN_DIVERGED crate=... reqs=...` when they still disagree (`ERROR: RUST_DUAL_PIN_UNREADABLE crate=...` when `cargo metadata` cannot be read); the Rust changes are reverted and the other ecosystems continue. A renamed dependency (`package = "..."`, which `cargo add` cannot bump) or a declaration with a `path` or git source (which `cargo add crate@version` would replace with the registry) refuses the bump before anything is changed, an exact `=x.y.z` requirement in any workspace member leaves the crate alone as an intentional pin, workspace rows that propose different targets for one crate are refused (`ERROR: RUST_DUAL_PIN_DIVERGED crate=... targets=...`), only the rows that were bumped appear in the PR body and the updates report (the check runs before the row's own `cargo add`, in the single and the batch path alike), and a failed row `cargo add` reverts its partial edit so it cannot leak into a later bump. The changed-path listing the revert works from is NUL-delimited (`git diff -z`, read with `read -d ''`), because git quotes a path with non-ASCII bytes, a double quote, a backslash or a control character otherwise and a quoted member manifest would escape the revert (repository-helpers#821). When reverting the Rust changes itself fails, the run aborts with `ERROR: RUST_REVERT_INCOMPLETE dir=... paths=...` instead of committing around a leftover Rust edit (repository-helpers#813).
- **Intentional dependency caps are acknowledged in `.dep-updater-acked-caps`, with an expiry.** A consumer repo lists a reviewed cap as `<pkg><cap>` (e.g. `microsoft-kiota-http<1.13.0`) in a committed `.dep-updater-acked-caps`; dep-updater then logs INFO instead of recording an ecosystem failure when a floor bump would cross it. Add `# ... review-by YYYY-MM-DD` to the entry: once that date passes the ack is expired and the cap WARNs and fails again, so an acknowledged cap cannot go silent forever (a date that is not a real calendar date counts as expired; `py_uv_cap_is_acked`, repository-helpers#685). Unlisted caps always fail loudly. The file is read from `origin/main`, so it takes effect only after it is merged.
- **Missing host tooling is a skip in `--batch --all`, not a repo failure.** Absent ecosystem tooling is a property of the host, not the repository, so `check_ecosystem_prereqs` exits **`dep_updater_exit_missing_tooling` (3)** after logging one `ERROR: MISSING_ECOSYSTEM_TOOLING tools=<list>` line instead of `die`ing with 1. A `--batch --all` parent treats exit 3 as `[batch-all] Skipping <repo>: missing host tooling (<tools>)`: `worst_exit` is unchanged, the ephemeral clone is **removed** (the fix is `cargo install` on the host, so there is nothing in the clone to repair), and the repos appear under **Skipped (missing tooling)** in the `dep-updater-batch-run` email so the provisioning gap stays visible. **Single-repo runs still fail loudly** — an operator who pointed dep-updater at one repo wants the error, not a silent skip. Non-tooling failures keep their existing exit code, clone retention, and Failed section (repository-helpers#535).
- **`--batch --all` may process repositories in parallel (`--jobs N`).** Default is the host core count capped at 4 (`DEP_UPDATER_JOBS` overrides and must be a positive integer; `--jobs 1` is the serial, live-streamed run). Serial and parallel runs share one code path (`batch_all_process_repo` writes its result to per-repo files; `batch_all_fold_result` folds them in repo order), so `worst_exit`, the failure summary, the updates report and the log markers `dep-updater-batch-run` parses do not depend on which repo finishes first. Parallel output is buffered per repo and replayed in order, not streamed. Never mutate shared state (the updates report, `worst_exit`, failure arrays, retained-clone count) from inside a worker — write a result file instead. INT/TERM must stop every worker and its descendants (repository-helpers#711). Every run also records its timing baseline (`TIMING` log lines plus one JSON line in `DEP_UPDATER_TIMINGS_FILE`, default `~/scratch/repository-helpers/dep-updater-batch-timings.jsonl`); keep recording all outcomes (ok, failed, skipped, died), not only successes.
- **Wait timeouts must be machine-parseable.** Any long-running wait loop (CI gating, merge polling, PR number discovery, etc.) must, on timeout, emit **one** concise line starting with `ERROR: WAIT_TIMEOUT ...` and then fail. Avoid multi-line timeout chatter — batch runs (`--batch --all`) postprocess these lines into end-of-run actionable summaries.
- **The merge wait notices a merge-queue removal instead of timing out (`gh` merge path).** GitHub drops a healthy PR from the merge queue when the queue's own CI run fails (a flaky test, a release-download outage, or an unacquired runner), which used to show up only as a `WAIT_TIMEOUT`. The default `--merge-timeout` is 20 minutes (exceeding `protect-main`'s 15-minute `check_response_timeout_minutes` plus GitHub's queue-eviction lag, so a timed-out merge-queue run surfaces `RemovedFromMergeQueueEvent` before the wait expires). `merge_pr_via_gh_single` remembers the id of the PR's latest `RemovedFromMergeQueueEvent` before it enables auto-merge (`gh_pr_merge_queue_removals`, read from the filtered timeline nodes; it compares ids and never counts, because `totalCount` counts every timeline item and a count stops growing once the page of 50 is full; the removal GitHub records when the PR merges, reason `merged`, is not a removal) and re-checks about every 30 seconds. A different latest removal with reason `failed_checks` is re-enqueued once, through the shared rate-limit executor, with `gh pr merge --auto --squash` after one `NOTE: MERGE_QUEUE_REENQUEUE pr=#… repo=… reason=failed_checks` line, and resets the merge deadline to a fresh `--merge-timeout` budget for the new queue run. A second removal, a removal for any other reason, or a re-enqueue that fails ends the wait with **one** `ERROR: MERGE_QUEUE_REMOVED pr=#… repo=… reason=… reenqueued=0|1|failed` line (recorded as the run's failure, scraped into the batch summary like `WAIT_TIMEOUT`), and `cleanup_on_error` leaves the PR open for retry. A failed lookup returns nothing and is never treated as a removal; a PR that is still queued but slow keeps the plain `WAIT_TIMEOUT` (repository-helpers#844).
- **`--batch --all` fails fast on a nearly full temp filesystem.** Before it creates the ephemeral clone root, `batch_all_check_free_space` reads the free space under the temp directory (`--tmpdir` when given, else `$TMPDIR`, else `/tmp`; plus `$TMPDIR` too when `--tmpdir` points elsewhere, since plain `mktemp` uses it; `df --output=avail`) and, below `DEP_UPDATER_MIN_FREE_MB` (a positive integer of at most nine digits, default 3072; an invalid value is an error like `DEP_UPDATER_JOBS`), logs one machine-parseable `ERROR: LOW_DISK_SPACE path=... free_mb=... required_mb=...` line and returns non-zero before any clone, worktree or PR exists. The stale-clone reaper runs first so it can reclaim space. An unreadable `df` result is a NOTE, never a failure. `dep-updater-batch-run` puts that line at the top of its email. A child whose log shows `No space left on device` is reported with the root cause `LOW_DISK_SPACE` instead of the downstream symptom (for example an empty CI status), because a full disk used to surface as "Could not determine CI status" after the PRs were already open (repository-helpers#768). A full disk also leaves the run's PRs open: `runner_report_command_failure` names `No space left on device` in the recorded failure reason whenever the phrase appears anywhere in the failing command's stderr (the first stderr line is kept), and `cleanup_on_error` keeps the PRs open with the usual `left this PR open for retry` comment for that reason, like the merge and CI-gate failures, instead of closing a recoverable PR the next run would only recreate (repository-helpers#770).
- **dep-updater approves waiting environments during its CI wait.** A dep-updater PR that touches a path-filtered workflow (for example `.github/workflows/dep-updater.yml`) is gated on a protected environment, so `wait_for_ci` runs `scripts/dev/approve-pending-deployments --pr N --repo OWNER/NAME` on the first pending poll and about once a minute after, instead of timing out after 20 minutes (repository-helpers#731). A failed approval stops the run with one machine-parseable `ERROR: ENVIRONMENT_APPROVAL_FAILED pr=# repo=...` line.
- **dep-updater re-runs failed Actions jobs once before closing a CI flake.** On the first `failure` rollup, `wait_for_ci` calls `gh run rerun --failed` for the newest failed/timed_out/startup_failure Actions run per workflow on the PR head (a newer success or in-progress/queued run for that workflow skips it; a newer cancelled/skipped run does not hide an older failure), logs one machine-parseable `NOTE: CI_FLAKE_RETRY pr=#… run=…` line per re-queued run, resets the 20-minute wait budget, and keeps polling until the rollup leaves `failure` (or a 90s grace expires). Partial re-queue success still continues polling; a second failure after the re-run starts, a failure with no Actions run to re-queue, or every `gh run rerun` failing still closes the PR as before. A failed run listing logs `NOTE: CI_FAILED_RUN_LIST_UNAVAILABLE` and skips the retry. `dep-updater-batch-run` does not special-case these notes; they remain operator-visible breadcrumbs in the batch log. When the only pending checks are Actions jobs with no runner and no steps, that 20-minute budget is extended once (`NOTE: CI_RUNNER_QUEUE`) instead of `WAIT_TIMEOUT`, because a macOS queue GitHub has not given up on yet is not a failed update (repository-helpers#993). Before a `success` verdict, on every `failure` poll outside flake grace, and on a `pending` rollup that still has CANCELLED rows while not suppressing post-flake cancelled-outage recovery (gating treats CANCELLED-only as pending, not failure), `wait_for_ci` calls `ci_rerun_runner_outage_runs` with a runs list and rollup that already dropped ignored workflows: on success and on that pending path, when required contexts are known, both are limited to those required-check names (and then to that workflow's runs) so an optional *workflow*'s outage cannot hold the gate (an optional job in the same workflow as a required check can still share that run); a newest run that failed or was cancelled only because no runner was acquired is re-run and the wait continues without resetting the 20-minute budget, including when an older run of the same check already succeeded, and a spent budget dies with `CI_RUNNER_NOT_ACQUIRED` and leaves the PR open. On the `failure` branch the outage helper is not called during the 90s flake-rerun grace (`awaiting_rerun_start`); a pending rollup clears that grace and sets `suppress_cancelled_outage` until the next success or failure so a flake `gh run rerun` that shows attempt 2 queued is not mis-logged as `CI_RUNNER_OUTAGE` across later pending polls (the helper still runs on CANCELLED rows, so a re-run that itself ends CANCELLED for no runner is recovered). The one-shot queue extension normalizes the rollup (and drops agent-product checks) before probing for a runner-less job, so a completed commit status cannot block it.
- **Flaky tests are never accepted (#884).** `post-pr-submission-checks` fails a PR whose CI went green only after a run failed on the same head: a run that passed on a rerun attempt after a failed attempt (every earlier attempt is read with `gh api .../attempts/<n>`, so a failed attempt followed by a cancelled one and then a pass still counts), or a newer run of the same workflow that passed after a failed run on the head (a cancelled run is not a failure; that is `CI_FAILURE_SUPERSEDED`). It prints `ERROR: CI_FLAKE_DETECTED` naming the runs and exits non-zero; there is no override, so the fix is the root cause, pushed as a new head. The policy separates infrastructure from flakes: an outage is transient and outside our control, so it is retried; a flake is transient but comes from our code or tests, so it is fixed (repository-helpers#902). A failed attempt that failed because a job never got a runner (GitHub's "was not acquired by Runner" outage: no runner, no steps, concluded `failure`, `timed_out`, `startup_failure` or `cancelled`, the last only after a wait of at least 10 minutes for a runner (`ci_runner_wait_min_s`), because a shorter cancel is another cause such as a newer run through `concurrency:`; a cancelled job that did run is not part of the outage either, and a later cancelled job never moves the cutoff), where every other failed job is an aggregate that started after that job gave up (a failed job that ran alongside it is a real failure), is not a flake ("aggregate" is a timing heuristic, since the jobs API does not say which job `needs:` which: a late independent job that failed for real is taken for one; a known limit): it is noted as `NOTE: CI_RERUN_RUNNER_NOT_ACQUIRED` and re-running it stays the fix (an unreadable job list for a failed attempt counts as a failure, while an earlier attempt whose own conclusion cannot be read is not counted, in both checks). Workflows with a check the gate ignores (`close-merged-prs`, `cleanup-merged-branch`, labels, dependabot) are not scanned, since re-running repository-maintenance automation is not a flaky test, and a rerun that is still running or was cancelled is read attempt by attempt too. With a `gh` older than 2.46 (no `attempt` or `event` in `gh run list`) the superseded-run logic keeps working and the gate prints `NOTE: CI_FLAKE_CHECK_DEGRADED`. Runs are paired by workflow and trigger event: a failed `push` run and a passing `pull_request` run test different things and are not a retry. The org rule `pr-ship-and-review` (template in `scripts/lib/repo-practices-agents/rules/`, and the canonical `ship-and-review` skill) states the policy, and `github-repo-lint --suggest` SUGGESTs a refresh and `--apply-fix` queues it (from the template) for an org repo whose rule predates it (a SUGGEST, not a FAIL, so the rollout does not turn every repo red at once; the rule stays valid without it). A failed run followed by a passing run of the same head is reported as a flake even when the cause was the base branch, not the test (a pull_request run tests the merge with the base): there is no way to tell them apart, so the answer is a new head. Do not add a known-flaky list, allowlist, quarantine or retry-until-green. **Known exception that conflicts with this:** dep-updater's `CI_FLAKE_RETRY` (previous entry) still re-runs once and accepts the green result; it predates the policy and has to change.
- **Rollout candidate PRs get a real title.** `rp_apply_candidate_fix_stack` sets the PR title (`chore: apply org repo-practices fixes (N files)`, or the single file's message) in the same `gh pr edit` that writes the rollout-notice body. `gh stack submit` derives the title from the branch name ("repo practices/candidate fixes"), and a repo whose squash title is not a release signal never gets it corrected by the Conventional Commits check (`PR_CC_TITLE_SKIPPED`).
- **GNU userland on macOS.** Prefer Homebrew gnubin on `PATH` via `tooling_path_ensure_gnu_userland` / the cron and node bootstraps (`brew install coreutils gnu-sed grep util-linux findutils`) so scripts can assume GNU `sed`, `grep -P`, `date -Is`, `timeout`, `flock`, and `find`. On Darwin, missing or BSD tools fail early with an install hint — do not rely on silent fallback. Do not add BSD vs GNU branches at call sites. `dep-updater` in-place edits still resolve GNU sed explicitly (`gsed` / `tooling_prereq_gnu_sed_path`) as an additional hard prerequisite. Prefer portable bash constructs (`[[ -x ]]`, `[[ -f ]]`, glob loops) over GNU-only `find` primaries in new scripts — the prereq check is a safety net, not a reason to reach for `find` when a portable alternative exists.

---

## Repository practices (new and existing repos)

Run **`scripts/github-repo-lint`** to audit or onboard a GitHub repository against org conventions (merge settings, GitHub native merge queue, branch cleanup, and dependency release-age policy: Dependabot `cooldown` and pnpm `minimumReleaseAge` per `scripts/lib/release-age-defaults`).

```bash
scripts/github-repo-lint --new-repo --repo OWNER/NAME       # checklist + SUGGEST hints
scripts/github-repo-lint --repo OWNER/NAME --suggest        # audit one repo with remediation lines
scripts/github-repo-lint --all --org the-hcma               # every repo in the org
scripts/github-repo-lint --all --org the-hcma --jobs 1      # force a serial audit (default: min(cores, 4) repos at a time)
scripts/github-repo-lint --apply-fix --repo OWNER/NAME      # patch settings + one candidate PR
scripts/github-repo-lint --apply-fix --dry-run --repo OWNER/NAME  # preview: log planned changes, write nothing
scripts/github-repo-lint --apply-fix --only settings,candidate-files --repo OWNER/NAME  # those groups only
scripts/github-repo-lint --apply-fix --skip ruleset,classic-protection --repo OWNER/NAME
scripts/github-repo-lint --apply-fix --print --only settings --repo OWNER/NAME  # commands and rendered files; writes nothing
```

`--only` and `--skip` (repository-helpers#980) limit `--apply-fix` to named groups (`settings`, `ruleset`, `classic-protection`, `candidate-files`, `codeowners`, `labels`, `security`, `actions`, `agent-review-properties`). A group that is not selected is not changed. Each group is reported as applied, failed, already compliant, skipped by selection, or not checked. `--print` writes nothing and prints the exact `gh api` commands and the rendered candidate files on stdout. `--dry-run` honors the same selection.

`--jobs N` audits up to N repositories concurrently. Without it the count follows the host: the core count capped at 4 (more workers only queue behind the shared pacing gate), overridable with `GITHUB_REPO_LINT_JOBS` (a positive integer; anything else is an error, like `--jobs`); `--jobs 1` forces a serial run. Each repo's output is buffered and replayed in the original order and the `--compact` report is built from the same per-repo results, so the report and exit status match a serial run; output is not streamed, per-repo stdout precedes stderr, and per-process caches repeat per worker. `--apply-fix` stays serial, as does an unwritable `TMPDIR`; INT/TERM stops the workers and removes the buffers. Workers get private runner sub-sessions (`RUNNER_SESSION_DIR/worker-<n>`) because `runner_last_id` reads one shared `.order` file. All workers pace their `gh` calls through one shared state directory (`github_api_pace_gate` in `scripts/lib/github-api-rate-limit`: shared `blocked_until`, quota reserve, minimum call spacing; `flock` where available, `mkdir` lock otherwise), so one worker's rate limit pauses the others; `GITHUB_API_PACING=0` disables it. A caller that waits on the shared block says so on stderr with `NOTE: GITHUB_API_PACE_WAIT label=... until=... remaining=...s wake=HH:MM:SSZ` (the UTC wake-up clock; the quota-reserve stop adds the same `wake=`) and repeats the note every 300 s of waiting (`GITHUB_API_PACE_WAIT_NOTE_EVERY_S`, an invalid value falls back to 300), so a silent pause behind a `tail` is never unexplained (repository-helpers#793). In the parallel `--jobs` audit the workers' stderr is buffered, so the gate also writes each `GITHUB_API_PACE_WAIT` / `GITHUB_API_PACE_RESERVE` notice to a live channel (the parent's stderr, descriptor 201, named by `GITHUB_API_PACE_LIVE_FD` with the repo as `GITHUB_API_PACE_LIVE_LABEL`) as `[OWNER/NAME] NOTE: ...` while the worker waits; the buffered copy replayed afterwards is unchanged (repository-helpers#824). The review loop's wait (and so the CI poll) also backs off before the gate has to stop it: below `GITHUB_API_POLL_BACKOFF_BELOW` remaining calls (default 1000, read from the shared quota cache with no extra call) its poll interval grows in proportion to how far below that it is, up to `GITHUB_API_POLL_BACKOFF_MAX_S` (default 60), and it prints one `NOTE: GITHUB_API_POLL_BACKOFF label=... remaining=... interval=...s base=...s` line (`0` turns the backoff off; repository-helpers#824). `GITHUB_API_PACE_TRACE=<file>` (a regular file path; a FIFO is ignored) appends one `time pid event detail` line for every lock and claim step, a debug aid for rare scheduling-dependent failures that the racing-callers cases of `tests/github-api-pacing.test` print when they fail (repository-helpers#838). Within one repository's audit, `rp_check_one_repo` keeps a per-repository cache of GitHub contents reads (`rp_contents_cache_begin` / `rp_contents_cache_end`, files in a temp directory so it works across `$(...)` subshells): a file read that ended found or not found is answered locally the next time, a successful text read also answers the existence check for that path, a GitHub error is never cached, and with no cache directory set every read goes to GitHub as before (a `--apply-fix` run sets none, because it reads again after it has changed something, and a key too long for a file name reads from GitHub too). One audit asked for the same path about twice on average (111 reads, 55 distinct paths in a measured run), so this cuts a repository's calls by about 30% (repository-helpers#944). Every `gh api` / `gh pr` call in the library must go through `github_api_exec_with_rate_limit_retry` (enforced by `tests/github-api-pacing.test`).

CI (`.github/workflows/github-repo-lint.yml`) runs the same `--all --strict-onboarding --compact` audit only when a PR changes `.agents/rules/**`, `.agents/skills/**`, `.cursor/rules/**`, `.github/stacking-tool`, `.github/workflows/github-repo-lint.yml`, `scripts/github-repo-lint`, `scripts/lib/repo-practices-agents/**`, `scripts/lib/repo-practices-cursor/**`, or `scripts/lib/repo-practices`. Path filters skip the workflow (and the approval prompt) otherwise. When it does run, environment **`github-repo-lint`** waits to unlock **`REPO_LINT_TOKEN`**. A pull request from a fork gets no secrets, so the job is skipped for it (`if` on the job, before the environment, #982): a skipped run is not an audit, so a maintainer runs `scripts/github-repo-lint --all --org the-hcma --strict-onboarding --compact` locally before merging a fork PR that touches those paths.

CI (`.github/workflows/dep-updater.yml`) runs `scripts/dep-updater-ci-org-dry-run` (clone org repos, then `dep-updater --batch --all --dry-run --include-private`) only when a PR changes `.github/workflows/dep-updater.yml`, `scripts/dep-updater`, `scripts/dep-updater-batch-run`, `scripts/dep-updater-ci-org-dry-run`, `scripts/dep-updater-notifier`, or `scripts/lib/release-age-defaults`. Path filters skip the workflow (and the approval prompt) otherwise. When it does run, environment **`dep-updater`** waits to unlock **`DEP_UPDATER_TOKEN`** (same access as local `gh`; set from `gh auth token`). A pull request from a fork gets no secrets, so the job is skipped for it (`if` on the job, before the environment, #982): a skipped run is not an audit, so a maintainer runs `GH_TOKEN="$(gh auth token)" scripts/dep-updater-ci-org-dry-run --org the-hcma` locally (the script needs `GH_TOKEN` or `GITHUB_TOKEN` in the environment) before merging a fork PR that touches those paths.

**Coding agents MUST approve those waiting environments on the operator's behalf.** `gh` is the authenticated operator; do not wait for a human to click Approve in the Actions UI. `scripts/dev/post-pr-submission-checks`, the review loop and dep-updater's CI wait do this while waiting for CI. To approve immediately:

```bash
scripts/dev/approve-pending-deployments --pr <n>
```

If approval fails, those commands print **`ERROR: ENVIRONMENT_APPROVAL_FAILED`**. Stop and tell the operator — do not keep polling CI. The operator must approve the waiting environment or grant this `gh` identity reviewer access.

**`scripts/check-merge-settings`** is a thin wrapper (merge + GitHub MQ only). Prefer **`github-repo-lint`** for full coverage including branch cleanup workflows.

### `github-repo-lint` checks

Operator-oriented copy of this table also lives in [README.md](README.md#github-repo-lint-checks).

`scripts/lib/repo-practices` implements the audit. Use `--merge-only` (via `scripts/check-merge-settings`) to run only the merge-queue subset.

| Check | Full audit | Merge-only | What it validates |
| --- | --- | --- | --- |
| Release Please squash settings | yes | yes | Repos with `release-please.yml` use squash-only merges on `main` |
| `protect-main` ruleset | yes | yes | Squash-only + GitHub `merge_queue` (`SQUASH`) + `required_signatures` + `pull_request` `require_code_owner_review` (with an `OrganizationAdmin` bypass) on `refs/heads/main` when GitHub MQ, Release Please, or strict onboarding; a missing `required_signatures` FAILS in every mode (signed commits are enforced org-wide, repository-helpers#782); a missing `require_code_owner_review` FAILS `--new-repo` / `--strict-onboarding` and SUGGESTs routine `--all` / `--suggest`; `--apply-fix` adds them; `require_code_owner_review` present without the `OrganizationAdmin` bypass FAILS always (repository-helpers#609, #626) |
| Classic `main` protection | yes | — | CODEOWNERS reviews, CI contexts; no Graphite-only push restrictions (GitHub MQ profile) |
| Main HEAD commit verification | yes | — | Default-branch HEAD reports `commit.verification.verified` (bot authors skipped); an unverified HEAD FAILS in every mode, and unverified human commits among the last 20 on the default branch are reported as a SUGGEST (history is immutable, so they age out as signed commits land); no `--apply-fix` — re-sign and re-push (repository-helpers#609, #782) |
| GitHub merge queue wiring | yes | yes | `protect-main` `merge_queue`, `ci.yml` `merge_group` |
| Merged PR Closer retired | yes | — | SUGGEST-only: a leftover `.github/workflows/merged-pr-closer.yml` is reported and `--apply-fix` queues its deletion in the candidate PR (a deletion needs a local clone) |
| CI guard CodeRabbit-edit skip | yes | — | SUGGEST-only during the rollout: a `ci.yml` guard that skips CI on a CodeRabbit description edit reports the required check as skipped, which counts as passing and can override a failed check on the same head; `--apply-fix` removes the skip (from a local clone: the API-only fallback skips workflow files), and for a skip it cannot remove `--suggest` asks for a manual removal (#931) |
| `ci.yml` push trigger | yes | — | SUGGEST-only during the rollout, never a FAIL: a `ci.yml` with a `push:` trigger runs a second CI run on every push to a PR branch; the org guard skips it while a PR is open, which leaves a skipped copy of the required check on the head next to the `pull_request` one, and a hand rerun of it writes a newer skipped result over a failed check (#931); `--apply-fix` removes a block-form `push:` trigger (a quoted `"on":` key and any indentation included) and the guard's push-dedup block, which stays as dead code when it has an `else` or `elif` branch; the trigger is left for a manual removal, with a SUGGEST naming the reason, when it is in a one-line, list or flow form, when the workflow has no `pull_request:` trigger, or when `pull_request` has a `branches`, `branches-ignore`, `paths` or `paths-ignore` filter, or a `types:` filter whose own list lacks `synchronize`, or an alias (`*name`) standing for the mapping (a PR update could then start no CI; a flow mapping or quoted key is detected and left for a manual removal too) |
| Dependabot auto-merge retired | yes | — | SUGGEST-only: a leftover `.github/workflows/dependabot-auto-merge.yml` or `auto-merge-dependabot.yml` is reported (the repo is not red) and `--apply-fix` queues its deletion in the candidate PR, one file each (a deletion needs a local clone: run `--apply-fix` from the clone, because the API-only fallback warns and skips it, and `--dry-run` says so); Dependabot only opens PRs, and `pull_request_target` is restricted on public repos by default (see "Dependabot opens PRs, it does not merge them"); a GitHub API error reading the workflow FAILS |
| Workflow file extensions | yes | — | `.github/workflows/*` use `.yml` (not `.yaml`) |
| Branch cleanup workflows | yes | — | `cleanup-branch-on-merge.yml`, `cleanup-merged-branches.yml` |
| License / copyright / CODEOWNERS | yes | — | Top-level LICENSE with copyright notice; `.github/CODEOWNERS` with org owner |
| Agent review agents rule | yes* | — | `.agents/rules/pr-ship-and-review.md` + thin `.cursor/rules/*.mdc` shim + `.agents/skills/ship-and-review/SKILL.md` reference `wait-for-agent-review` and reply-before-resolve (*missing agents layout FAILS only `--new-repo` during #637 rollout / SUGGEST under `--strict-onboarding`; invalid agents body or invalid shim FAILS `--new-repo` / `--strict-onboarding`; legacy full-body `.mdc` with no `.agents/rules/<name>.md` SUGGEST migrate under `--strict-onboarding` / FAILS `--new-repo`; when the canonical agents rule exists but the `.mdc` is still a full body, the invalid-shim FAIL applies); a valid rule that lacks the repair-push note (a repair push leaves `--open` off while another layer is unfinished, repository-helpers#900) is a SUGGEST, and `--apply-fix` queues the refresh from the template |
| Pre-PR checks agents rule | yes* | — | `.agents/rules/pre-pr-checks.md` (+ Cursor shim): format before check + no truncated output; **consumer** repos must resolve `scripts/dev/` through the repository-helpers clone (`${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}`), not a bare repo-relative path (#579) (*same #637 dual-path severity as agent-review; bare-path FAILS `--new-repo` / `--strict-onboarding` (#575/#579); routine `--all` / `--suggest` emits SUGGEST and succeeds) |
| Git commit identity agents rule | yes* | — | `.agents/rules/git-commit-identity.md` (+ Cursor shim) forbids agent/machine co-authors; agents must verify commit signing (`commit.gpgsign` / `user.signingkey`, pinentry-mac / passphrase / per-machine keys / clearsign probe) and `~/.cursor/cli-config.json` attribution (*#637 dual-path severity) |
| No secret exposure agents rule | yes* | — | `.agents/rules/no-secret-exposure.md` (+ Cursor shim): never leak secrets into logs/transcripts/PRs/commits; allowlist or path-existence when inspecting config; rotate if leaked (*#637 dual-path + #575) |
| Remote timeouts and retries agents rule | yes* | — | `.agents/rules/remote-timeouts-retries.md` (+ Cursor shim): explicit timeouts on every remote call; bounded retries for transient failures only (*#637 dual-path severity) |
| GitHub API throttle rule | yes* | — | `.agents/rules/github-api-throttle.md` (+ Cursor shim): every `gh` call site (agent or first-party code) runs via `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}/scripts/gh-api"` or, inside first-party bash libraries, `github_api_exec_with_rate_limit_retry`; consumers carry a **breadcrumb + canonical URL**, not a copied body (*#637 dual-path; repository-helpers#608) |
| GitHub content formatting rule | yes* | — | `.agents/rules/github-content-formatting.md` (+ Cursor shim): agent-authored issue/PR bodies and comments require `--body-file` + `scripts/lint-github-markdown` for multi-paragraph content, and committed `.md` files use one line per paragraph / list item (`scripts/lint-github-markdown --repo-files`, repository-helpers#671); consumers carry a **breadcrumb + canonical URL**, not a copied body (*#637 dual-path; repository-helpers#657) |
| CodeRabbit skills rule | yes* | — | `.agents/rules/coderabbit-skills.md` (+ Cursor shim): the CodeRabbit CLI skills (`code-review`, `autofix`, `coderabbit-config`) are installed at user level with `coderabbit skills` (preview with `--agent`, apply the exact `--confirm <plan-hash>` only after the user approves), the review run caps of `scripts/dev/coderabbit-cli-review` stay in force and `--use-credits` is never passed; consumers carry a **breadcrumb + canonical URL**, not a copied skill body (*#637 dual-path, SUGGEST-during-rollout: a missing agents rule FAILS `--new-repo` only; a missing or invalid Cursor shim and an invalid agents rule FAIL `--new-repo` / `--strict-onboarding`; repository-helpers#860) |
| `.coderabbit.yaml` | yes | — | SUGGEST-only, never FAILs (a GitHub API error is a WARN, or a SUGGEST under `--suggest`): a repo without a root `.coderabbit.yaml` is nudged to add one; the `coderabbit-config` skill creates and validates it (repository-helpers#860) |
| Repo practices after config change | yes* | — | `.agents/rules/repo-practices-after-config-change.md` (+ Cursor shim) requires `github-repo-lint` after workflow/config edits; `pre-pr-checks` runs detect-first `repo-practices-lint` when the diff touches those paths (*#637 dual-path) |
| Session-start read guidance | yes* | — | `.agents/rules/read-agents-and-rules.md` (+ Cursor shim) requires reading `AGENTS.md` and `.agents/rules/` at the start of every new agent session (*#637 dual-path) |
| Agent bootstrap (agent-agnostic) | yes* | — | `AGENTS.md` at root + a session-startup line telling the agent to load `.agents/rules/*.md`; `CLAUDE.md` (an `@AGENTS.md` import, or a symlink to `AGENTS.md`) and `.github/copilot-instructions.md` shims so Claude Code / Copilot reach the same guidance, plus `.github/instructions/agents-rules.instructions.md` (`applyTo: '**'`) telling Copilot to read `.agents/rules/*.md`, because Copilot auto-loads `.github/instructions/` but not `.agents/rules/` (#681) (templates in `scripts/lib/repo-practices-agents/`) (*missing `AGENTS.md` / startup line / `CLAUDE.md` / copilot shim FAILS `--new-repo` / `--strict-onboarding` (#575/#579); the `.github/instructions` pointer uses the rollout ratchet: missing FAILS only `--new-repo`, invalid FAILS `--new-repo` / `--strict-onboarding`; routine `--all` / `--suggest` emits SUGGEST and succeeds); a present `CLAUDE.md` or `.github/copilot-instructions.md` that names `.cursor/rules` but never `.agents/rules` is stale: FAILS `--new-repo` / `--strict-onboarding`, SUGGESTs routine, `--apply-fix` re-syncs `CLAUDE.md` only when it is the bare `@AGENTS.md` import (a customized `CLAUDE.md` or the repo-specific Copilot file is only SUGGESTed); the missing-shim `--apply-fix` only creates absent or empty files and never overwrites a non-empty one; an `AGENTS.md` that does not name all of the review-loop commands (`merge-stack`, `reply-thread` or `reply-comment`, `pre-pr-checks`) gets a SUGGEST in `--suggest` with the snippet `scripts/lib/repo-practices-agents/agents-md-review-workflow-section.md`, never a FAIL and never an `--apply-fix` edit, because the file is the repo's own (repository-helpers#936) |
| Agent-bootstrap shims trackable | yes | — | `.gitignore` must not ignore `CLAUDE.md`, `.github/copilot-instructions.md` or `.github/instructions/agents-rules.instructions.md` (mirrors the `.cursor/rules/` guard) (#575) |
| Secret-audit intake ledger | yes | — | Host-local `~/scratch/repository-helpers/secret-audit-intake.json` (not a git file; nightly-maintained): no entry FAILS `--new-repo` / `--strict-onboarding` (#575); stale/invalid/corrupt FAILS `--new-repo` / `--strict-onboarding`; ledger absent (CI runner) SUGGEST-only; `GITHUB_REPO_LINT_INTAKE_ADVISORY=1` turns every FAIL here into a SUGGEST (shown with `--suggest`), and `scripts/dev/pre-pr-checks` sets it for its own audit runs because the ledger is host-local state kept on the enforcer host, not evidence about the diff (repository-helpers#874) (TruffleHog deep scan — see [docs/secret-audit-trufflehog.md](./docs/secret-audit-trufflehog.md)) |
| Stacking-tool marker + rule | yes* | — | `.github/stacking-tool` (`graphite`\|`gh-stack`) and `.agents/rules/stacking-tool.md` + thin Cursor shim (skill breadcrumbs under `.agents/skills/`; no copied skill bodies) (*#637 dual-path) A `graphite` marker on a repo whose `protect-main` has `required_signatures` always FAILS, as part of retiring Graphite org-wide, since its merge queue builds unsigned commits (repository-helpers#772) |
| Stacking docs consistency | yes | — | When marker is `gh-stack`, fail if `pr-ship-and-review.mdc` still has Graphite-only `gt create`/`gt submit`, or if root `GRAPHITE.md` remains; suggest (non-failing) if `AGENTS.md` still prescribes Graphite/`gt`/`merge-it` without `gh stack`. Graphite marker gets a soft suggest if docs are gh-stack-only. Skips this repo (dual SSOT). Cutover checklist: `.cursor/rules/stacking-tool.mdc` |
| UV Python CVE check | yes | — | `uv.lock` + `pyproject.toml` repos require canonical `.github/workflows/cve-check.yml` |
| UV + Release Please lock sync | yes | — | uv + `release-please.yml` repos require `release-please-config` `extra-files` bumping `uv.lock` via `@.name.value` jsonpath ([release-please#2561](https://github.com/googleapis/release-please/issues/2561)) |
| Python static CI job | yes | — | Python (`pyproject.toml` + ruff) repos run ruff check/format + typecheck in one `Python lint & format checks` job via `.github/ci/python-static`; no split `Ruff`/`Pyright`/`Mypy`/`Backend Lint` jobs in **any** `.github/workflows/*`; cutover aliases must gate on `needs.python-static.result == 'success'` (or share conclusion via `aliases:` / `steps.*.outcome`) — see `.cursor/rules/python-static-ci-job.mdc` |
| `.cursor/rules` / `.agents/rules` / `.agents/skills` gitignore | yes | — | `.gitignore` must not block `.cursor/rules/`, `.agents/rules/`, or `.agents/skills/` |
| Dependabot release age | yes | — | `cooldown` on every `dependabot.yml` updates entry (`release-age-defaults`) |
| pnpm release age | yes | — | `minimumReleaseAge` in `pnpm-workspace.yaml` when present |
| pnpm Corepack CI | yes | — | Exact `packageManager: pnpm@X.Y.Z` when lockfile exists; no `pnpm/action-setup` / `setup-node` `cache: pnpm`; use org composite `actions/setup-pnpm-corepack` (pin SHA on `main`; see section below) |
| Temp layout CI | yes | — | Workflows and `.github/ci` wrappers that run `uv`, `pnpm` or `pytest` go through `scripts/dev/with-tmp-layout` (temp files under `$TMPDIR/<project>/<branch>/<tool>`) and the workflow uses `actions/setup-tmp-layout@<full SHA on main>` (repository-helpers#832); FAILS every repo, existing ones included, now that every consumer has the layout (`rp_tmp_layout_enforce_existing`, set to 0 only to fall back to the rollout SUGGEST) |
| `ci-secret-scan` gitleaks pin | yes* | — | Warn when `scripts/lib/ci-secret-scan` pins gitleaks (`ci_secret_scan_version` / `ci_secret_scan_sha256`) behind the release-age-eligible version (*this repo only) |
| `ci-shellcheck` pin | yes* | — | Warn when `scripts/lib/ci-shellcheck` pins shellcheck (`ci_shellcheck_version` / `ci_shellcheck_sha256`) behind the release-age-eligible version (*this repo only) |
| GitHub-native security settings | yes* | — | Dependabot alerts, Dependabot security updates, secret scanning + push protection (free on public repos, GHAS-gated on private — advisory only there), private vulnerability reporting; `--apply-fix` toggles each via the GitHub API (*enforceable (public-repo-available) settings FAIL under `--new-repo` and `--strict-onboarding`; private-repo advisory-only settings (secret scanning, private vulnerability reporting when GHAS-gated) always SUGGEST, never FAIL; routine `--all` / `--suggest` SUGGESTs throughout — org-wide rollout complete, repository-helpers#588) |
| Actions hardening | yes* | — | `default_workflow_permissions: read` and `can_approve_pull_request_reviews: false` (`--apply-fix` sets both); `sha_pinning_required: true` when every third-party workflow `uses:` is already SHA-pinned and any `setup-pnpm-corepack` pins have nested third-party `uses:` SHA-pinned too (`--apply-fix` enables it under that gate — repository-helpers#640 / #646); `allowed_actions` is SUGGEST-only always (*workflow perms FAIL under `--new-repo` / `--strict-onboarding`; `sha_pinning_required` FAILs under those modes only when uses: (and nested composite pins) are already SHA-pinned, else SUGGEST; routine `--all` / `--suggest` SUGGESTs — repository-helpers#588) |
| Actions workflow `uses:` pinning | yes* | — | Third-party `uses:` refs pinned to a full commit SHA; a release/publish workflow (holds OIDC / write tokens) with a non-SHA pin is promoted past a generic suggestion (*generic non-SHA pins are SUGGEST always; release/publish workflow pins FAIL under `--new-repo` and `--strict-onboarding` — org-wide rollout complete, repository-helpers#588) |
| systemd unit hardening | yes | — | SUGGEST-only, never FAILs (suggestions print with `--suggest`; a GitHub API error is a WARN, never a silent skip): repos shipping `etc/systemd/*.service` templates are nudged to set `NoNewPrivileges=true` and to consider `ProtectSystem=` / `ProtectHome=` / `PrivateTmp=` / `RestrictAddressFamilies=` / `CapabilityBoundingSet=` (values are service-specific and are never auto-applied; repository-helpers#634). A unit that mails through setgid `sendmail(1)` is exempt (repository-helpers#765): `NoNewPrivileges=` and the seccomp-style directives (`RestrictAddressFamilies=`, `SystemCallFilter=`, `SystemCallArchitectures=`, ...) force `no_new_privs` in a user manager, the kernel then ignores the setgid bit and `sendmail` hangs. Mark such a unit with a `mails-via-sendmail` comment (any case, on its own comment line in the unit): that comment is the only thing that exempts a unit — nothing is inferred from `Exec*=` or `Environment=`, since the SMTP host usually comes from an `EnvironmentFile=` the audit cannot see |
| Deployment environment protection | yes* | — | Any environment a workflow deploys to must have a protection rule (required reviewer) or a `deployment_branch_policy` (*missing FAILS `--new-repo` and `--strict-onboarding`; SUGGESTs in routine `--all` / `--suggest` — org-wide rollout complete, repository-helpers#588) |
| Agent review properties | yes | — | Org custom properties `agent-reviewers` (multi-select: `coderabbit`, `copilot`, `bugbot`; unset means `copilot` first, `coderabbit` second) and `agent-review-enabled` (true/false; `false` turns agent review off) pick which agent reviewers are active per repo (`scripts/lib/agent-review-reviewers`, repository-helpers#716), and `agent-review-max-rounds` (single-select `0` to `5`; unset means 3, `0` means no cap) caps the review rounds before `wait-for-agent-review loop` accepts a PR with CI green and nothing unanswered (`scripts/lib/agent-review-max-rounds`, repository-helpers#861). Every property, default, override and failure mode is in [docs/custom-properties.md](docs/custom-properties.md). Undefined properties SUGGEST (`--apply-fix` defines all three org schemas); a malformed value (unknown reviewer, a non-boolean `agent-review-enabled`, or a round cap outside `0` to `5`) FAILS |
| Protection-mechanism consistency | yes | — | Advisory only: flags a genuine disagreement between classic `main` protection and the `protect-main` ruleset — this org runs both by design, so their coexistence is never itself flagged. `require_code_owner_reviews` is now enforced on both sides (repository-helpers#626), so this check is normally quiet (repository-helpers#588) |

**Plan limits (#889):** when GitHub answers a ruleset, classic `main` protection or merge-queue read with HTTP 403 "Upgrade to GitHub Pro or make this repository public" (a private repository on a plan without them), those checks (and the graphite/signatures check) print `SKIP: … unavailable on this plan (private repository without GitHub Pro)` in every mode, including `--new-repo` / `--strict-onboarding`, and do not set the exit status; the SKIP line stays visible under `--compact`. A 403 with any other message still FAILS. Checks the repository can satisfy itself (workflows, license, labels) are unaffected.

`--suggest` prints remediation lines; `--apply-fix` queues candidate workflow/cursor-rule PRs via the stacking backend selected by `.github/stacking-tool` (`gh-stack`; org default `gh-stack` when the marker is missing; a leftover `graphite` marker is refused) in the target repo clone.

Graphite is retired org-wide (repository-helpers#772), so stacking is `gh-stack` — see [`.agents/skills/gh-stack/SKILL.md`](.agents/skills/gh-stack/SKILL.md) and [`.cursor/rules/stacking-tool.mdc`](.cursor/rules/stacking-tool.mdc). Stacking is separate from merge enqueue (GitHub MQ).

### Stacking-tool marker cutover checklist

When flipping `.github/stacking-tool` (or landing an MQ / `gh-stack` cutover PR) in a **consumer** repo, also:

1. Update `AGENTS.md` stacking and merge guidance to match the marker: merge with `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>` from the feature worktree of the repository that owns the PR (it uses `gh stack merge --yes --squash` for a stacked PR and the merge queue or auto-merge otherwise), only after the user explicitly confirms — not `merge-it`, not a hand-run `gh pr merge` or `gh stack merge`.
2. Once the default branch's `.github/stacking-tool` reads `gh-stack` (`--apply-fix` reads the marker from GitHub), replace the whole `.agents/rules/pr-ship-and-review.md` with `${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}/scripts/github-repo-lint --repo OWNER/NAME --apply-fix`, which writes the gh-stack-only canonical template. Do not copy the raw template by hand (`${REPOSITORY_HELPERS_DIR}/scripts/lib/repo-practices-agents/rules/pr-ship-and-review.md`, https://github.com/the-hcma/repository-helpers/blob/main/scripts/lib/repo-practices-agents/rules/pr-ship-and-review.md): an older copy may still carry `gt` snippets, and a Graphite-only `gt create` / `gt submit` snippet must never stay when the marker is `gh-stack`. Keep a thin `.cursor/rules/pr-ship-and-review.mdc` shim.
3. Delete root `GRAPHITE.md` when switching to `gh-stack` (canonical skills live here).
4. Keep `.agents/rules/stacking-tool.md` (+ Cursor shim) aligned with `${REPOSITORY_HELPERS_DIR}/scripts/lib/repo-practices-agents/rules/stacking-tool.md` (same blob URL under `repository-helpers` `main`).
5. Run `scripts/github-repo-lint --repo OWNER/NAME --suggest --strict-onboarding` and clear stacking-docs consistency findings (`--apply-fix` can rewrite pr-ship; AGENTS / `GRAPHITE.md` are usually human-driven).

### Lexicographic code organization (org Cursor rule)

Canonical rule: [`.agents/rules/lexicographic-code-organization.md`](.agents/rules/lexicographic-code-organization.md) (public block then private `_` block; ASCII sort within each; sorted closed-set literals such as `frozenset` / enum members).

Consumer repos should **copy** that file into their `.agents/rules/` (plus a thin `.cursor/rules/*.mdc` shim) or symlink from a local `repository-helpers` clone. Ensure `.gitignore` does not ignore `.agents/rules/` or `.cursor/rules/` (same policy as other org agent rules). Prefer `github-repo-lint --apply-fix` (uses `scripts/lib/repo-practices-agents/rules/` + `scripts/lib/repo-practices-cursor/` shims) or copy those templates.

### `protect-main` ruleset (required)

Any repo with **GitHub merge queue** (`merge_queue` rule), **`release-please.yml`**, or **strict onboarding** must use the ruleset **`protect-main`** on `refs/heads/main`. Classic branch protection alone is **not** sufficient — the checker requires the ruleset. Org default enqueue is GitHub native merge queue (not Graphite MQ).

| Ruleset rule | Purpose |
| --- | --- |
| `deletion` | Block branch deletion |
| `non_fast_forward` | Block force-push |
| `required_signatures` | Reject any push or merge carrying an unverified commit (server-side; closes the direct-to-`main` bootstrap hole — repository-helpers#609) |
| `pull_request` with `allowed_merge_methods: ["squash"]` and `require_code_owner_review: true` | Squash-only merges (Release Please + merge queue); CODEOWNER review enforced by the ruleset too, matching classic protection (repository-helpers#626) |
| `merge_queue` with `merge_method: SQUASH` | Native GitHub merge queue (org default); `check_response_timeout_minutes: 15` |

**Bypass actor:** the `OrganizationAdmin` role (written as `actor_id` **1**; GitHub's ruleset GET normalises it back to `null`, so the checker matches on `actor_type` + `bypass_mode`) with **`bypass_mode: pull_request`**. This mirrors the classic-protection owner review bypass so the org owner can still land a PR past `require_code_owner_review`. `bypass_mode` **must** be `pull_request`, not `always` — an `always` org-admin actor would also bypass `required_signatures` on a direct push to `main`, re-opening the repository-helpers#609 hole; the checker treats `always` as *not* a valid bypass (FAIL) and `--apply-fix` rewrites it to `pull_request`. `require_code_owner_review` without a `pull_request`-mode `OrganizationAdmin` bypass is **always a FAIL** — CODEOWNERS is a catch-all in every org repo and GitHub forbids self-approval, so that state locks `main`.

GitHub rejects the Dependabot app as a ruleset bypass actor (`Actor integration must be part of the ruleset source or owner organization`), so **Dependabot PRs are subject to `require_code_owner_review` like any other PR** — dep-updater usually lands the equivalent bump first; otherwise the owner reviews/merges the Dependabot PR. (Classic protection's `bypass_pull_request_allowances` still lists Dependabot; the ruleset is the binding constraint.)

Graphite App bypass (`actor_id` **158384**) is **not** required for the org GitHub MQ profile. Leftover Graphite Integration bypass actors may be removed via `--apply-fix`.

`required_signatures` needs every human contributor to have verified commit signing configured (`.cursor/rules/git-commit-identity.mdc` covers setup). GitHub signs the merge-queue / squash commits itself, so the queue keeps working. `--apply-fix` adds `required_signatures`, `require_code_owner_review`, and the bypass actors to an existing ruleset.

Classic branch protection on **`main`** is also required (org standard). It complements the ruleset — reviews and CI — while **`protect-main`** enforces squash-only merges and GitHub `merge_queue`.

| Classic setting | GitHub MQ (org default) |
| --- | --- |
| Required reviews | CODEOWNERS, dismiss stale; **0** approvals |
| Bypass (reviews) | org owner (+ dependabot when present) |
| Push restrictions | **none** (GitHub MQ lands merges) |
| Required status checks | All `ci.yml` job contexts except `guard`, `changed-files`, `secret-scan`, `workflow-lint` |
| Strict | `true` |
| Force-push / delete | disabled |
| `enforce_admins` | `false` (warn if enabled) |

Create or repair ruleset + classic settings with `scripts/github-repo-lint --repo OWNER/NAME --apply-fix`. Run it from the target repository clone when you want candidate fixes committed from a scratch worktree (`.worktrees/repo-practices-candidate-fixes-wt`); every queued file for a repo lands on one branch (`repo-practices/candidate-fixes`) as one PR per run, and the worktree and local branch are removed when the run ends. Without a clone the same single PR is built through the Contents API. Add `--dry-run` to preview: every settings write and every candidate file is logged as `[dry-run] …` and nothing is changed (repository-helpers#755).

### Org default: GitHub merge queue

**Org default** is **GitHub’s native merge queue** (not Graphite MQ):

- `protect-main` includes a `merge_queue` rule (`SQUASH`)
- `ci.yml` triggers on `pull_request` and `merge_group`, with no `push` trigger (#931)
- Merge with `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>` once the user explicitly confirms: it picks `gh stack merge --yes --squash` (a PR in a gh stack cannot use auto-merge), the merge queue, or auto-merge for the repository's setup
- Do **not** use the `merge-it` label to land PRs — leftover labels are harmless noise and are ignored by dep-updater

Disable org repos in [Graphite merge queue settings](https://app.graphite.com/settings/merge-queue) so Graphite does not also try to land PRs. Graphite **stacking** (`gt`) is retired, and a leftover `graphite` marker in `.github/stacking-tool` is refused by the tooling and flagged by the audit.

### Dependabot opens PRs, it does not merge them

Dependabot is the catch-all that opens dependency PRs; merging one is dep-updater's job or the owner's, never a workflow's. The org therefore carries no Dependabot auto-merge workflow (it used to enable `gh pr merge --auto --squash` from a `pull_request_target` trigger).

Why: GitHub now blocks `pull_request_target` by default on public repositories that have no Actions event policy ([default policy for `pull_request_target`](https://docs.github.com/en/actions/reference/security/securely-using-pull_request_target#default-policy-for-pull_request_target), with enforcement scheduled for 2 December 2026), and the run then fails at startup with "GitHub restricts `pull_request_target` on public repositories by default" and no jobs, which emailed a failure for every PR opened in those repos.

The event is restricted because it runs the base repository's workflow with secrets and a write token on a PR anyone can open, the setup behind "pwn request" attacks ([Securely using `pull_request_target`](https://docs.github.com/en/actions/reference/security/securely-using-pull_request_target)). Allowing it again would take an org Actions policy ([Actions policies REST API](https://docs.github.com/en/rest/actions/policies)) that has to be kept in step with every workflow, to enable an auto-merge that `require_code_owner_review` already stops from landing without the owner. The alternative, a plain `pull_request` trigger, cannot work: Dependabot-triggered runs get a read-only token.

`github-repo-lint` therefore SUGGESTs removing a leftover `dependabot-auto-merge.yml` / `auto-merge-dependabot.yml` and `--apply-fix` queues its deletion in the candidate PR.

### Branch hygiene

| Workflow | Purpose |
| --- | --- |
| `cleanup-branch-on-merge.yml` | Delete the PR head branch when a PR merges |
| `cleanup-merged-branches.yml` | Daily sweep (+ `workflow_dispatch`) for merged and stale branches |

### CVE check workflow (uv Python)

Repos identified as uv Python projects (presence of `uv.lock` + `pyproject.toml` at the repo root) must include `.github/workflows/cve-check.yml`, a scheduled daily `pip-audit` run that classifies JSON output (CVE vs transient failure), retries only transient tool errors, and opens or updates a `security/cve` issue when vulnerabilities are found. The job succeeds when CVEs are found **and** issue notification succeeds; it fails if pip-audit reports CVEs but `gh issue` create/comment fails (so silent notification loss does not occur).

### GitHub Actions pin policy

One policy for the `uses:` steps of this repository, checked by `tests/actions-pin-policy.test`:

- A first-party `actions/*` action is pinned to a full release tag (`actions/checkout@v7.0.1`, never a floating `@v7`): `dep-updater` bumps tag pins and any SHA pin that carries a bare `# vX.Y.Z` comment (a SHA pin without one is never touched), and this repository has no `dependabot.yml` as a backstop, so first-party actions stay on the tag form a bump can always read.
- Every other third-party action is pinned to a full commit SHA, with the release tag in a trailing comment (`# v6.1.0`).
- Every `uses:` inside a composite action of this repository (`actions/*/action.yml`) is a full commit SHA, first-party ones included, because a consumer evaluates nested steps against its own `sha_pinning_required` setting (see the pnpm section below).
- A local `./path` reference needs no pin.

The review tools do not know this policy by default: the CodeRabbit CLI flagged a first-party tag pin as a major finding in #877. Answer such a finding with a logged `--decline` (above) that cites this section.

### pnpm / Corepack CI

Repos with `pnpm-lock.yaml` (root or `web/`) must:

1. Set an exact `"packageManager": "pnpm@X.Y.Z"` in the matching `package.json` (Corepack / CI SSOT). For nested apps (e.g. domesti-bot), put it in `web/package.json` and pass `working-directory: web` to the action.
2. Install pnpm in GitHub Actions via the org composite action [`actions/setup-pnpm-corepack`](actions/setup-pnpm-corepack/README.md) **after** `actions/setup-node`. Do **not** use `pnpm/action-setup` (especially not `version: latest` — floating tags have broken CI; see [pnpm/action-setup#276](https://github.com/pnpm/action-setup/issues/276)).
3. Do **not** set `cache: 'pnpm'` on `setup-node` — the composite action owns store-path discovery and `actions/cache`.

**Pin policy:** pin with a **full commit SHA that is on `main`** (a merge commit of this repo), not a PR branch tip or other unmerged SHA. Example (current `main` tip as of the merge of [#646](https://github.com/the-hcma/repository-helpers/pull/646)):

`999844287d1b2684baa91c3e8a5b62eda9f4915e`

Pin by SHA for supply-chain integrity (repository-helpers is public; treat this as an org composite action, not a “private action”). Dependabot does not always bump composite action SHAs automatically — plan periodic pin updates when the helper changes.

**Nested `uses:` in composites (coding agents):** GitHub evaluates nested steps (e.g. `actions/cache` inside `setup-pnpm-corepack`) against the **consumer** repo’s `sha_pinning_required` setting. Tag pins like `@v6.1.0` inside the composite fail CI even when the consumer workflow only references this action by SHA. Always SHA-pin nested third-party `uses:` in `actions/*/action.yml`, and after fixing them bump every consumer’s `setup-pnpm-corepack@…` pin to the new `main` merge commit. Failure text looks like `The action actions/cache@… is not allowed … must be pinned to a full-length commit SHA`.

**Path-filter gotcha:** CI path filters / “deps changed” gates that only watch `package.json` and `pnpm-lock.yaml` will **skip** pnpm install/check jobs on workflow-only adoption PRs (seen on [fpdf#464](https://github.com/the-hcma/fpdf/pull/464)). When adopting the helper, include `.github/workflows/**` (or your equivalent workflow paths) in those gates so the adoption PR actually runs install and check.

Canonical snippets (keep `pnpm install` in the same directory as the action input):

Root app:

```yaml
- uses: actions/checkout@v7.0.1
- uses: actions/setup-node@v6.4.0
  with:
    node-version: '24'
- uses: the-hcma/repository-helpers/actions/setup-pnpm-corepack@999844287d1b2684baa91c3e8a5b62eda9f4915e
- run: pnpm install --frozen-lockfile
```

Nested app (`packageManager` under `web/`):

```yaml
- uses: actions/checkout@v7.0.1
- uses: actions/setup-node@v6.4.0
  with:
    node-version: '24'
- uses: the-hcma/repository-helpers/actions/setup-pnpm-corepack@999844287d1b2684baa91c3e8a5b62eda9f4915e
  with:
    working-directory: web
- run: pnpm install --frozen-lockfile
  working-directory: web
```

See [`actions/setup-pnpm-corepack/README.md`](actions/setup-pnpm-corepack/README.md) for inputs, caching, and consumer checklist.

### Merge settings and GitHub merge queue

With no `--repo`, the script audits the **current git repository** when run inside a clone (from `origin`). Outside a clone, discovery includes repositories that have `release-please.yml`, GitHub `merge_queue`, or a leftover **`merge-it`** label (use `--all` to scan every org repo).

```bash
scripts/check-merge-settings                      # current repo in a clone; else discover
scripts/check-merge-settings --repo OWNER/NAME
scripts/check-merge-settings --apply-fix          # patch Release Please squash settings only
```

### Release Please

Repositories with `/.github/workflows/release-please.yml` must use **squash merge only** on `main`. Merge commits duplicate changelog lines in release PRs (branch tip plus merge-commit body repeats the same conventional message). See [release-please#2476](https://github.com/googleapis/release-please/issues/2476).

| Setting | Value |
| --- | --- |
| Merge commits | disabled |
| Rebase merge | disabled |
| Squash merge | enabled |
| Squash commit message | `BLANK` (PR title only) |
| Squash commit title | `PR_TITLE` |
| Ruleset `protect-main` | `allowed_merge_methods`: `["squash"]` only |

### GitHub merge queue

Org default is GitHub’s native merge queue. The checker validates `protect-main` `merge_queue` (`SQUASH`) and `ci.yml` `merge_group`.

| Check | Org repos (GitHub MQ) |
| --- | --- |
| `protect-main` `merge_queue` (`SQUASH`) | required |
| Graphite App bypass on `protect-main` | not required (remove leftover bypass via `--apply-fix`) |
| `ci.yml` `merge_group` trigger | required |
| Classic `main` protection (org standard) | required (no Graphite-only push restrictions) |
| Label `merge-it` / `merge-mq` | leftover only — harmless; do not use to land PRs |

**Manual:** disable org repos in [Graphite merge queue settings](https://app.graphite.com/settings/merge-queue) so Graphite does not also try to land PRs. Stacking is `gh-stack` only — selected by `.github/stacking-tool`; the audit flags a leftover `graphite` marker.

---

## Starting New Work

Before creating any branch or writing any code, run the session initialization script from the repository root:

```bash
scripts/dev/start-development
```

This script:
- Prunes stale worktrees and merged branches
- Fetches the latest `main` (`git fetch --prune origin`)
- Creates a new worktree under `.worktrees/` (or resumes an existing one with `--resume`)

Do **not** manually create worktrees or run `git fetch` / `gh stack sync` separately — `start-development` is the single entry point for all new work.

After `start-development` finishes, **`cd` into the stack worktree** (`.worktrees/<stack-name>-wt`) before any other work. Do not stay in the primary clone.

### Main worktree is off-limits (agents)

The **primary clone** (repo root — first entry in `git worktree list`, usually on branch `main`) is the **main worktree**. Treat it as **read-only** unless the user explicitly authorizes touching it in the current conversation.

**Never on the main worktree** (without explicit user authorization):

- Edit, create, or delete source files, config, or lockfiles
- Run dependency installs, tests, builds, or formatters
- Run `dep-updater` with `--dir` pointing at the primary clone (it may fast-forward `main` and mutate git state)
- Run `gh stack init`, `gh stack add`, `gh stack submit`, `gh stack sync`, `gh stack rebase`, or other stack/git write operations
- Leave uncommitted changes, stray branches, or detached HEAD state

**Always** do implementation, investigation that mutates state, and validation in a **stack worktree** under `.worktrees/<stack-name>-wt`. Pass that path to tools (`--dir`, `cd`, etc.).

`start-development` may update the main worktree for environment sync only; that is not permission to work there. If you need to inspect `main` without changing it, use read-only commands (`git log`, `git show`, `gh pr view`) or a **detached temporary worktree** — not the primary clone.

When `start-development` is invoked by an AI agent, it must be run **non-interactively** (never prompting):

```bash
scripts/dev/start-development --worktree <stack-name> --no-interactive
```

Use `--refresh` to pull the latest `main` and ensure the service is running without opening a new worktree:

```bash
scripts/dev/start-development --refresh
```

## Worktree-aware Scripts

`setup-service` and `scripts/on-deploy` are **worktree-aware**: unit templates in `etc/systemd/`, `@@REPO_DIR@@` substitution in the generated unit file, and the `on-deploy` hook itself are resolved from whichever worktree the script is invoked from. Calling `setup-service` from a feature worktree therefore deploys that worktree's code — this is the primary mechanism for testing feature branches locally.

**Opt-out:** a repo that manages its own systemd deployment convention (its own placeholder set, system-scope units, a host-guard library, etc.) opts out of this generic adoption by shipping an executable `scripts/setup-service` whose content differs from this repo's generic helper (`cmp -s`; a byte-identical copy is not an opt-out) — `discover_unit_basenames` treats that as self-documenting signal and skips adoption entirely, even if the repo also has `etc/systemd/*.service` files for its own convention. See [docs/SYSTEMD.md](docs/SYSTEMD.md#opting-out-repos-with-their-own-systemd-convention).

- **`DEPLOYED_COMMIT`:** `setup-service` injects `Environment=DEPLOYED_COMMIT=<HEAD>` into the generated systemd unit (no template change required). The running commit is read from the service process environment, not `git HEAD` at the process cwd. If `DEPLOYED_COMMIT` is missing on the running process, missing from the installed unit, or differs from the current checkout, treat the deploy as stale: run `on-deploy` and restart conservatively.
- **Service name** is derived from the git remote URL (not the directory name), so it is stable across all worktrees.
- **`on-deploy`** must use `BASH_SOURCE[0]` to locate itself and must `cd` into its own directory's parent — never hardcode absolute paths or assume a fixed working directory.
- **`.env` and SQLite database for feature worktrees**: services that use SQLite in development must handle two concerns when `on-deploy` runs from a feature worktree:
  1. **Copy the primary `.env`** so that all accumulated settings (extra `ALLOWED_HOSTS` entries, `SECRET_KEY`, etc.) carry over without needing to be re-entered.
  2. **Set `DATABASE_URL`** pointing at the primary worktree's `db.sqlite3` so all worktrees share the same live data.
  
  Detect worktree status before any `.env` work, copy if needed, then handle `DATABASE_URL`. Example pattern:
  ```bash
  primary_dir="$(git -C "$repo_dir" worktree list --porcelain | awk 'NR==1{print $2}')"
  env_file="$repo_dir/.env"
  primary_env="$primary_dir/.env"
  if [[ "$repo_dir" != "$primary_dir" ]] && [[ -f "$primary_env" ]]; then
      cp "$primary_env" "$env_file"
      echo "  Copied .env from primary worktree (settings carry over)."
  fi
  # ... normal .env setup (will see existing settings and skip updates) ...
  if [[ "$repo_dir" != "$primary_dir" ]]; then
      db_url="sqlite:///${primary_dir}/db.sqlite3"
      if ! grep -q '^DATABASE_URL=' "$env_file"; then
          echo "DATABASE_URL=${db_url}" >> "$env_file"
      elif ! grep -qF "DATABASE_URL=${db_url}" "$env_file"; then
          sed -i "s|^DATABASE_URL=.*|DATABASE_URL=${db_url}|" "$env_file"
      fi
      echo "  Using database from main worktree: ${primary_dir}/db.sqlite3"
  fi
  ```

## on-deploy hooks

Service repositories install via `scripts/setup-service` and optionally implement `scripts/on-deploy`. Shared dependency logic lives in **`scripts/lib/on-deploy-deps`** — do not copy staleness checks into each repo.

### Exit codes (required)

| Code | Meaning |
|------|---------|
| `0` | Steps ran; unit must restart |
| `1` | No change; restart optional |
| `2+` | Error; abort deploy |

### Required behaviour

1. Resolve `repo_dir` from `BASH_SOURCE[0]`; never assume `$PWD`.
2. Load the library via `on-deploy-deps-bootstrap` (see `docs/on-deploy-deps-load.snippet` — path-resolve and `source` the bootstrap file, then `on_deploy_deps_load_library "$repo_dir"`).
3. **Skip decision:** if caching “already deployed at commit X”, also call `on_deploy_deps_python_env_stale "$repo_dir"` and, when applicable, `on_deploy_deps_pnpm_modules_stale "$repo_dir" [subdir]`. Do not skip when either returns stale (exit status `0`).
4. **Bootstrap:** `on_deploy_deps_bootstrap_python_venv "$repo_dir"` before `uv run` when the service uses uv.
5. **Full deploy path:** `on_deploy_deps_sync_python_frozen "$repo_dir"`; `on_deploy_deps_install_pnpm_frozen "$repo_dir" [subdir]` before `pnpm run build`; then repo-specific migrations, bundles, and smoke imports.
6. Do not invoke bare `python3` for utility work before the venv exists (consuming services may document an exception after `uv sync` in their own AGENTS.md).

### Library resolution order

1. `$REPOSITORY_HELPERS_DIR/scripts/lib/on-deploy-deps`
2. `$repo_dir/../repository-helpers/scripts/lib/on-deploy-deps`
3. `$HOME/work/ai/repository-helpers/scripts/lib/on-deploy-deps`

---

## Commits, Stacking & Pull Requests

> Graphite is retired (repository-helpers#772). For stacking (`gh-stack`), see [`.agents/skills/gh-stack/SKILL.md`](.agents/skills/gh-stack/SKILL.md) and [`.cursor/rules/stacking-tool.mdc`](.cursor/rules/stacking-tool.mdc).

- Stacking backend is selected by `.github/stacking-tool` (`gh-stack`; a leftover `graphite` marker is refused). Prefer **`scripts/dev/submit-stack`** (dispatches via `scripts/lib/stacking-tool`).
- Never work directly on `main`. Create stack layers with `gh stack init` / `gh stack add <branch>`.
- Keep each branch in the stack focused on exactly one logical change. Stacks should map 1-to-1 with milestones or sub-tasks from [dep-updater.plan.md](./dep-updater.plan.md).
- Sync via `scripts/dev/start-development` (marker-aware). Use `gh stack sync` / `gh stack rebase` as needed.
- **Before opening/submitting a PR**, run **`scripts/dev/pre-pr-checks`** from your feature worktree (or use **`scripts/dev/submit-stack`**). Do not submit without passing pre-pr-checks first.
- **Apply formatters before the gate** when planned jobs include format checks: `uv run ruff format .` / `cargo fmt --all`, then `scripts/dev/pre-pr-checks` (or `scripts/dev/pre-pr-checks --fix` / `PRE_PR_CHECKS_FORMAT=apply`). Commit format-only diffs before submit. Do **not** pipe pre-pr-checks to `tail`/`head`; require exit 0 and `==> pre-pr-checks passed`. `pytest` / `ruff check` alone is not a pre-PR pass.
- `pre-pr-checks` **detects the project type first** (filesystem markers only), then requires tools and runs **only planned jobs** in parallel:
  - **Shell**: helpers-style (`scripts/dev/pre-pr-checks`) → CI globs + `bash -n` / `shellcheck -S info`; or consumer `.github/ci/shellcheck` wrapper when present. Not every repo with a `scripts/` tree.
  - **Workflows**: `actionlint` when helpers-style or when workflows already invoke actionlint
  - **Bash tests**: `tests/*.test` when present (sequential, isolated TMPDIR)
  - **Python** (`pyproject.toml`): prefer `.github/ci/python-static`; else `uv run` ruff check/format + pyright
  - **Hermetic pytest**: when `.github/ci/pytest-hermetic` is present (same offline subset CI uses; not live Graph tests) — planned as `pytest-hermetic`
  - **TypeScript**: `web/package.json` → pnpm install + typecheck/build; else root pnpm (only when no `web/`) → `pnpm run check` (or typecheck/lint). Both layouts: web wins; root is not also planned.
  - **Rust** (`Cargo.toml`): `cargo fmt --all -- --check` and `cargo clippy --all-targets -- -D warnings`
  - **Secret scan**: when `.github/ci/secret-scan` or `scripts/dev/secret-scan` is present — runs canonical gitleaks (`scripts/lib/ci-secret-scan`) before submit (branch-vs-`main` range when possible). CI `secret-scan` remains post-push triage; this is the submit-path gate (see also deep/org scan #509 — TruffleHog via `scripts/secret-audit` / [docs/secret-audit-trufflehog.md](./docs/secret-audit-trufflehog.md)). Skip with `PRE_PR_CHECKS_SKIP=secret-scan`. Manual: `scripts/dev/secret-scan`.
  - **Desloppify** (`desloppify`): when `.github/ci/desloppify` is present — runs the canonical diff-scoped quality gate (`scripts/lib/ci-desloppify`) against the merge-base with `main`; an explicit `DESLOPPIFY_BASE` / `DESLOPPIFY_HEAD` is honored. Skip with `PRE_PR_CHECKS_SKIP=desloppify`. Manual: `scripts/dev/desloppify`.
  - **Verified commits**: when the branch has commits ahead of `main`/`origin/main` — `git verify-commit` locally, plus GitHub `verification.verified` when an upstream exists (bot authors skipped). Skip with `PRE_PR_CHECKS_SKIP=verified-commits`.
  - **Markdown wrap**: when the branch changes `*.md` files — flags hard line breaks inside paragraphs, list items and blockquotes (`scripts/lint-github-markdown --repo-files`; see `.agents/rules/github-content-formatting.md`). `--fix` unwraps them. Skip with `PRE_PR_CHECKS_SKIP=markdown-wrap`.
  - **CodeRabbit CLI** (`coderabbit-cli`): when the CodeRabbit CLI (`coderabbit` / `cr`) is installed on the host — reviews the committed branch diff before the push through `scripts/dev/coderabbit-cli-review`, on the CLI's own allowance (not the PR-review allowance). Findings fail the job: address them, commit, and re-run, or record a logged decline with `scripts/dev/coderabbit-cli-review --decline "<reason>"` (`NOTE: CODERABBIT_CLI_DECLINED`; it spends no allowance and is replayed on the head). A missing CLI, sign-in, allowance or run cap is a `SKIPPED:` notice, never a failure, and so is a service that cannot be reached (a connection error such as `WebSocket closed` is retried once, `CODERABBIT_CLI_RETRY_DELAY` seconds apart, and then skipped with nothing recorded, so the next run reviews the head); each head is reviewed once, at most 2 heads per branch, and `--use-credits` is never passed. It complements the PR review and `pre-pr-checks`, it does not replace them (#730). Skip with `PRE_PR_CHECKS_SKIP=coderabbit-cli`.
  - **Different-model review** (`model-review`): when a reviewer command is available (`MODEL_REVIEW_CMD`, else `claude`) — sends the committed changes since the last reviewed head to a reviewer model that differs from the author (`MODEL_REVIEW_AUTHOR_MODEL`, else `ANTHROPIC_MODEL`; a same-model reviewer is refused with a `SKIPPED:` line) through `scripts/dev/model-review` (#761). The default `claude --print` command pins `--settings {"availableModels":["<reviewer>"]}` (a restrictive `availableModels` in the user's Claude settings otherwise makes claude silently answer from its default model: the author's own on a native login, an id a LiteLLM gateway refuses behind one; the pin cannot override an organization-managed list, and other lists merge, so the check below is what catches a substitution) and reads claude's JSON result to confirm which model answered: every model in `modelUsage` must be the expected one (`MODEL_REVIEW_ANSWER_MODEL`, else the requested model, matched on id boundaries, where a version-specific id is not satisfied by a more specific version and an alias author such as `opus` also counts as the id `ANTHROPIC_DEFAULT_OPUS_MODEL` maps it to; set it when `opus` maps to a gateway id without "opus" or a session lists a helper model), otherwise `ERROR: MODEL_REVIEW_MODEL_MISMATCH`, and a listed author model is `ERROR: MODEL_REVIEW_SAME_MODEL`. An unverifiable result, a mismatch and a same-model answer record nothing, so each fails every run until the environment is fixed; behind a gateway the `opus` alias also needs `ANTHROPIC_DEFAULT_OPUS_MODEL` set to the gateway's id. A custom `MODEL_REVIEW_CMD` is trusted as it is. Findings fail the job (`ERROR: MODEL_REVIEW_FINDINGS count=N head=...`): fix and commit, or record a logged decline with `scripts/dev/model-review --decline "<reason>"` (`NOTE: MODEL_REVIEW_DECLINED`). Each head is reviewed once, at most 8 heads per branch; a missing reviewer, the run cap or no commits ahead is a `SKIPPED:` notice. Skip with `PRE_PR_CHECKS_SKIP=model-review`.
  - **Org-wide audit reuse**: the `repo-practices-lint` org-wide audit records a passing run under `PRE_PR_CHECKS_CACHE_DIR` (default `~/scratch/repository-helpers`) keyed by a hash of the audit's own inputs: the audit script, the libraries it loads that decide its verdicts (`stacking-tool`, `agent-review-max-rounds`, the secret-scan and shellcheck policies, `secret-audit`, `github-repo-slug`, `run-context`, `github-api-rate-limit` and the others under `audit_paths` in `prec_org_lint_fingerprint`) and the org-wide templates at `HEAD`, plus uncommitted edits and untracked files under those paths (and the helpers clone's when the audit runs from another one). The key makes no API call, and the org's default-branch SHAs are not part of it, because they moved on every consumer merge and made even an unchanged rerun miss the cache (#944). A later run with the same key inside `PRE_PR_CHECKS_ORG_LINT_CACHE_TTL` seconds (default 21600; `0` always audits; anything else non-numeric is an error) prints `==> skipped org-wide audit` instead of auditing every repository again, so parallel worktrees stop spending the shared API budget twice (#824). No consumer repository setting or content is part of the key, whether it changed with a push to that repository's default branch or without one, so the TTL is the only bound on how long a consumer that stops complying goes unnoticed (it is noticed on the next run after the TTL, or at once with `PRE_PR_CHECKS_ORG_LINT_CACHE_TTL=0`). An unreadable key or a failing audit never records or skips. Only one org-wide audit runs per host at a time (an exclusive `flock` on `org-lint.<org>.lock` in the same directory, dropped by the kernel when the holder dies): a second run prints one `NOTE: ORG_AUDIT_WAIT org=... lock=... timeout=...s` line, waits up to `PRE_PR_CHECKS_ORG_LINT_LOCK_WAIT` seconds (default 3600; a non-positive-integer value is an error, exit 2), then re-reads the cache so it normally reuses the pass it waited for; when the wait runs out it prints one `ERROR: WAIT_TIMEOUT what=org-audit-lock ...` line and fails instead of auditing alongside the other run. A host without `flock` runs unguarded. Both audit runs (org-wide and per-repo) set `GITHUB_REPO_LINT_INTAKE_ADVISORY=1` and print one `NOTE: SECRET_AUDIT_INTAKE_ADVISORY` line, so a missing, stale or unreadable secret-audit intake ledger entry (host-local state of the enforcer host) does not fail the gate on a developer host; it is a suggestion, visible with `--suggest` (#874).
  - Escape hatch: `PRE_PR_CHECKS_SKIP=job1,job2` (documented; no silent skip). Do **not** bypass a failing run with ad-hoc substitutes.
  - Low-memory hosts: `PRE_PR_CHECKS_JOBS=<n>` caps how many planned jobs run at once and `PRE_PR_CHECKS_TEST_JOBS=<n>` caps the test files run in parallel; the whole gate still runs, only later. Use these instead of skipping the `tests` job (an invalid value is an error).
  - Also verifies the **primary worktree** is unchanged when checks finish.
  - Each job is reported (`==> passed:` / `==> FAILED:` with its log) as it finishes, not after the slowest one, and a TERM or INT (the signal `timeout` sends) prints `==> interrupted by TERM; still running: <jobs>` before exiting 143 / 130, so a run cut short by a timeout shows which job was still running (#793).
- Before submitting a PR, ensure it has a useful description (at minimum: **Summary** + **Test plan**).
- PRs must be **published (not draft)** so reviewers see them normally. Prefer `scripts/dev/submit-stack` for non-interactive submit (implies `--publish`; pass `--no-open` on a repair push while another layer of the stack is an unfinished draft).
- To merge a PR in **any org repo**, run **`"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>`** (the main checkout's script, also in this repository, so a PR that edits it does not decide how it is judged; see [docs/signed-commits.md](docs/signed-commits.md)) from the feature worktree of the repository that owns the PR, and only after the user explicitly confirms the merge. It picks the right command for the repository's merge setup (`gh stack merge --yes --squash` for a PR in a gh stack, because GitHub refuses auto-merge there with `Auto-merge is not supported for stacked pull requests`; `gh pr merge --auto` when the base branch has a merge queue; `gh pr merge --auto --squash` when only auto-merge is allowed), shows its output and confirms the enqueue. For a PR in a gh stack, pass the top PR's number and run it from that stack's worktree: it refuses a lower layer, and it lands the top PR and every open PR below it, so name those PRs and get confirmation for the whole stack first. Do **not** call `gh pr merge` or `gh stack merge` by hand, do **not** add the `merge-it` label, and do **not** pipe the command through `tail` or `head`: read its exit status and output, and confirm `autoMergeRequest` or the merge queue entry before waiting for a merge. `dep-updater` batch runs (`--batch`, including daily `--batch --all`) enqueue through the same GitHub merge path after CI passes (`--merge-via gh` / `merge-queue` both mean `--auto --squash`; leftover `merge-it` is ignored). Refresh that checkout first, from inside it (`(cd "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" && scripts/dev/start-development --refresh) && git -C "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" fetch origin main && git -C "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" diff --quiet FETCH_HEAD -- scripts`): the last command fails if that checkout's scripts are not those of `main`, and a stale copy merges without the current signature check. The subshell keeps you in the PR's worktree.
- Follow **Conventional Commits**: `feat:`, `fix:`, `chore:`, `docs:`, `test:`, `refactor:`.
- Each commit must pass all CI checks (see below) before being pushed.
- Never merge a PR until **all checks have run and are green** (no skipped required checks).
- Keep commits focused. One logical change per commit.
- PR descriptions must reference the relevant milestone from [dep-updater.plan.md](./dep-updater.plan.md).
- Before starting a new PR or branch, confirm the current PR is either merged or that all CI checks pass. Never start new work on a broken base.

### Agent review after submit

After every push, **`scripts/dev/post-pr-submission-checks --pr <n>`** must pass (CI green on the PR head). `scripts/dev/submit-stack` and `scripts/dev/ship-and-review` invoke this by default.

When CI is green, follow **`.agents/skills/ship-and-review/SKILL.md`** (deep playbook) and the thin contract **`.cursor/rules/pr-ship-and-review.mdc`**:

1. Prefer **`./scripts/wait-for-agent-review loop --pr <n>`** (or `scripts/dev/ship-and-review` from submit).
2. On exit **3**, triage feedback: fix → **`reply-thread`** / **`reply-comment`** → **`resolve-thread`** / **`resolve-comment`** — never resolve without replying first.
3. When `check` reports `complete_ready: true`, run **`./scripts/wait-for-agent-review complete --pr <n>`** (requires **agent sign-off** on the current head).
4. Configure `~/.config/agent-review.env` from `etc/agent-review.env.example`.

See the Skill for CodeRabbit on_push policy, early-complete loop semantics, per-agent quota fallback, and exit codes (**`scripts/wait-for-agent-review --help`** is the SSOT).

**Batch the fix pushes (repository-helpers#865):** CodeRabbit's included plan allows only a few PR reviews per hour and every push starts one, so triage all of exit 3 before pushing, pass `pre-pr-checks`, and push once per round. For a series of pushes run **`scripts/wait-for-agent-review hold --pr <n>`** (posts `@coderabbitai pause`) first and **`scripts/wait-for-agent-review release --pr <n>`** (posts `@coderabbitai resume`, which itself starts the one review of the commits pushed meanwhile) after. While a PR is held, `check` / `wait` / `loop` exit **14** at once with no email (unanswered feedback still comes first, exit **3**, and a failed CI exits **10** in `check`), `complete_ready` is false and `complete` refuses, so a held PR cannot complete, and `release` lifts the hold and requests that one incremental review. The hold is the newest pause/resume comment on the PR; see the Skill.

**Round cap (repository-helpers#861):** a round is one review of a new head that leaves feedback to address. Once a PR has had `agent-review-max-rounds` rounds (env `AGENT_REVIEW_MAX_ROUNDS`, else the repo custom property, else 3; `0` means no cap) and CI is green with nothing unanswered, `wait-for-agent-review loop` stops waiting for another review and ends as a success with one `NOTE: AGENT_REVIEW_MAX_ROUNDS pr=#N repo=... head=... rounds=R cap=C signed_off=0|1 reason=max-rounds` line and an operator email saying so, so the merge is a decision and not a silent timeout. Unanswered feedback at the cap still stops for triage (exit 3), and a PR that is not merge ready, whose CI is not ready or whose head moved stays in its normal path. See [docs/custom-properties.md](docs/custom-properties.md).

**Copilot code review vs coding agent:** the review loop requests Copilot via REST `requested_reviewers` with login `copilot-pull-request-reviewer` (same as `gh pr edit --add-reviewer '@copilot'`). Do **not** post `@copilot` issue comments or `--add-assignee '@copilot'` from the loop — those engage **Copilot coding agent** (pushes commits / `copilot_work_*` timeline events), not code review (`repository-helpers#461`).

**Copilot timeline failures:** credit exhaustion sometimes appears only as a PR timeline event `copilot_work_finished_failure` (GitHub App `copilot-swe-agent`) with no issue comment or review body. Quota observe scans that timeline event for the local calendar day. Non-quota work failures of the same event type also mark Copilot exhausted for the day (acceptable for skip caches). Outstanding `@copilot` / Bugbot `probe_requested` waits expire after `AGENT_REVIEW_PROBE_REQUESTED_TTL` (default **15m**): the loop re-scans the current PR timeline and advances the quota fallback chain instead of hanging (`repository-helpers#408`). Negative `timeline_probed` cache entries are scoped to `OWNER/NAME#N` so another PR cannot skip the scan.

---

## Shell Script Conventions

- **No `.sh` extension.** Scripts live in `scripts/` and test harnesses in `tests/`. The shebang line declares the interpreter.
- **Nested runner sessions:** a child that sources `runner-bootstrap` must not keep the parent's `RUNNER_SESSION_DIR` (child EXIT would delete parent capture). See `.cursor/rules/runner-command-wrapper.mdc` (nested process sessions).
- **`readonly`** must be used for every script-level variable that is assigned once and never modified. Declare and assign on separate lines to avoid SC2155:
  ```bash
  var="$(some_command)"
  readonly var
  ```
- **Non-exported variables must be lowercase.** Uppercase is reserved for exported environment variables (`export FOO=bar`). Script-level constants, loop variables, and function locals all use `snake_case`.
- **Use `local` for all function-scoped variables.** For parameters or literal assignments that won't change, prefer `local -r`. For command substitutions, always declare separately:
  ```bash
  my_func() {
    local -r mode="${1:-default}"   # parameter — safe to combine
    local result                    # command substitution — declare separately
    result="$(some_command)"        # assign after to preserve exit code
  }
  ```
- Prefer `readonly` for **script-level** variables/constants, and `local -r` for **function-local** constants. `readonly` is global in scope; using it inside a function will leak state outside the function, so `local -r` (or `declare -r`) is the correct way to express “read-only, but scoped to this function”.
- **Never declare `local -r` or plain `local` inside a loop body.** Hoist all `local` declarations to the top of the function. `local -r` inside a loop will crash on the second iteration with "readonly variable" because `local -r` both declares and sets, and re-entering the loop tries to re-declare an already-readonly name.
- Do not use `A && B || C` as an if-then-else substitute (SC2015). Use a proper `if/then/else` block.
- **Prefer long-form flags** for all command invocations (e.g. `--follow=name` not `-f`, `--all` not `-a`). Short flags are allowed only when no long form exists.
- **Cron environment is minimal.** Any script designed to run under cron must not assume interactive shell init (e.g. PATH modifications that make `gh` or other tools visible). Prefer one (or both) of:
  - Setting a safe PATH at the top of the script (include at least `${HOME}/.local/bin`, `/usr/local/bin`, `/usr/bin`, `/bin`).
  - Documenting a cron pattern like `bash -lc '<command>'` when shell init is required.
  
  Additionally, avoid patterns where failures are silently dropped under cron (e.g. redirecting tool stderr to `/dev/null` without surfacing errors elsewhere). If a cron job can fail to scan/act due to missing tooling, it must emit an observable report (email/log) rather than exiting 0 silently.

---

## Security

- All file paths received from the CLI must be validated and resolved with `realpath`/`readlink -f` before any file system operation. Reject paths that escape the working directory.
- No dynamic `eval` or command construction from user-controlled strings.
- Do not log, store, or transmit credential tokens beyond what is needed to invoke `gh`.
- Agents must follow `.cursor/rules/no-secret-exposure.mdc` (never print/paste secrets into logs, transcripts, PRs, or commits). Complements CI secret-scan: prevention vs detection.
- Agents must follow `.cursor/rules/remote-timeouts-retries.mdc` (explicit timeouts and bounded retries on every remote/network call).
- Agents must follow `.cursor/rules/github-api-throttle.mdc` (run every `gh` call site through `scripts/gh-api`, or `github_api_exec_with_rate_limit_retry` inside first-party bash libraries, so primary/secondary rate-limit backoff is automatic).

---

## CI Checks (all must pass)

Run locally via **`scripts/dev/pre-pr-checks`** before every PR (detect-first ecosystem jobs + main worktree guard):

```
scripts/dev/pre-pr-checks            # preferred: planned jobs + main worktree guard
# bash-only subset when that is all that is detected:
bash -n … && shellcheck -S info … && actionlint … && bash tests/*.test
```

CI also runs the whole suite on macOS, in its own workflow `.github/workflows/ci-macos.yml` (Homebrew bash 5 and the GNU userland listed in the "GNU userland on macOS" invariant above, BSD `pgrep` and `ps` as macOS ships them), so a test that only breaks on macOS shows on the PR instead of on a developer host (#871). That job is deliberately not a required check: `github-repo-lint` derives the required checks from `ci.yml`, so a job there would always block, and GitHub's macOS arm64 runners are capacity constrained, so a required macOS job could block every merge without a test failing. Read its result on the PR before merging: a red `tests (macOS)` is a real finding to fix, an unacquired runner is a re-run. Every runner label in `.github/workflows/` is pinned to a specific image (`macos-26`, `ubuntu-26.04`, never a `-latest` label, enforced by `tests/ci-workflow.test`), except a workflow that is a verbatim copy of an org template under `scripts/lib/repo-practices-workflows/` (today the two cleanup workflows), which keeps the template's label until the template is pinned in its own rollout because GitHub retires images, a job on a retired label is cancelled about a second after it starts, and `-latest` moves on GitHub's schedule, not ours: bump the label, and the comment above it, when GitHub announces a retirement or a newer image. The pinned `actionlint` predates `ubuntu-26.04`, so `.github/actionlint.yaml` names that label (drop the entry once the pinned release knows it). Workflows install apt packages through `scripts/lib/ci-apt-install`, which refreshes the package lists, checks every package has an install candidate and repeats the refresh up to `CI_APT_INSTALL_ATTEMPTS` times (default 3, `CI_APT_INSTALL_DELAY_S` apart, default 20) before it installs, because a runner can come up with no Ubuntu apt sources and then `apt-get install` fails with `Unable to locate package` (when no Ubuntu archive is configured at all, which a retry cannot cure, it writes a standard deb822 Ubuntu sources file for the runner's codename once, `NOTE: CI_APT_SOURCES_RESTORED`, and refreshes again; a runner that has an Ubuntu archive is never touched); a giving-up run, or a failing install, prints one `ERROR: CI_APT_INSTALL_FAILED packages=... missing=... attempts=... reason=no-candidate|install` line.

No PR may be merged with a failing CI check. No exceptions.
