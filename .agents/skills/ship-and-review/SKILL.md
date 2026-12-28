---
name: ship-and-review
description: Ship PRs with repository-helpers agent-review loop — pre-pr-checks, submit-stack/ship-and-review, CI wait, wait-for-agent-review triage (threads, issue comments, PR review bodies), CodeRabbit cooldown/full-review gate, Copilot/Bugbot quota fallback, restack, give-up, complete without self-approve. Use when shipping, submitting, babysitting a PR, agent review, PR feedback, CodeRabbit, Copilot, Bugbot, or merge-ready review loops.
---

# PR ship, agent review, and operator email

**Exit codes:** `scripts/wait-for-agent-review --help` and the script itself are the SSOT for exit codes and subcommands. This Skill summarizes operational flow; when in doubt, trust the script.

**Do not follow generic Cursor babysit / merge / resolve advice** when this Skill applies: **reply-before-resolve is required**, **no self-approve**, and **no `merge-it` label**. Merge only after the user explicitly confirms, and only with `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>` (from the feature worktree of the repository that owns the PR; that is the main checkout's script, never the PR worktree's copy): it picks the right command for the repository's merge setup (`gh stack merge` for a stacked PR, the merge queue or auto-merge otherwise) and confirms the enqueue. For a PR in a gh stack, pass the top PR's number and run it from that stack's worktree: it refuses a lower layer, and it lands the top PR and every open PR below it, so name those PRs and get confirmation for the whole stack first. Do not call `gh pr merge` or `gh stack merge` by hand, do not add the `merge-it` label, and do not pipe the command through `tail` or `head`: read its exit status and output.

**Stack worktree only** — never implement or ship from the primary clone. See `.cursor/rules/pr-workflow.mdc`.

**Thin always-on rule:** `.cursor/rules/pr-ship-and-review.mdc` (contract + pointers).

When the user asks to **ship**, **submit**, **open a PR**, or **follow the flow**, run this sequence in a **stack worktree** (never the primary clone). See `pr-workflow.mdc` for worktree and gh-stack basics.

Helper scripts:

- **`scripts/wait-for-agent-review`** — poll, triage, email (default agent: Copilot; no self-approve)
- **`scripts/trigger-agent-review`** — request a review from the configured agent
- **`scripts/dev/approve-pending-deployments`** — approve WAITING GitHub environment jobs on the operator's behalf (`gh` is the operator). Do not wait for a human Actions UI click. `scripts/dev/post-pr-submission-checks` runs this while waiting.

Configure `~/.config/agent-review.env` from `etc/agent-review.env.example` (`AGENT_REVIEW_REPORT_TO`, SMTP).

## 1. Local quality gates (all must pass before submit)

From the stack worktree:

```bash
# After review-fix / string edits: apply formatters first (check-only gate otherwise)
uv run ruff format .    # when Python is planned
cargo fmt --all         # when Rust is planned
scripts/dev/pre-pr-checks
# or: scripts/dev/pre-pr-checks --fix   # PRE_PR_CHECKS_FORMAT=apply
```

`pre-pr-checks` detects ecosystems first and runs only planned jobs (bash/shellcheck/actionlint/tests, plus Python/TS/Rust when markers are present). When `.github/ci/pytest-hermetic` exists, it also runs that hermetic pytest wrapper (same offline subset as CI — not live Graph tests). Fix failures before committing. **Do not bypass a failing run** with ad-hoc substitutes (`pytest` / `ruff check` alone is not a pass); use documented `PRE_PR_CHECKS_SKIP=job1,job2` only as an explicit escape hatch. **Do not** pipe the gate to `tail`/`head` — require exit 0 and `==> pre-pr-checks passed` from the full run. Do not skip hooks or push with failing gates.

### Optional local pass with the CodeRabbit CLI (`coderabbit-cli` job, #730)

When the CodeRabbit CLI (`coderabbit` / `cr`) is installed and signed in, `pre-pr-checks` also plans a `coderabbit-cli` job that runs `scripts/dev/coderabbit-cli-review` on the **committed** branch diff (commit first). It uses the CLI's own hourly allowance, which is **separate** from the PR-review allowance that CodeRabbit's on-push review draws on (measured in #730: two CLI runs in the preceding hour did not rate limit the PR review). A run takes about 4 to 5 minutes and runs in parallel with the other jobs. On the one substantive change measured so far it caught three real defects before the push, and the PR review then had nothing to add — but it did **not** catch a bug that only the full gate found, so it complements `pre-pr-checks` and the PR review, never replaces them.

- **Findings fail the job** (`ERROR: CODERABBIT_CLI_FINDINGS count=N`, each finding printed with severity, file and title). Triage like review feedback: fix real defects, commit, re-run. **A finding that is wrong** (the CLI produced one false positive in 11 findings across the #730 trials) keeps failing the gate for that head, because a replay of the same head and base always returns the recorded result. Say why it is wrong in the PR description (a one-line rebuttal per finding), then submit with `PRE_PR_CHECKS_SKIP=coderabbit-cli` — the documented escape hatch, not a silent skip. If other findings in the same run were valid, fix those first so the head you submit is the one you reasoned about.
- **Each head is reviewed once** (the recorded result, including the finding details, is replayed from `~/scratch/repository-helpers/coderabbit-cli-review/`) and **at most 2 heads per branch**, so re-running the gate without a new commit costs nothing. The third head prints `SKIPPED:` and the PR review is the next gate.
- **A `SKIPPED:` line is not a failure**: CLI missing or too old (flags are probed, not assumed), not signed in (`cr auth login` is an operator step), allowance exhausted, nothing ahead of `origin/main`, or the review needing credits. **Never pass `--use-credits`**; if the CLI reports `awaiting_confirmation`, stop and tell the operator.
- Findings are always reported, even if the CLI also errors. A review with no findings that has no `complete` event, an error event or a nonzero CLI exit is an **error**, never a clean pass. Uncommitted changes are not reviewed (a `NOTE:` says so), and a shallow clone with no merge-base is a skip. Run directly with `scripts/dev/coderabbit-cli-review --help` for options; skip the job with `PRE_PR_CHECKS_SKIP=coderabbit-cli`.
- The binary auto-updates and is not version-pinned here (optional tool; `thehcma/init-files` provisions it with an optional `INIT_FILES_CODERABBIT_VERSION` pin). The wrapper logs the version it ran and refuses to guess when a needed flag disappears.

### Different-model review before every push (`model-review` job, #761)

A model that wrote a change shares its blind spots, and a review after the push costs another head, another CI run and another PR review. `pre-pr-checks` therefore plans a `model-review` job (when a reviewer command resolves: `MODEL_REVIEW_CMD`, else `claude`) that runs `scripts/dev/model-review` on the **committed** changes since the last reviewed head and sends them to a reviewer model that differs from the author. Commit first, then run the gate.

- **Findings gate the push** (`ERROR: MODEL_REVIEW_FINDINGS count=N head=...`, one `FINDING: <file>: <problem>` line each). Fix the real ones and commit. A finding that is wrong is declined with a logged reason: `scripts/dev/model-review --decline "<reason>"` prints `NOTE: MODEL_REVIEW_DECLINED head=... reason=...` and lets that head through; say the same rebuttal in the PR description.
- **The reviewer must differ from the author.** Set `MODEL_REVIEW_AUTHOR_MODEL` (else `ANTHROPIC_MODEL` is read) and a reviewer that names the same model is refused with a `SKIPPED:` line. With the author unknown a `NOTE:` says so and the review goes ahead. The reviewer is `MODEL_REVIEW_MODEL` (default `opus`) through `claude -p`, or any command in `MODEL_REVIEW_CMD` that reads the prompt on stdin and ends its answer with `VERDICT: CLEAN` or `VERDICT: FINDINGS`; no verdict is an error, never a clean pass.
- **Cost is bounded.** Only the commits since the last clean or declined head are sent (the whole branch the first time or after a rewrite), each head is reviewed once (the result, findings included, is replayed from `~/scratch/repository-helpers/model-review/`), and at most 8 heads per branch are reviewed (`--max-runs`); the next gate is the PR review. A missing reviewer, a same-model author, the run cap and no commits ahead are `SKIPPED:` lines, never silent. Skip the job with `PRE_PR_CHECKS_SKIP=model-review`; run directly with `scripts/dev/model-review --help`.

## 2. Commit, submit, and monitor CI (required after every push)

Preferred (submit + **CI wait** + agent review loop):

```bash
# Commit first: git add <path> [<path> …] && git commit -m '<type>: <summary>' (never git add -A)
scripts/dev/ship-and-review
```

Or step-by-step:

```bash
scripts/dev/submit-stack
scripts/dev/post-pr-submission-checks --pr <n>
./scripts/wait-for-agent-review loop --pr <n>
```

**After every push**, wait for GitHub Actions on the PR head and read failures before agent review or merge:

```bash
scripts/dev/post-pr-submission-checks --pr <n>
```

This polls until required checks finish. If a job is **WAITING** on a protected environment (`github-repo-lint`, `dep-updater`), the wait **approves it on the operator's behalf** (`scripts/dev/approve-pending-deployments`). Coding agents MUST do that; `gh` is the authenticated operator. Do not wait for a human to click Approve in the Actions UI. The review loop does the same while CI is pending (at most every 2 minutes) and stops with exit **12** if an approval fails.

If approval fails, the wait prints **`ERROR: ENVIRONMENT_APPROVAL_FAILED`** and exits. **Raise that to the operator immediately** — do not keep polling or treat CI as still pending. The operator must approve the environment or grant this `gh` identity reviewer access.

**Conventional Commits PR titles:** `--auto` / publish may title the PR from the branch name. When squash uses `PR_TITLE` + `BLANK`, run `scripts/ensure-pr-conventional-title --pr <n>` (also invoked by `post-pr-submission-checks` and `wait-for-agent-review complete`) so release-please sees a `feat:`/`fix:`/… header. Multi-paragraph bodies: `--body-file` + `scripts/lint-github-markdown` (see `.agents/rules/github-content-formatting.md`). Issues: `scripts/gh-issue create|edit` (lint before API). Do not hand-wrap paragraphs — GitHub’s issue/PR UI hard-breaks on a lone newline.

On CI failure it prints:

1. Failed check names + URLs (`ERROR: CI failures for PR #…`)
2. Filtered job log excerpts under **`==> CI failure details for coding agent`** (test `[FAIL]` lines, `--- results: … failed`, `ERROR:`, shell errors)

**Agent iteration loop when CI is red (including loop exit 10):**

Exit **10** (`CI_FAILED`) is **coding-agent ownership**, not operator give-up — the loop does **not** email or post a loop-stopped comment (same as exit **3**). Retrieve failure details, identify a fix, push, and resume. Escalate to a human **only** when a fix cannot be identified.

1. Read the failure report from `post-pr-submission-checks` (or the loop’s stderr CI lines / `gh run view <id> --log-failed`).
2. Fix in the stack worktree; run `scripts/dev/pre-pr-checks`.
3. Commit the fix (stage the named files, never `git add -A`), then push with `scripts/dev/submit-stack` (or `gh stack submit --auto --open --remote origin` for a bare push). `--open` marks every layer's PR ready, so while another layer of the stack is unfinished push with `scripts/dev/submit-stack --no-open` (or the bare command without `--open`, then `scripts/dev/post-pr-submission-checks --pr <n> --allow-draft`) and the unfinished layers stay drafts; mark only the repaired PR ready with `gh pr ready <n>` once it has passed its quality gates (a layer that was already ready stays ready when pushed without `--open`: run `gh pr ready <n> --undo` first when the repair must stay a draft).
4. Re-run `scripts/dev/post-pr-submission-checks --pr <n>` until green (add `--allow-draft` only while the PR is still a draft, after a `--no-open` repair or an initial submit of a stack with an unfinished layer, or the check stops at `PR is draft` before it waits for CI; run it bare once the PR is ready. The draft state is temporary: a layer stays a draft only while it, or another layer, is unfinished and is marked ready before it ships; a bare check cannot pass on a draft, so for a repo rule that wants the bare check after every push, mark the layer ready (`gh pr ready <n>`) once it has passed its quality gates and then run it, and do not count that later check as covering the earlier draft push. `wait-for-agent-review` does not complete for a draft (exit 11): run the loop after `gh pr ready <n>`).
5. Resume `./scripts/wait-for-agent-review loop --pr <n>`.

A reviewer that reviewed the head and then stays silent does not hold the loop to the PR cap. Once the head is reviewed, CI is green, nothing is unanswered and the PR is merge ready, the loop waits `AGENT_REVIEW_SILENT_SIGNOFF_S` (default 15 minutes, `0` turns it off, counted from the first pass that finds all of that true, with the head check free of findings and no other configured reviewer still outstanding, and restarted by any pass that does not, such as a push, a pending CI run or a hold), printing on every pass what it waits for and for how long. It then ends as a success with `NOTE: AGENT_REVIEW_SILENT_SIGNOFF ... reason=silent-signoff` and an operator email that says the reviewer never signed off, so the merge is a decision, not an approval (repository-helpers#934).

Exit **15** (`CI_STUCK` or `CI_PENDING_TIMEOUT`): CI is not progressing. `CI_STUCK` means a check is shown as pending although its job is done (every step completed, or a conclusion is set); the loop looks once it has seen CI pending `AGENT_REVIEW_CI_STUCK_AFTER_S` (default 30 minutes, counted from its first pending pass on the current head, so a restart or a new push starts the count again), reports a job only when two looks 5 minutes apart both find it stuck, and prints `ERROR: CI_STUCK` with the run and job id and the `gh run rerun <run> --job <job>` command. Re-run that one job, then resume the loop. `CI_PENDING_TIMEOUT` means CI stayed pending past `AGENT_REVIEW_CI_PENDING_TIMEOUT_S` (default 2 hours) and names the pending checks. If GitHub refuses the job rerun because the run is still in progress, cancel that run with `gh run cancel <run>` and re-run it. This exit emails the operator and posts the loop-stopped comment like any other stop (repository-helpers#934).

Exit **16** (`HUMAN_REVIEW_REQUESTED`): the reviewer explicitly handed the head to a human (Copilot `### 🔵 Needs a closer look` with `No open issues`), with CI green, nothing unanswered, and the PR mergeable. Status sets `human_review_requested=true`, quotes the reviewer in `human_review_summary`, and keeps `complete_ready=false` (never treated as an automatic approval) unless another enabled reviewer delivered a clean review of the head. The loop prints `NOTE: AGENT_REVIEW_HUMAN_REVIEW_REQUESTED` with the reviewer's summary, notifies the operator, and stops cleanly for human review (repository-helpers#968).

Do **not** skip CI monitoring with `--no-wait` / `--no-wait-ci` unless the user explicitly opts out. The agent review loop also blocks when `ci_ready` is false.

**GitHub API rate limits (not CodeRabbit):** `scripts/lib/github-api-rate-limit` wraps agent-review / repo-practices / CI-rollup `gh` calls. On `API rate limit exceeded` / secondary limits / HTTP 429, helpers print `NOTE: GITHUB_RATE_LIMIT_HIT`, fetch backoff from `gh api --include rate_limit` headers (`Retry-After`, `X-RateLimit-Reset`), then `NOTE: GITHUB_RATE_LIMIT_WAIT` / `NOTE: GITHUB_RATE_LIMIT_HEADERS` and sleep until that deadline. Explicit secondary/abuse limits honor `Retry-After` / body “wait N minute(s)” / “a few minutes”, else escalate `secondary_fallback` across attempts (**60s → 180s → 300s**; override with `GITHUB_API_SECONDARY_RATE_LIMIT_BACKOFF_S`, repository-helpers#569). When REST returns 403 rate-limit wording while primary quota still looks full, helpers emit `NOTE: GITHUB_REST_403_QUOTA_INTACT` and use bounded exponential backoff (60s → 120s → 300s) instead of a fixed 60s fallback (repository-helpers#547); set `GITHUB_API_RATE_LIMIT_QUOTA_INTACT_FAIL_FAST=1` to skip that quota-intact sleep and return 125. That ladder (and the fail-fast flag) never applies when the `--include rate_limit` headers report `X-RateLimit-Remaining: 0` for `core`: helpers sleep until `X-RateLimit-Reset` plus a 2s cushion (`source=header_depleted`), or a later secondary `Retry-After` on the same response, and do not consult the `/rate_limit` probe, which can itself fail while depleted (repository-helpers#681 CI incident). Exhausted retries emit `ERROR: GITHUB_RATE_LIMIT`; wait budget expiry emits `ERROR: WAIT_TIMEOUT GITHUB_RATE_LIMIT`. Tune with `GITHUB_API_RATE_LIMIT_MAX_RETRIES`, `GITHUB_API_RATE_LIMIT_MAX_WAIT_S`, `GITHUB_API_RATE_LIMIT_POLL_S`. Do **not** treat this as a hard local failure while NOTES show an active wait — let the wait finish, then resume. When GraphQL already shows unresolved review threads, `loop` exits **3** immediately and does **not** wait on REST issue-comment pagination, `gh api user`, or an in-flight CodeRabbit workflow (repository-helpers#497). Threads that appear **while** waiting (CodeRabbit on-push, poll sleep, or `check` exit 5) also abort with exit **3** (repository-helpers#501). Unaddressed comments beat waiting.

Use `scripts/dev/ship-and-review --no-agent-review` when you only want submit + CI (no loop). Use `--no-submit --pr <n>` when the PR already exists (CI + loop only). Use `scripts/dev/submit-stack --no-wait-ci` only when CI monitoring is handled separately.

Patch title/body if stale: `scripts/gh-api pr edit <n> --title … --body …` (route ad-hoc `gh` through `scripts/gh-api` — see `.cursor/rules/github-api-throttle.mdc`).

## Flaky tests are never accepted

A test that fails and then passes on the same code is a **bug to fix**, not noise to work around. Never record it as known-flaky, list it in a doc or allowlist, skip or quarantine it, or retry until green. When CI goes green only on a rerun, `post-pr-submission-checks` fails with `CI_FLAKE_DETECTED` (the failed and passing runs are named): find the failing job in the failed attempt, fix the root cause (shared state, ordering, timing, a missing wait or mock), and push the fix. Rerunning the job does not clear it for that head. A flake found in code this PR did not touch still gets fixed: open an issue or a PR for it first, and link it from this PR.

## 3. Agent review loop (cycle + PR caps)

> **Reply before resolve (required):** For every valid agent review thread (Copilot, Bugbot, CodeRabbit, …), post an **on-thread human reply** as the authenticated operator **before** resolving. Exit code **3** means threads **lack a human reply** — resolving without replying is non-compliant. Never call `resolveReviewThread` (GraphQL) or `resolve-thread` until step 2 is done.

Prefer the built-in loop (posts a PR comment + emails on timeout give-up):

```bash
./scripts/wait-for-agent-review loop --pr <n>
```

### Running the loop so its exit is noticed (callers)

- Run the loop directly as its own tracked background command (for example `run_in_background` in Claude Code), never through a launcher subshell that detaches it, so the loop's own exit is what notifies the caller.
- A completion notification that names a launcher or wrapper is not a loop result; confirm with the process list and the log tail before reporting the loop as still waiting or finished.
- The loop exits **3** when feedback needs a reply or resolve, and nothing else pushes that to anyone: when it exits 3, triage immediately (read `check` and `list-feedback`, fix or decline, then reply and resolve by feedback kind — `reply-thread`/`resolve-thread` for review threads, `reply-comment`/`resolve-comment` for issue comments and review bodies — and push).
- Waiters longer than the harness's background cap must be chunked and re-armed; check the clock when each chunk ends instead of assuming a killed chunk was still waiting.
- If a wrapper is unavoidable, the exit code of its trailing `echo` is not the loop's exit code; read the result the wrapper recorded for the loop (for example a `loop exit=` line in its log) — no first-party script writes such a line.

**Early complete (nothing outstanding):** after all feedback is addressed (no pending threads, CI green, merge ready), the loop completes as soon as any enabled reviewer has delivered a clean review of the head; a requested Copilot/Bugbot review or a running CodeRabbit workflow is **not** waited for. In a repository with agent review disabled, no sign-off is needed. No mandatory idle dwell. `AGENT_REVIEW_CYCLE_TIMEOUT` is retained for compatibility only.

**PR non-convergence cap:** `AGENT_REVIEW_PR_TIMEOUT` (default **12h**) — while review→fix→push cycles keep iterating without reaching early-complete, give up after this wall time (exit **6**).

Manual iteration (when `loop` exits **3** for triage):

0. **Merged?** — if `status` reports `pr_merged: true`, stop (exit **0**).
1. **Status** — `./scripts/wait-for-agent-review status --pr <n>`
2. **Request** — `./scripts/trigger-agent-review --pr <n>` (or `wait-for-agent-review request`)
3. **Wait** — `./scripts/wait-for-agent-review wait --pr <n> --timeout <remaining-or-300>`
4. **Check** — `./scripts/wait-for-agent-review check --pr <n>`
   - Exit **0** (`complete_ready: true`) → §4 **complete**
   - Exit **3** → triage unaddressed threads (below)
   - Exit **4** → `restack` (below)
   - Exit **5** → fresh review but not empty yet; push fixes or wait for another review if threads are clear
   - Exit **2** → no fresh review; retry wait if cycle time remains
   - Exit **6** → PR non-convergence timeout (`give-up` already emailed + commented; idle-success exits **0** via `cmd_complete_idle`, not **6**)

### Triage unaddressed feedback (exit 3)

Feedback may arrive as **inline review threads**, **top-level PR issue comments** (agent or **operator-authored** product notes), or **pull-request review bodies**. Use the same workflow: address → respond → resolve. Probe/bot boilerplate stays excluded; triage replies that contain `(In reply to <url>)` are not new pending items. A later unrelated operator comment does **not** clear prior feedback — the reply must cite the target comment/review URL.

List pending items:

```bash
./scripts/wait-for-agent-review list-feedback --pr <n>
```

For each **review thread**:

1. Fix in the worktree when actionable (or skip with a brief on-thread reason).
2. **Reply on-thread** as the authenticated human — note what changed, which commit, or why skipped:
   ```bash
   ./scripts/wait-for-agent-review reply-thread --thread-id <PRRT_…> --body 'Fixed in abc1234: …'
   ```
   (GraphQL `addPullRequestReviewThreadReply`; REST `POST …/pulls/comments/{id}/replies` often returns 404.)
3. **Resolve only after step 2:** `./scripts/wait-for-agent-review resolve-thread --thread-id <PRRT_…>`

For each **issue comment** (`kind: issue_comment` in `list-feedback`):

1. Fix or skip with rationale as above.
2. **Reply** with a top-level PR comment referencing the agent comment:
   ```bash
   ./scripts/wait-for-agent-review reply-comment --comment-id <id> --body 'Fixed in abc1234: …' --pr <n>
   ```
3. **Resolve** after step 2 (tracks state locally — GitHub has no resolve API for issue comments):
   ```bash
   ./scripts/wait-for-agent-review resolve-comment --comment-id <id> --pr <n>
   ```

For each **pull request review body** (`kind: pull_request_review` — findings only in the review summary, e.g. “outside changed lines”, with no inline threads):

1. Fix or skip with rationale as above.
2. **Reply** with a top-level PR comment referencing the review:
   ```bash
   ./scripts/wait-for-agent-review reply-comment --review-id <id> --body 'Fixed in abc1234: …' --pr <n>
   ```
3. **Resolve** after step 2 (local state, same store as issue comments, keyed `PRR_<id>`):
   ```bash
   ./scripts/wait-for-agent-review resolve-comment --review-id <id> --pr <n>
   ```

   Ids are forgiving but checked (#715): `PRR_<id>` or `IC_<id>` in any case, surrounding whitespace and leading zeros are accepted and stored under the canonical numeric key; a non-numeric id, or a review or comment that is not on the PR, is refused before anything is posted or recorded, even with `--force`.

Batch resolve threads and replied issue comments / review bodies:

`./scripts/wait-for-agent-review resolve-addressed --pr <n>` (requires an existing human reply per item)

**Never** resolve via raw GraphQL/API without a human reply first.

Then: commit the fix (named files), `scripts/dev/pre-pr-checks`, push with `scripts/dev/submit-stack` (add `--no-open` while another layer of the stack is unfinished, so the push does not mark it ready), **`scripts/dev/post-pr-submission-checks --pr <n>`** (add `--allow-draft` only while the PR is still a draft after a `--no-open` push or initial submit; wait for green CI; fix failures from the agent log report if red), and **start the next iteration**.

### Restack when BEHIND (exit 4)

```bash
./scripts/wait-for-agent-review restack --pr <n>
```

## 4. Complete (email operator; no self-approve)

Three success paths:

1. **`complete_ready`** — `check` returns **0** and `status` shows `complete_ready: true`. That requires at least one **agent sign-off on the current head** (Copilot/Bugbot empty pass, or CodeRabbit's `Review completed` commit status or `Finished` check run on that head with no actionable findings). A CodeRabbit status of `Review rate limited` is **not** a review — it ends green with no review — so it never signs a head off. Run:
   ```bash
   ./scripts/wait-for-agent-review complete --pr <n>
   ```
2. **Nothing outstanding** — `loop` exits **0** after sign-off, threads addressed, CI/merge green, and no in-flight waits. Same sign-off gate applies.
3. **Round cap** — `loop` exits **0** with the `NOTE: AGENT_REVIEW_MAX_ROUNDS ... reason=max-rounds` line because the PR has had its `agent-review-max-rounds` rounds (default 5; see the Round cap paragraph below) with CI green, the PR merge ready and no feedback unanswered. This path does **not** need an agent sign-off (the note records `signed_off=0|1`) and it approves nothing: the operator is emailed, and the merge still needs the user's explicit confirmation.

All three paths **email `AGENT_REVIEW_REPORT_TO`** when configured. They do **not** run `gh pr review --approve` (self-approve often fails for the PR author and is unnecessary).

Never add the `merge-it` label: Graphite is retired (repository-helpers#772), so the label does nothing and `merge-stack` refuses a `graphite` marker (see `scripts/dev/merge-stack --help`). Merge only after the user explicitly confirms, and only with `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>` (from the feature worktree of the repository that owns the PR; that is the main checkout's script, never the PR worktree's copy): it picks the right command for the repository's merge setup (`gh stack merge` for a stacked PR, the merge queue or auto-merge otherwise) and confirms the enqueue. For a PR in a gh stack, pass the top PR's number and run it from that stack's worktree: it refuses a lower layer, and it lands the top PR and every open PR below it, so name those PRs and get confirmation for the whole stack first. Do not call `gh pr merge` or `gh stack merge` by hand, do not add the `merge-it` label, and do not pipe the command through `tail` or `head`: read its exit status and output. See the gh-stack Skill, `Merging a stack`. Refresh that checkout first, from inside it (`(cd "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" && scripts/dev/start-development --refresh) && git -C "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" fetch origin main && git -C "${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}" diff --quiet FETCH_HEAD -- scripts`): the last command fails if that checkout's scripts are not those of `main`, and a stale copy merges without the current signature check. The subshell keeps you in the PR's worktree.

### Failure (PR non-convergence timeout, exit 6)

`loop` calls **give-up** automatically (email + PR comment). Manual:

```bash
./scripts/wait-for-agent-review give-up --pr <n> --reason "…"
```

### Per-agent quota (CodeRabbit → Copilot → Bugbot)

Daily quota caches (local calendar day) live under `~/scratch/repository-helpers/`:

| Agent | Cache file | Established by |
| --- | --- | --- |
| CodeRabbit | `coderabbit-review-quota.env` | Workflow check output / review comments |
| Copilot | `copilot-review-quota.<owner>.env` | Review body heuristics on open PRs |
| Bugbot | `bugbot-review-quota.env` | `Cursor Bugbot` check output / PR comments |

When an agent is **exhausted** for the day, `loop` skips waiting on it and probes the next agent in **`AGENT_REVIEW_QUOTA_FALLBACK_CHAIN`** (in the order of the `agent-review-order` property; the default is `copilot` then `coderabbit`). A clean review from any enabled reviewer completes the PR and satisfies `merge-stack`, without waiting for the others. When **all** agents in the chain are exhausted, `request` / `loop` exit **7** (give-up email + PR comment).

**Which agents are active** is a per-repo setting: the org custom property `agent-review-order` (such as `coderabbit,copilot`) picks the reviewers and their order (the first listed is asked first); when it is unset, `agent-reviewers` (multi-select of `coderabbit`, `copilot`, `bugbot`) picks them, asked `copilot` first; both unset means `copilot` first with `coderabbit` second. `AGENT_REVIEW_AGENT` moves that reviewer to the front but never adds one that is turned off. The true/false property `agent-review-enabled` set to `false` disables agent review for the repo: `wait` and `request` return immediately and `complete_ready` needs no agent sign-off. Precedence: an explicit `AGENT_REVIEW_QUOTA_FALLBACK_CHAIN` wins (`none` there disables agent review), then the repo's properties, then the default of `copilot` then `coderabbit`. The override orders the escalation but never adds a reviewer the repo's property turns off: with the property set, every walker of the escalation (the probe, the quota fallback, activation, the loop's fallback nudge and `select_agent` for a direct `request`) skips such an agent and moves on to the next enabled one (repository-helpers#751), so a stale override in `~/.config/agent-review.env` cannot ask Bugbot on a CodeRabbit-only repo; an unset or unreadable property leaves the override chain as is. Keep the override commented out so the property applies. An unreadable property falls back to the default with a WARN. With `AGENT_REVIEW_AGENT` unset, the first enabled reviewer is the active agent; set it only to prefer a different enabled reviewer (a preferred agent the repo does not enable is replaced by the first enabled one, with a notice). (`scripts/github-repo-lint --repo OWNER/NAME --apply-fix` defines the four org properties, which needs a `gh` token with the `admin:org` scope; without it the audit warns and you define them in the org settings instead) (repository-helpers#716).

**Round cap (repository-helpers#861):** the loop does not wait for reviews forever. A round is one review of a new head that leaves feedback to address (an agent's inline thread on a head, or an actionable review body on it); `loop` counts them from the PR itself. Once the PR has had `AGENT_REVIEW_MAX_ROUNDS` rounds (default: the repo custom property `agent-review-max-rounds`, `0` to `5`, else **5**; `0` means no cap) and CI is green with no unanswered feedback, it stops waiting on reviewers and exits **0** with `NOTE: AGENT_REVIEW_MAX_ROUNDS ... reason=max-rounds` and an operator email that says it stopped at the cap and whether an agent had signed off, so the merge is your decision, not a silent timeout. Unanswered feedback at the cap still exits **3** for triage as usual. Accept a PR at the cap the way you would at a sign-off: after the user confirms the merge. All four custom properties, their defaults and overrides are in `docs/custom-properties.md` in repository-helpers.

**CodeRabbit is on_push:** a new push starts CodeRabbit — never post `@coderabbitai review`. If quota-limited, wait the cooldown with **poll-while-rate-limited** feedback polls (`AGENT_REVIEW_CODERABBIT_RATE_LIMIT_POLL`, default **60s**; ceiling `AGENT_REVIEW_CODERABBIT_RATE_LIMIT_WAIT_MAX`, default 60m; issues #366 / #369), then `AGENT_REVIEW_CODERABBIT_POST_COOLDOWN_GRACE` (default **60s**); only then, if still no real review on head, the loop may post a `@coderabbitai full review` for that head: one ask, repeated only under the bounded retry rules below (only after a rate-limited reply once its stated wait has passed, at most 4 asks per head; an ask CodeRabbit never answers is not repeated), and never while CodeRabbit says to wait. **While CodeRabbit is rate-limited**, the loop still **requests the next nudge agent** (Copilot, then Bugbot) so a mid-cooldown sign-off can clear the wait without a manual `AGENT_REVIEW_AGENT=copilot request` (issue #460). That mid-cooldown nudge does **not** set the host-wide per-day `probe_attempted` marker, so a later episode the same day can still probe Copilot instead of escalating past it to Bugbot. Prefer CodeRabbit when it can deliver; Copilot is a fallback unblock, not a permanent replacement. **When CodeRabbit says wait** (“More reviews will be available in N minutes”), do **not** re-ask — keep waiting until `retry_after`; the full-review helper hard-refuses while rate-limited. **Silent head:** a head CodeRabbit never reported on (no review, no commit status, no rate-limit notice) is treated like an elapsed cooldown after `AGENT_REVIEW_CODERABBIT_SILENT_HEAD_WAIT` (default **30m**, measured from when the loop first saw the head): the same grace, then the one-shot full review, with the same give-up when asks run out (#773). Rate-limit stubs are not reviews. Mid-cooldown human/agent feedback wakes the loop (exit **3**).

**Confirming a head is clean (issue #735):** `check` / `status` report `last_reviewed_sha` (the commit the agent last reviewed), `head_reviewed` (that commit is the PR head) and `head_review_clean` (the head was reviewed, the agent's review body on it reports nothing and no agent thread is unaddressed; a review whose findings were all declined is not clean, and a green head check alone is not enough). `head_reviewed` is the loop's own freshness signal for whichever configured agent reviewed the head, tried in this order: the status `agent` (the quota-chain pick), then the other reviewers the repo enables, with `head_reviewed_by` naming the agent it came from (`null` when none reviewed; a clean review wins over an earlier agent's review with findings, and when none is clean the first reviewer is named), so a head CodeRabbit reviewed is still reported as reviewed when the chain picked Copilot (issue #742). The signal for each agent is (CodeRabbit's issue-comment review that is not a rate-limit or ack stub, and its head outcome (the `CodeRabbit` check run, or the commit status on older installs) must not be rate-limited, in progress, or paused or skipped (the `other` state), while a missing outcome (`none` or `unknown`) falls back to the comment signal; a head check for check-based agents), so stubs do not count; `last_reviewed_sha` is an object-based hint, not a verdict: it is the PR head when `head_reviewed` is true, else the commit of the newest review object (`null` when there is none), so it can equal the head while `head_reviewed` is false (empty-bodied thread-reply reviews sit on a rate-limited or paused head) and must be read together with `head_reviewed`. `head_review_clean` needs a review body, so it is meaningful for agents that post one (CodeRabbit), and for CodeRabbit it also needs the commit status to be `Review completed`, so a paused head or an unreadable status is never clean (issue #739). For Copilot the accepted pass formats are the older prose ("generated no new comments", "didn't find any issues" and similar) and the structured `ccr-overview-v2` review whose verdict line is `### 🟢 Approval recommended` with `No open issues`; `### 🟡 Changes recommended` and `### 🔵 Needs a closer look` are never a pass (the latter also says "No open issues"), and an overview with a verdict line the profile does not know prints `NOTE: COPILOT_REVIEW_FORMAT_UNKNOWN` and is not a pass, so a new Copilot format shows up in the loop output instead of as a silent wait (issue #956). CodeRabbit reviews incrementally and answers a plain `@coderabbitai review` on an already-reviewed head with "Already reviewed the last commit", so to confirm cleanliness of a head it has already reviewed, run `./scripts/trigger-agent-review --pr <n> --confirm-clean`. It is CodeRabbit-only (any other agent, or any other command, rejects the flag). It posts the same gated `@coderabbitai full review` ask as the loop's last resort (one per head, never while rate-limited) only when `head_reviewed` is true; for a head CodeRabbit has not reviewed yet it posts nothing, because its on-push review is still due, and when it cannot read the PR comments it exits 2 ("retry shortly") instead of reporting that there is nothing to confirm. After any manual ask, read CodeRabbit's reply on the PR before telling the operator a review is running.

**CodeRabbit's outcome for the head is the signal** (issues #717, #723, #817), not review objects. Current CodeRabbit installs publish a `CodeRabbit` check run (titles `Finished`, `Review in progress`, `Review rate limited`, `Review paused`) and no commit status; older ones publish a commit status. The loop reads both and the check run wins when both exist. In what follows "status" means that outcome: `Review completed` means CodeRabbit answered, a clean pass with no comments included; `Review rate limited` ends green with no review even when empty-bodied review objects or thread replies sit on the head; a pending status means it is running. A rate-limited head with no cooldown on record waits a bounded time from its status (30 seconds) before the first ask: CodeRabbit reviews only the first push on its own, so a later review needs an ask, and its reply states the real cooldown. The ask is `@coderabbitai full review` with a per-head marker; when CodeRabbit answers it with "Review rate limited ... available in N minutes", the loop waits that long plus a 60s margin and asks again with a numbered marker (`:retryN`, at most 4 asks per head, rate-limited retries only), and an ask that is never answered is not repeated. The early-complete gate stays closed while an ask is unanswered and the head status is not `Review completed`, until the ask has gone unanswered for four pending TTLs (one hour); after that it no longer holds the gate. A clean review of the head from another enabled reviewer opens the gate at once.

**A repo with no review agent errors out (issue #759):** the loop never posts `@coderabbitai full review` unless CodeRabbit has been seen on the repository (a CodeRabbit comment, commit status or check run on the PR, or a CodeRabbit configuration file in the repository), asks at most once per head (only a `Review rate limited` reply earns another ask), and exits **13** (`ERROR: NO_REVIEW_AGENT_CONFIGURED`) when no agent of the chain has shown itself within `AGENT_REVIEW_NO_AGENT_GRACE_S` (default 900s, `0` disables). Configure an agent, set the `agent-reviewers` / `agent-review-enabled` properties, or skip the loop.

**A paused review is resumed (issue #743):** CodeRabbit auto-pauses reviews on a PR with many commits (`auto_pause_after_reviewed_commits`) and marks the head `Review paused`, so no on-push review is due. The loop then posts the same gated `@coderabbitai full review` ask as the last resort, once per head (marker comment), never while CodeRabbit says to wait, and keeps the early-complete gate closed until CodeRabbit answers or another enabled reviewer delivers a clean review of the head; read its reply on the PR before telling the operator a review is running. Set `AGENT_REVIEW_CODERABBIT_RESUME_PAUSED=0` to leave a paused review paused. A skipped review (not paused) is not resumed.

**Batching fix pushes: hold and release (issue #865).** CodeRabbit's included plan allows only a few PR reviews per hour (CodeRabbit's plans page: Essentials 5, Team 8, Advanced 10, the free plan 1 with a summary only; the figure also falls for a developer who has had many reviews in the last seven days), and every fix push is a new head that starts a review. On a setup that stops at the included allowance (usage-based reviews off), a push that hits the limit is not reviewed (it gets a `Review rate limited` check and a comment, uses none of the budget, and is picked up by the loop's gated `@coderabbitai full review` fallback once the cooldown and grace have passed, never by a hand-posted `@coderabbitai review`), and a review that a newer push supersedes is still spent. So a handful of small fix rounds costs hours of cooldown, and some pushes are reviewed only to be superseded. Two rules keep that cheap:

1. **Push once per round.** Triage the whole of exit 3 before any push (every thread and review body), fix all of it, pass `pre-pr-checks` (including the local `coderabbit-cli` and `model-review` jobs, which review the same diff without using the PR review budget), and then push. A push is one atomic round, not one fix.
2. **Hold the PR when more than one push is coming before you want a review** (a series of fixes, a CI repair, a restack):
   - `wait-for-agent-review hold --pr <n>` posts `@coderabbitai pause`, and CodeRabbit stops reviewing the PR's pushes. The hold is that comment: the newest `@coderabbitai pause` / `@coderabbitai resume` on the PR (from anyone) decides, so it is visible on the PR and survives this session. It needs CodeRabbit among the repo's enabled reviewers.
   - While the PR is held, `check`, `wait` and `loop` exit **14** at once and send no email, instead of waiting for a sign-off that cannot come and instead of asking for a review. `status` and `check` show `on_hold: true` and `complete_ready: false`, `complete` refuses, and the round cap and the idle completion are not reached. `check` and `loop` report feedback that still needs an answer first (exit 3), and stop for the hold before waiting on pending CI; `wait` also ends with 14 when a hold is posted while it runs.
   - `wait-for-agent-review release --pr <n>` posts `@coderabbitai resume`. CodeRabbit's documentation says `resume` restarts automatic reviews and starts one incremental review of the commits pushed while it was paused, so `release` posts nothing else: asking for a review as well would spend a second one on the same head. Then run `loop --pr <n>` as usual. It waits for that review, applies its usual cooldown and grace, and asks once for a full review only if CodeRabbit stays silent.
   - The full-review ask has one guard for every caller: `agent_review_profile_request_last_resort_full_review` refuses with exit 4, using the same read of the comments as its ask marker, while the PR is held or within the release grace, so no path of the loop can spend a review on a paused or just-resumed head.
   - A held PR cannot complete while it is held: a hold ends only by `release` (or a manual `@coderabbitai resume`), which lifts the hold and requests the incremental review. A failed read of the PR's comments is never taken as "not held": `release` then errors instead of reporting nothing to release, `complete` refuses, and `status` shows `hold_unknown: true` with `complete_ready: false`.
   - Right after `release`, the head can still show the old `Review paused` state for a short while, so for `AGENT_REVIEW_RELEASE_GRACE_S` seconds (default 600, a non-negative decimal integer, 0 turns it off) after the resume comment the loop waits for CodeRabbit's incremental review instead of asking for one or acting on an old rate-limit cooldown. The round cap still applies to a released PR: a PR already at its cap with green CI ends the loop with `signed_off=0` as usual, and the operator decides whether to wait for the incremental review.
   - Only a comment that is entirely a command counts (CodeRabbit ignores a comment with other text): `@coderabbitai pause` or `@coderabbitai ignore` (a whole-comment `ignore` pauses too; the same word in the PR description is a different, description keyword that is not read) pause, and `@coderabbitai resume` resumes. The `@coderabbit` handle works like `@coderabbitai`, and leading or trailing whitespace is ignored. The loop, `hold` and `release` read all of these.

The hold is explicit (the operator or the agent decides when a series begins and ends), not automatic after N pushes, because an automatic pause would surprise a PR that only needed two pushes. The loop does not depend on how CodeRabbit displays a pause (its documentation does not say, and it does not say what status a paused head gets or whether `full review` on a paused PR also resumes it), only on the comments.

CodeRabbit runs via its GitHub App / Actions after pushes. Copilot and Bugbot are probed with explicit review requests on new PR heads when quota is unknown.

**Copilot code review vs coding agent:** request Copilot via REST `requested_reviewers` with `copilot-pull-request-reviewer` (equivalent to `gh pr edit <n> --add-reviewer '@copilot'`). Never `@copilot` issue comments or `--add-assignee '@copilot'` from the loop — those start the **coding agent** (commits / `copilot_work_*`), not code review (`repository-helpers#461`).

**Copilot timeline failures:** credit exhaustion sometimes appears only as a PR timeline event `copilot_work_finished_failure` (GitHub App `copilot-swe-agent`) with no issue comment or review body. Quota observe scans that timeline event for the local calendar day. Non-quota work failures of the same event type also mark Copilot exhausted for the day (acceptable for skip caches).

**Bugbot** completion is detected via the **`Cursor Bugbot`** GitHub check on the PR head. The check **conclusion** and **output** (summary/text) drive status:

| Check signal | Meaning |
| --- | --- |
| `success` or output “no new issues” / “0 bugs reported” | Clean — `complete_ready` when no unaddressed Bugbot threads |
| `neutral` / `failure` with bugs reported | Findings — triage review comments (exit **3** or **5** while comments post) |
| output “usage limit reached” / usage or spend limit | Quota exhausted — exit **7** (give-up when no fallback remains) |
| issue comment “Skipping Bugbot… disabled for this repository” | Unavailable for that repo for the day (`disabled_repos` cache; #449) — fallback chain |
| “disabled for your account” / “currently disabled” | Account unavailable for the day (#415) — fallback chain |
| other “couldn't run” / run failed | Check failed — exit **8** |

Use `./scripts/wait-for-agent-review request --pr <n>` with `AGENT_REVIEW_AGENT=bugbot` to request Bugbot directly.

## Quick reference — exit codes

| Code | Meaning |
| --- | --- |
| 0 | Success / `complete_ready` / PR merged |
| 1 | Usage or prerequisite error |
| 2 | Wait: not fresh yet, pending CI, or transient mergeability (`UNSTABLE`/`UNKNOWN`) |
| 3 | Agent threads still lack a human reply |
| 4 | `BEHIND` (restack) or restack permanently failed / transient retries exhausted |
| 5 | Fresh review but agent did not report “no new comments” yet |
| 6 | PR non-convergence timeout — give-up emailed + PR comment posted (idle-success uses exit **0**) |
| 7 | All agents in quota chain exhausted — give-up emailed + PR comment posted |
| 8 | Agent GitHub check failed to run (non-quota; see check output on PR) |
| 9 | Wait idle break — no PR activity with all agent quotas exhausted (`loop` continues) |
| 10 | Required CI failed — coding agent must fix and resume; no operator email (escalate only if unfixable) |
| 11 | Permanent merge block (`DIRTY`/`CONFLICTING`/`DRAFT`) — human intervention |
| 12 | A waiting protected environment could not be approved (`ERROR: ENVIRONMENT_APPROVAL_FAILED`) — the operator must approve it or grant this gh identity reviewer access |
| 13 | No review agent has shown itself within `AGENT_REVIEW_NO_AGENT_GRACE_S` (`ERROR: NO_REVIEW_AGENT_CONFIGURED`) — configure an agent, set the `agent-review-order`, `agent-reviewers` or `agent-review-enabled` properties, or skip the loop |
| 14 | The PR is on hold (`hold` posted `@coderabbitai pause`): `check`, `wait` and `loop` stop at once, no operator email, and `complete_ready` stays false until `release` |
| 15 | CI is not progressing (`loop`): `ERROR: CI_STUCK` names a check shown as pending although its job is done, with the run id, the job id and the `gh run rerun <run> --job <job> --repo <repo>` command; `ERROR: CI_PENDING_TIMEOUT` names the checks still pending past `AGENT_REVIEW_CI_PENDING_TIMEOUT_S`. The operator is emailed and the loop-stopped comment is posted |
| 16 | Human review requested (`check`, `loop`): reviewer handed the head to a human (Copilot `### 🔵 Needs a closer look` with `No open issues`), CI green, nothing unanswered, mergeable. Never an approval (`complete_ready=false`, `human_review_requested=true`, `human_review_summary` quotes the reviewer); `loop` prints `NOTE: AGENT_REVIEW_HUMAN_REVIEW_REQUESTED`, emails the operator, posts the loop-stopped comment (`HUMAN_REVIEW_REQUESTED`), and stops |
| 17 | No reviewer left (`loop`): CodeRabbit is off, nothing is waited on, and no enabled reviewer can be asked (each was asked and gave up on this head, is out of quota, or is not enabled), CI green and nothing unanswered, for `AGENT_REVIEW_NO_REVIEWER_STOP_S` seconds (default 120, `0` off). `loop` prints `ERROR: NO_REVIEWER_AVAILABLE` with the manual request command, emails the operator and posts the loop-stopped comment. Copilot asks that go unanswered `AGENT_REVIEW_UNANSWERED_ASKS_MAX` times (default 2) a day with no review seen mark it unavailable for the day (repository-helpers#1113) |
