# repository-helpers

[![CI](https://github.com/the-hcma/repository-helpers/actions/workflows/ci.yml/badge.svg)](https://github.com/the-hcma/repository-helpers/actions/workflows/ci.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE) ![Bash 5.x](https://img.shields.io/badge/bash-5.x-4EAA25?logo=gnu-bash&logoColor=white)

Bash helpers (and, for structured data, Python command line tools; see the language rule in `AGENTS.md`) for keeping repositories maintained: dependency update PRs, repository practice audits, agent review automation, systemd user services, and stacked PR workflow support (`gh-stack`; Graphite is retired).

Headline tools: **`dep-updater`** (one combined dependency PR), **`github-repo-lint`** (org repo practices audit), **secret scanning** (gitleaks via `scripts/dev/secret-scan` / CI), and **secret audit** (TruffleHog deep history via `scripts/secret-audit` — see [docs/secret-audit-trufflehog.md](docs/secret-audit-trufflehog.md)).

## Command-line tools

Run scripts from a clone of this repo (paths below are relative to the repo root). Most entry points accept `--help`.

| Tool | What it does |
| --- | --- |
| [`dep-updater`](#dep-updater) | One combined dependency update PR for one repo (or across org clones with `--all`) |
| [`dep-updater-batch-run`](#dep-updater-batch-run) | Daily `dep-updater --batch --all` + email report (systemd entry point) |
| [`desloppify`](#desloppify) | Local + CI diff-scoped code-quality ratchet via `desloppify` (canonical org helper) |
| [`github-repo-lint`](#github-repo-lint) | Audit / onboard org repos against practices (merge queue, workflows, …) |
| [`secret-scan`](#secret-scanning) | Local + CI gitleaks scan for leaked credentials (canonical org helper) |
| [`secret-audit`](#secret-audit-deep-scan) | TruffleHog deep scan (full git history); intake marker + periodic org sweep |
| [`audit-log-digest`](#audit-log-digest) | Daily email of org audit-log changes (rulesets, deploy keys, environments, secrets) and workflow-file commits |
| [`clu` container](#clu-container) | The timer fleet as one image: podman on a service host (home-warden first), Azure Container Apps Jobs later (billed only while running): `setup-clu-podman`, `clu-azure-deploy`, `clu-doctor` |
| [`setup-service` / systemd](#systemd--services) | Install and inspect optional daily user services |
| [`ship-and-review`](#wait-for-agent-review--ship-and-review) | Submit stack → wait for CI → agent review loop |
| [`start-development` / ship helpers](#development-workflow) | Worktrees, local CI gates, stack submit, CI wait |
| [`wait-for-agent-review`](#wait-for-agent-review--ship-and-review) | PR agent review loop (triage, quota fallback, operator email) |

### `dep-updater`

Creates **one combined dependency update PR** for a single repository (add `--per-package` for a stack with one PR per package) (or, with `--batch --all`, org repos from the GitHub API that have a local clone under configured scan roots). Supported ecosystems: npm/pnpm, Python (`pip`, `uv`, `poetry`, `pipenv`), Rust/Cargo, and GitHub Actions. Stacking follows the target repo’s `.github/stacking-tool` marker (`gh-stack` when absent; a leftover `graphite` marker is refused). npm, PyPI, and GitHub Actions releases newer than **9 days** are skipped unless the bump fixes a CVE. Work runs in a throwaway worktree under `--tmpdir` — the primary clone is not used for stack submit. **Discovery report (#918):** besides the ecosystems it updates, `dep-updater` lists every dependency-bearing file it finds in the tracked files (the `origin/main` tree when that ref exists, else `git ls-files`) (workflows, composite actions, Dockerfiles, Compose files, manifests at any depth, `.tool-versions` / `.nvmrc` / `rust-toolchain.toml`, `.pre-commit-config.yaml`, YAML under `deploy/`) and says for each whether this run scans it (`scanned`), would but the run excludes that ecosystem (`skipped`, `not_read_by_this_run`), is under a build-output, vendored or fixture directory (`excluded`, `excluded_directory_<name>`) or cannot yet (`unsupported`): every place that is not scanned is one `NOTE: DEP_PLACE_<STATUS>` line with `kind`, `path` and `reason`, never a silent skip, it is reported even when nothing else is detected, and `--report-json` carries them under `discovery.places`. A file list that cannot be read is `NOTE: DEP_DISCOVERY_UNAVAILABLE`. The places are compared with `.github/dependabot.yml` (`directory` and every `directories` item, globs honoured): `NOTE: DEPENDABOT_GAP ecosystem=... path=... dependabot_dir=...` for a manifest Dependabot does not watch, `NOTE: DEPENDABOT_ORPHAN ecosystem=... dir=...` for an entry whose directory holds no such manifest, `NOTE: DEPENDABOT_CONFIG_MISSING` when the file is absent and `NOTE: DEPENDABOT_CONFIG_UNREADABLE` when it cannot be read (in the JSON, `discovery.dependabot_config` is `ok`, `missing`, `unreadable` or `unavailable`, so no config and an unreadable file list differ from no mismatches, and `discovery.dependabot` is the array of cross-check rows, each with `result` (`gap` or `orphan`), `ecosystem`, `path_or_dir` and `dir`). Ecosystems the library does not classify (`gomod`, `terraform`, ...) are never reported as orphans. The JSON `discovery.ref` names the `origin/main` commit the discovery read (the report scan fetches again when it builds its worktree, so it can differ if `main` moved in between). A path git quotes (a tab, newline, double quote or backslash in the name) cannot be matched and is reported as `kind=unknown reason=git_quoted_path`. Known limit, report-only: a Cargo crate that is a workspace member only through a path dependency (no `members` entry) is shown as unsupported. **Test paths and excludes (#919):** a file under a `tests`, `test`, `corpus` or `examples` directory is `excluded` with reason `test_path_<name>` (the existing `fixtures` / `testdata` / build-output names keep `excluded_directory_<name>`), so a deliberately vulnerable fixture manifest is never bumped. A Cargo workspace member under such a directory is still scanned. A repository tunes this in `.github/dep-updater.yml` (read from `origin/main`): `exclude-paths` items (`- path: <glob>` and a required `reason:`, globs in Dependabot's syntax, a directory glob covers everything below it) are `excluded` with reason `excluded_by_config`, `NOTE: DEP_UPDATER_EXCLUDE_RULE` names each with its reason, and an item with no reason is still applied but reported (`NOTE: DEP_UPDATER_EXCLUDE_REASON_MISSING`); `include-paths` items bring a test path back, and an exclude wins over an include. Each `exclude-paths` item of a `dependabot.yml` entry applies under that entry's directory. `--include-tests` (or `DEP_UPDATER_INCLUDE_TESTS=1`, forwarded to every `--batch --all` child) scans `tests`, `test`, `corpus` and `examples` again; `fixtures`, `testdata` and build-output directories always stay skipped. The rules load before any scanner, so the nested npm project selection and the composite-action scan skip excluded paths too, and a root manifest an exclude rule names drops its ecosystem with `NOTE: DEP_UPDATER_ECOSYSTEM_EXCLUDED`. In `.github/dep-updater.yml` a flow list (`exclude-paths: [a/**]`) works but carries no reason, so it is reported as missing one. A Dependabot `exclude-paths` applies to every ecosystem, not only the entry's own (an excluded path's dependency files are never handled; other tools, such as `cargo clippy --fix` on a source file at that path, are not stopped by it). One known exception: the Rust pin scan still reads an excluded `Cargo.toml` (for example a `tests/Cargo.toml` that pins `serde = "=1.0.100"`), so an exact pin there can hold back a root bump of the same crate. As a last guard, the commit step refuses a staged dependency file (manifest, lockfile, Dockerfile, composite action) under a test path or in an excluded path (`ERROR: EXCLUDED_PATH_CHANGED paths=...`); source files and build-output directories are not guarded, and a Cargo manifest is exempt from the test-path default only (an exclude rule still blocks it). An exclude rule also applies to workflow files, and a rule on the project's own root manifest or lockfile drops that ecosystem; a rule that matches a file the ecosystem edits elsewhere (a Cargo workspace member) fails loudly at commit time, so name whole projects. A Cargo workspace member under `fixtures` or `testdata` is not blocked by the default (only an exclude rule blocks a Cargo manifest), so when the Rust updater propagates a dependency bump to every declaration it can update that member too; exclude it explicitly to make the bump fail loudly instead. A root path (`/` or `.`) in an exclude is rejected with `NOTE: DEP_UPDATER_EXCLUDE_RULE_INVALID`; name files or directories. After the scan tree is synced to a newer `origin/main` the rules are read again from it (scans and the commit guard use them, and a new rule is reported); the ecosystem drop is decided once, so a rule on a root manifest that lands in between fails loudly at commit time. An invalid `DEP_UPDATER_INCLUDE_TESTS` (not `0` or `1`) is an error. **Pre-commit pins (#918):** the `rev:` of every GitHub-hosted repo in a root `.pre-commit-config.yaml` (or `.yml`) is bumped like a GitHub Action: the newest tag that is newer and at least 9 days old, in the same PR, with the style of the pin kept (`v1.2.3` or `1.2.3`, quotes, trailing comment). A frozen pin (`rev: <sha>  # frozen: v1.2.3`, what `pre-commit autoupdate --freeze` writes) moves to the new tag's commit and comment. A `local` or `meta` repo, a non-GitHub host, a branch or a SHA with no frozen comment is never touched, and a nested config is reported as `unsupported` (`nested_pre_commit_config_not_scanned`). **Tool-version pins (#918):** `.python-version`, `.nvmrc`, `.tool-versions` and `rust-toolchain` / `rust-toolchain.toml` are read and reported, never rewritten: each pin is one `NOTE: TOOL_VERSION_PIN path=... tool=... value=...` line and one entry of `discovery.tool_versions` in `--report-json` (`path`, `tool`, `value`), and the place itself stays `unsupported` with reason `tool_version_pin_reported_not_updated`. A floating pin such as `3.12`, `v24` or `stable` has no patch to bump, and moving its minor or major changes the supported runtime, so that stays a decision for the repository. Only a regular file is read: a symlink (committed to `origin/main`, or in the work tree), a file with any symlink in its path (even one pointing back into the repository) and a file that cannot be read are `NOTE: TOOL_VERSION_UNREADABLE`, never a pin. Inside `dep_updater_discover_places` every `origin/main` read (the file list, `dependabot.yml`, the root `Cargo.toml`, the pre-commit symlink check and these files) uses the one commit `discovery.ref` names, so a fetch in between cannot make them disagree. The exclude rules (`.github/dep-updater.yml` and the `exclude-paths` of `dependabot.yml`) are loaded earlier, in their own step, from the ref as it was then; a rule that changes in between can still decide which of these files are read. A file that declares several versions (one per line in `.python-version`, several per line in `.tool-versions`) reports each one. **Dockerfile base images (#918):** every `FROM` image of a `Dockerfile`, `Dockerfile.*` or `*.Dockerfile` is reported as `NOTE: DOCKER_BASE_IMAGE path=... image=... tag=... digest=... kind=...` and under `discovery.docker_images` in `--report-json`, with `kind` `versioned` (`3.12-slim`), `pinned` (a digest and no versioned tag), `floating` (no tag, `latest`, `bookworm`), `variable` (`${BASE}`), `scratch` or `unparsed`. A newer **patch** tag of a `versioned` base image (same shape, same major.minor, at least 9 days old on Docker Hub) is written into the Dockerfile with the other updates; minor and major tags, digest-pinned, floating, variable and `scratch` images are only reported. A file is left alone, with a `NOTE: DOCKER_BUMP_SKIPPED` naming the reason, when the edit cannot be verified (the reference is not on one line, a heredoc delimiter the reader may misread, a byte order mark, a control character or NUL byte, a failed write or file listing). A file that cannot be read, or that has no `FROM`, is `NOTE: DOCKER_BASE_IMAGE_UNREADABLE`. **Nested projects (#918):** a second Python or npm project is not part of the run with no `--project`: discovery reports it (`nested_python_project_not_scanned`, `not_the_selected_npm_project`) and you run it by name with `--project <dir>` (for example `scripts/dep-updater --dir <repo> --project tools/skillguard`), which updates that project's uv or npm dependencies only, in a worktree of its own, with branches that carry the project name. Reading and updating the other unsupported kinds (Compose, deploy YAML, `version:` inputs of setup actions) is tracked in #918.

```bash
# Preview the plan (no git / worktree changes)
scripts/dep-updater --dry-run --dir /path/to/repo

# Apply updates for one repo (wait for CI + merge by default)
scripts/dep-updater --dir /path/to/repo

# One PR per package, stacked (the default is one combined PR; use this to bisect a failing bump)
scripts/dep-updater --per-package --dir /path/to/repo

# CVE-fix bumps only
scripts/dep-updater --security-only --dir /path/to/repo

# Org membership via GitHub API; run clones under scan roots (skips archived;
# skips private unless --include-private; logs org repos with no local clone)
scripts/dep-updater --batch --all --no-wait-ci --no-wait-merge
```

Useful flags: `--ecosystem npm|python|rust|gha|auto`, `--jobs N` (with `--batch --all`), `--report-json` (implies `--dry-run --quiet`), `--merge-via gh|merge-queue`, `--cleanup`, `--rebase`. See [Dependency Updates](#dependency-updates) for ecosystem policy details.

#### Parallel batch runs (`--jobs N`)

With `--batch --all`, `--jobs N` runs up to N per-repository `dep-updater --batch --dir <repo>` children at once; most of a repo's time is spent waiting on CI, merge polling and registry calls, so the daily batch no longer takes the sum of every repo's wait. The default follows the host: the core count capped at 4 (beyond that the children only queue behind the shared GitHub pacing gate). At a terminal the default is serial, because parallel children have no stdin and their interactive prompts (rebase, resume-CI gate) would silently take the non-interactive answer; an explicit `--jobs N` or `DEP_UPDATER_JOBS` is honoured with a NOTE. Set `DEP_UPDATER_JOBS=N` (a positive integer; anything else is an error, like `--jobs`) to change the default for a host, or pass `--jobs 1` for the serial, live-streamed run. Each repo's output is buffered and replayed in the original repo order, and the failure summary, the updates report, `worst_exit` and the Skipped (missing tooling) handling are folded in that same order, so the log markers `dep-updater-batch-run` parses and the exit status match a serial run. Differences to know about: output is not streamed (a repo's log appears once it and every repo before it finished), stdout and stderr of a repo are replayed as one stream on stdout, and TTY-only colour hints are not applied to replayed output. Ephemeral clones are made inside the workers, so they run in parallel too. Ctrl-C or TERM stops every worker and its in-flight commands and removes the buffers; clones that may still back a worktree are kept. Every `gh` call the children make passes the shared pacing gate (see "Shared GitHub API pacing" below), so they share one quota budget and one rate-limit backoff. Timing baseline: every run logs `[batch-all] TIMING repo=<name> status=<ok|failed|skipped> seconds=<n>` per repo and `[batch-all] TIMING total wall_seconds=<n> sum_repo_seconds=<n> jobs=<n> repos=<n>` (the ratio of the last two is the achieved speed-up), and appends one JSON line with the same numbers and per-repo results to `~/scratch/repository-helpers/dep-updater-batch-timings.jsonl` (`DEP_UPDATER_TIMINGS_FILE` overrides the path; set it empty to disable). Compare `--jobs 1` and `--jobs N` runs from that file.

#### Low-disk preflight

`--batch --all` checks free space under its temp directory (`--tmpdir` when given, else `$TMPDIR`, else `/tmp`, and `$TMPDIR` as well when `--tmpdir` points elsewhere) before it creates the clone root. Below `DEP_UPDATER_MIN_FREE_MB` (a positive integer of at most nine digits, default 3072) it logs one `ERROR: LOW_DISK_SPACE path=... free_mb=... required_mb=...` line and stops before any clone, worktree or PR exists; `dep-updater-batch-run` puts that line at the top of its email. A repo whose log shows `No space left on device` is reported with the root cause `LOW_DISK_SPACE` instead of a downstream symptom such as an empty CI status. It checks again before each repository is started, the first one included (`batch_all_disk_guard`, #1136, under the temp directory, `$TMPDIR` and `$HOME`, where the clu tool caches grow), because workers run side by side and each makes a clone, a worktree and its installs: once the free space is below the same floor, no further repository starts, the running ones finish, each repository not started is listed as failed (`not started, free disk space below the floor`), and the run exits non-zero.

### `dep-updater-batch-run`

In service mode, this entry point runs `git fetch`, then `dep-updater --batch --all`, and sends an SMTP report. `--print` writes the report to stdout instead; it skips SMTP and the batch run. Configure `~/.config/dep-updater.env` from `etc/dep-updater.env.example`.

```bash
# Report-only (no batch, no SMTP)
DEP_UPDATER_BATCH_SCAN_ROOT=/path/to/repos scripts/dep-updater-batch-run --print

# Full daily worker
systemctl --user start dep-updater.service
tail --follow=name --retry ~/scratch/repository-helpers/dep-updater-batch.log
```

### `github-repo-lint`

Audits GitHub repositories against org conventions: `protect-main` + classic `main` protection, GitHub merge queue wiring, branch cleanup workflows, release-age policy (Dependabot cooldown / pnpm `minimumReleaseAge`), license / CODEOWNERS / cursor rules, stacking-tool marker, uv CVE workflow, and more. `--suggest` prints remediation hints; `--apply-fix` repairs supported GitHub settings and can queue candidate workflow PRs from the target clone.

```bash
# Current clone (when run inside a git repo, a linked worktree included, with a GitHub remote): the repository is
# taken from `upstream` when the clone has one (its `origin` is then a fork), else from `origin`, and the first line
# says so (`inferred repo OWNER/NAME from <cwd>`). An explicit --repo, --org or --all wins (with --org the clone is not
# inferred). `--apply-fix` outside a clone, or with --org and no --repo or --all, is refused and asks for --repo, so it
# never falls through to the whole org.
scripts/github-repo-lint --suggest

# One repo by slug
scripts/github-repo-lint --repo OWNER/NAME --suggest

# New-repo onboarding checklist (strict expectations + SUGGEST hints)
scripts/github-repo-lint --new-repo --repo OWNER/NAME

# Every repo in the org
scripts/github-repo-lint --all --org the-hcma --suggest

# Repos are audited concurrently by default (min(cores, 4); identical report and exit status; see "Parallel audits" below)
scripts/github-repo-lint --all --org the-hcma --compact
# Force a serial audit
scripts/github-repo-lint --all --org the-hcma --compact --jobs 1

# Repair supported settings (+ candidate workflow stack when run from the clone)
scripts/github-repo-lint --repo OWNER/NAME --apply-fix

# Repair only some groups, or leave the named groups unchanged
scripts/github-repo-lint --repo OWNER/NAME --apply-fix --only settings,candidate-files
scripts/github-repo-lint --repo OWNER/NAME --apply-fix --skip ruleset,classic-protection

# Print the exact gh api commands and the rendered candidate files; write nothing
scripts/github-repo-lint --repo OWNER/NAME --apply-fix --print --only settings,candidate-files

# Daily compliance email over org repos from the GitHub API (systemd / cron entry)
scripts/github-repo-lint --enforcer
```

Requires an authenticated `gh` CLI and `jq`. Merge-queue-only subset: `scripts/check-merge-settings` (same flags, `--merge-only` behavior). Full check table: [github-repo-lint checks](#github-repo-lint-checks).

#### Files-only mode and exceptions (#912)

`scripts/github-repo-lint --files-only --repo OWNER/NAME` runs only the checks that read repository files (workflows, agent rules and shims, `AGENTS.md`, `dependabot.yml`, `.gitignore`, CODEOWNERS and the licence) and no setting, ruleset, protection rule, label or ledger. With the branch overlay (`GITHUB_REPO_LINT_LOCAL_TREE`) it reads the committed checkout, so `github.token` is enough. The composite action [`actions/repo-lint-files-only`](actions/repo-lint-files-only/README.md) runs it in a consumer's CI so a violation cannot merge, and the full audit stays on the daily monitor and on `--strict-onboarding`. The `ci.yml` `merge_group` wiring is required only with `--strict-onboarding` (which the action passes), because only the full audit can read the ruleset to tell whether a repository uses the merge queue or is on a plan without rulesets; such a repository records an exception for `graphite-merge-queue`. It is read-only: not with `--apply-fix` or `--merge-only`.

A repository records a reviewed deviation in `.github/repo-lint-exceptions.yml`, one entry per check (`check`, a required `reason`, an optional `review-by` date). An excepted check prints `EXCEPTED: <repo>: <check>: <reason>` and is not run, so `--apply-fix` skips it and `--dry-run` plans nothing for it; `pre-pr-checks` reads the committed branch copy. After the `review-by` day the entry fails as `EXCEPTED (expired)` and the check runs again, and an id that matches no check fails. The check id is the check function without `rp_check_`, underscores written as hyphens (`tmp-layout-ci`). The file works for settings checks as well as file checks, for example `protect-main-ruleset`. Under `--files-only` an exception for a settings check is not looked at (the full audit reports its expiry). An entry may add `finding: <id>` to except one finding inside a check, so the check's other findings keep running: today `codeowners-review` under `classic-main-protection`, `protect-main-ruleset` and `release-protection`, so one entry per check covers a repository that gates on CI and the merge queue instead of an approval (the ids are listed in `rp_finding_registry` in `scripts/lib/repo-practices-exceptions`; an id that is not listed fails). It prints `EXCEPTED: <repo>: <check>/<finding>: <reason>` once for every active entry of a check that ran, whether or not the finding came up (so a passing audit is never reused while one is active), `--apply-fix` leaves the excepted setting as it is (CODEOWNERS review stays as configured) while it repairs the check's other settings, it expires on `review-by` like a whole-check entry (the finding is reported again and the repository fails), and an entry with no `finding` still excepts the whole check. One file or one line is not supported yet (repository-helpers#1112).

#### Parallel audits (`--jobs N`)

`--jobs N` audits up to N repositories at once. The default is parallel: the host core count capped at 4, because beyond that the workers only queue behind the shared pacing gate (the 100 ms call spacing, not the worker count, bounds throughput). Set `GITHUB_REPO_LINT_JOBS=N` (a positive integer; anything else is an error, like `--jobs`) to change the default for a host (for example in the systemd unit or workflow env), or pass `--jobs 1` for a serial audit. Each repository's output is buffered and replayed in the original repo order and the `--compact` report is built from the same per-repository results, so the report, the failure summary and the exit status match a serial run (verified byte-identical on the real org). Differences to know about: output is not streamed (nothing prints until all workers finish), each repo's stdout is printed before its stderr, TTY-only colour hints are not applied to replayed output, and per-process caches (for example SHA lookups) are repeated per worker so API volume is somewhat higher. `--apply-fix` always runs serially, and an unwritable `TMPDIR` falls back to a serial audit. Ctrl-C or TERM stops the workers and removes the buffers. Every `gh` call the workers make passes the shared pacing gate (see "Shared GitHub API pacing" below), so the workers share one quota budget, one minimum call spacing and one rate-limit backoff instead of each pacing alone.

#### Shared GitHub API pacing

Every GitHub call made through `github_api_exec_with_rate_limit_retry` (all of `scripts/lib/repo-practices`, the agent-review loop, `scripts/gh-api`) first passes `github_api_pace_gate`, which coordinates every process on the host through one state directory (`~/scratch/repository-helpers/github-api-state` by default): a shared `blocked_until` that any caller's rate-limit wait raises, the last observed core quota (read from real response headers, because `GET /rate_limit` reports a wrong core figure on some accounts), a minimum spacing between call starts, and a call counter. The gate stops at a quota reserve and waits for the real reset instead of failing, and it fails open with one NOTE if the state directory or lock is unusable. The lock is `flock` where available (Linux) with an atomic `mkdir` fallback. Environment: `GITHUB_API_PACING=0` disables the gate, `GITHUB_API_STATE_DIR` relocates the state, `GITHUB_API_MIN_INTERVAL_MS` (default 100), `GITHUB_API_QUOTA_RESERVE` (default 200) and `GITHUB_API_QUOTA_TTL_S` (default 30) tune it, and `GITHUB_API_PACE_LOCK=mkdir` forces the portable lock even where `flock` exists. Calls that are not `gh api`/`gh pr` (`gh auth status`, `gh stack`) are not paced.

### Desloppify

Code-quality gating, required in every repository ([#1037](https://github.com/the-hcma/repository-helpers/issues/1037)), uses [`desloppify`](https://pypi.org/project/desloppify/), wrapped by the canonical library `scripts/lib/ci-desloppify` (copied into consumer repos as `.github/ci/desloppify`; `github-repo-lint` compares the copy and `--apply-fix` queues it). By default it runs in diff-scoped `ratchet` mode — comparing open T3/T4 findings on changed files between `DESLOPPIFY_BASE` (default: merge-base with `origin/main` or `main` locally, `pull_request.base.sha` in CI) and `HEAD` — so repositories can adopt it without a large upfront cleanup.

```bash
# Run the ratchet locally against the current repo or another clone
scripts/dev/desloppify
scripts/dev/desloppify /path/to/other-repo

# Full-repo scan with objective profile
scripts/dev/desloppify --mode full --profile objective /path/to/other-repo

# Consumer repos that adopted the CI wrapper
bash .github/ci/desloppify
```

`ci-desloppify` pins an exact PyPI release (`ci_desloppify_version`), installs it into an isolated cached virtualenv under `~/.cache/repository-helpers/venvs/desloppify-<ver>` via `uv` (with `python3 -m venv` fallback), auto-detects every language of the pinned tool (30, see `ci_desloppify_lang_table`) from marker files (`pyproject.toml`, `package.json`/`tsconfig.json`, `Cargo.toml`, `Package.swift`) and from source files by extension, and by shebang for a file with no extension (a shell script with no `.sh` is bash, `pwsh` is powershell; the plugins find files by extension only, so such a language is scanned from a staged copy whose findings are mapped back to the real names). It emits a `SKIPPED:` notice with exit 0 only when the repository or the diff holds no code in any supported language; a scan that reads zero files of a language the tree holds fails with `ERROR: DESLOPPIFY_NO_FILES_SCANNED` (the TypeScript plugin reads `.ts` and `.tsx` only, so a diff of `.mts` or `.cts` files alone is skipped, and a language scanned from a staged copy does not see its project config such as `pyproject.toml`), and a bash scan without `shellcheck` fails with `ERROR: DESLOPPIFY_TOOL_MISSING`. Per-repo overrides live in `.github/ci/desloppify.json` (`mode`, `profile`, `min_tier`, `excludes`, `ignored_detectors`, `allowlist`, `languages`) so consumer repos never need to modify `.github/ci/desloppify`. A `languages` entry must be one of the pinned tool's languages (the error lists them), and `min_tier` must be `T1` to `T4`; anything else fails the gate. `ignored_detectors` replaces the default list (`orphaned`, `test_coverage`, `untested`, `stale_exclude`) instead of extending it. In ratchet mode the base is compared at its merge-base with the head (so a base branch that moved on does not report old findings as new), languages are detected from the head snapshot when `DESLOPPIFY_HEAD` is set (the `.github/ci/desloppify.json` config is still read from the current checkout, which is the head in CI), and findings are matched by desloppify's own id (`<detector>::<file>::<name>`, with the file following a rename) and only fall back to the summary text when there is no id. Installing into the cached venv takes a per-version lock (`CI_DESLOPPIFY_LOCK_WAIT_S`, default 600 seconds). The gate refuses any `.desloppify/config.json` in a scanned tree, tracked or not, and only the cached venv with the `treesitter` extras is used (a `desloppify` already on `PATH` is ignored).

`pre-pr-checks` always plans a `desloppify` job (escape hatch: `PRE_PR_CHECKS_SKIP=desloppify`); a repository that has not added `.github/ci/desloppify` yet is gated by the helpers clone's canonical wrapper. Rollout for an existing repository: `scripts/github-repo-lint --repo OWNER/NAME --apply-fix` queues the wrapper, the `ci.yml` job comes from `ci-desloppify-job.snippet`, and ratchet mode keeps the entry cost low because only changed files are judged. `github-repo-lint` warns when the `ci_desloppify_version` pin falls behind the newest eligible PyPI release (`scripts/lib/ci-desloppify-policy`, 9-day release-age gate); bump it by hand; the standard PR CI job template is `scripts/lib/repo-practices-workflows/ci-desloppify-job.snippet` ([#925](https://github.com/the-hcma/repository-helpers/issues/925)).

### Secret scanning

Org secret detection is **gitleaks**, wrapped by the canonical library `scripts/lib/ci-secret-scan` (copied into consumer repos as `.github/ci/secret-scan` and synced via `github-repo-lint`). CI runs it on every PR as a post-push triage job; it is **not** currently a required merge-queue status check.

Run the same logic locally before you push (installs gitleaks under `~/.cache/repository-helpers/bin` when needed):

```bash
# This repo (or pass another clone path as the first argument)
scripts/dev/secret-scan
scripts/dev/secret-scan /path/to/other-repo

# Consumer repos that adopted the CI wrapper
bash .github/ci/secret-scan
```

The gitleaks tarball download is verified against a hardcoded SHA-256 (`ci_secret_scan_sha256`, one per platform, from the release's `gitleaks_<ver>_checksums.txt`) before extraction — a swapped or tampered asset fails loudly. On a version bump, refresh the version **and** all `ci_secret_scan_sha256` platform entries (linux/darwin/windows × x64/arm64); `github-repo-lint` flags a stale pin.

Optional env: `GITLEAKS_BASE` / `GITLEAKS_HEAD` for a PR-diff scan, `GITLEAKS_VERSION` to override the pinned version (checksum check is then skipped), `CI_SECRET_SCAN_BIN_DIR` for a custom install path (defaults to `/usr/local/bin` on Unix, `~/.cache/repository-helpers/bin` on Windows). On a leak, the helper prints `ERROR: SECRET_SCAN_LEAK` with rotate / branch-quarantine guidance — do not push and hope CI catches it.

`pre-pr-checks` / `submit-stack` / `ship-and-review` run this scan as a planned job when `.github/ci/secret-scan` or `scripts/dev/secret-scan` exists (escape hatch: `PRE_PR_CHECKS_SKIP=secret-scan`). CI `secret-scan` still runs after push for triage. Full-history / intake / periodic deep scans (TruffleHog) are [#509](https://github.com/the-hcma/repository-helpers/issues/509) — now implemented as `scripts/secret-audit` (see below).

### Secret audit (deep scan)

Full git history and org-wide sweeps use **TruffleHog** via `scripts/secret-audit` (see [docs/secret-audit-trufflehog.md](docs/secret-audit-trufflehog.md)). After a **clean** scan, `--write-marker` records intake in a **host-local ledger** (`~/scratch/repository-helpers/secret-audit-intake.json` — not a git file; disposable, regenerated by the nightly sweep). `github-repo-lint` reads that ledger locally: a missing, stale, or corrupt entry FAILs `--new-repo` / `--strict-onboarding` (#575); CI runs (no ledger on the runner) skip the check. The daily timer **does** maintain the ledger.

```bash
scripts/secret-audit --repo OWNER/NAME
scripts/secret-audit --repo OWNER/NAME --write-marker
scripts/secret-audit --all --org the-hcma --include-private
```

Automation always passes `--no-update` to TruffleHog. Installs must match the pinned release (`3.97.0`); a mismatched on-PATH binary is replaced from GitHub releases after checksum verification. On leaks: `ERROR: SECRET_AUDIT_LEAK` — rotate credentials; never record a clean intake.

Daily timer (optional): `scripts/setup-secret-audit` installs `secret-audit.service` (05:00) running `scripts/secret-audit-batch-run` (org sweep + summary email; finding details stay on the host under `secret-audit-runs/`). The sweep never writes markers, so it leaves local clones clean. Org sweeps skip archived repos; set `SECRET_AUDIT_REPORT_TO` in `~/.config/secret-audit.env` (see `etc/secret-audit.env.example`) or reuse `DEP_UPDATER_REPORT_TO`.


### Audit-log digest

`scripts/audit-log-digest` emails one digest a day (repository-helpers#1049, part 2; part 1 is the release-protection check of `github-repo-lint`). It lists, since the last delivered digest (else for the last 24 hours, `AUDIT_LOG_DIGEST_WINDOW_H`; resuming looks at most 14 days back and says so when it cuts the window; `--window-hours` is a one-off look-back that does not move the saved point), the ruleset and branch-protection changes, the deploy key changes and the environment protection and secret changes of the org audit log, and the workflow-file commits on each repository's default branch (by commit date: a merge that brings in older-dated workflow commits may not show). A workflow-file edit is a commit, not an audit-log event, so that group is read from the commits of each repository (`.github/workflows`). Every group is listed, with `none` when it is empty, and the number of audit-log events no group shows is stated. Times are America/New_York with UTC in parentheses.

The audit log needs a token only an **org owner** can create: a classic token with the `read:audit_log` scope, on an org of an Enterprise Cloud plan. Put it in `~/.config/audit-log-digest.env` (mode 600) as `AUDIT_LOG_DIGEST_TOKEN` (see `etc/audit-log-digest.env.example`); it is used for the audit-log calls (and, after a 404, one read of the org's plan) only and is never printed, logged or emailed. The first line of every email says whether the token works: `Audit log access: OK`, or one `NOTE: AUDIT_LOG_NOT_CONFIGURED` (no token set; a clean exit), one `AUDIT_LOG_TOKEN_REJECTED` (401, expired or revoked), `AUDIT_LOG_UNAVAILABLE` (404 and the org's plan, which GitHub shows only to an owner's token that also has the `admin:org` scope (a fine-grained token needs the organization Administration read permission), so the `read:audit_log` token alone does not show it, is free or team: only Enterprise Cloud orgs have an audit log; a note, a clean exit), `AUDIT_LOG_ACCESS_DENIED` (403, or 404 with no free or team plan shown to the token: not an owner's token, a missing scope, SSO not authorized for the org, or a free or team org whose token cannot show its plan, which is the usual case for a token with only `read:audit_log`, so the fix there is to unset the token) or `AUDIT_LOG_READ_FAILED` line naming the fix, so a dead token is never read as a quiet day. For a rejected, denied or failed read the run exits 1, the subject says `FAILED` and the workflow-file commits are still listed. The audit log is read in full for the window and sorted client-side by `action`, never with a server-side `action:` filter, because some filters (for example `repo.add_deploy_key`, `repo.actions_enabled`) are rejected by the API.

```bash
scripts/audit-log-digest --print                  # placeholder line only: makes no API call and sends nothing
scripts/audit-log-digest --org the-hcma --window-hours 48
scripts/setup-audit-log-digest                    # install the daily 11:00 UTC user timer
```

### Development workflow

| Script | Purpose | Typical invocation |
| --- | --- | --- |
| `scripts/dev/approve-pending-deployments` | Approve WAITING GitHub environments (`github-repo-lint`) | `scripts/dev/approve-pending-deployments --pr <n>` |
| `scripts/dev/check-signed-commits` | Fail when GitHub does not report every PR commit as verified; part of the required CI check | `scripts/dev/check-signed-commits --repo OWNER/NAME --pr <n> --head <sha>` |
| `scripts/dev/desloppify` | Run the canonical `desloppify` quality gate locally (ratchet or full mode); forwards unrecognized options, non-wrapper `--mode`/`--profile` values, extra positional args, and bare non-directory subcommands to the next `desloppify` on `PATH` (or fails naming the wrapper). Wrapper-only forms (such as bare `--help` or an existing directory with only wrapper flags) still run the wrapper; omit `scripts/dev` from `PATH` for unambiguous CLI resolution (#1010) | `scripts/dev/desloppify [--mode full] [repo_dir]` |
| `scripts/dev/post-pr-submission-checks` | Poll required checks; print agent-friendly failure logs; re-run a run whose runner was never acquired within a budget (`CI_RUNNER_RERUN_MAX`, repository-helpers#922) | `scripts/dev/post-pr-submission-checks --pr <n>` |
| `scripts/dev/pre-pr-checks` | Detect-first local CI (shellcheck, tests, Python/TS/Rust when present; secret-scan, `desloppify`, and `e2e-smoke` when the repo ships the wrapper; CodeRabbit CLI review when `cr` is installed) | from `.worktrees/<stack>-wt`: `scripts/dev/pre-pr-checks` |
| `scripts/dev/coderabbit-cli-review` | Optional pre-push review with the CodeRabbit CLI (`cr`): own allowance, findings fail (or are answered with a logged `--decline`), each head once (max 2 per branch), a connection error is retried once and then skipped, never `--use-credits`; also the `coderabbit-cli` job of `pre-pr-checks` when `cr` is installed | `scripts/dev/coderabbit-cli-review` (after committing) |
| `scripts/dev/model-review` | Pre-push review by a model other than the author: findings gate (logged `--decline`), each head once, incremental, at most 8 heads per branch; also the `model-review` job of `pre-pr-checks` when a reviewer command is available. `--focus simplify` asks instead for a simplification pass (net less code: overdefensive checks, one-time helpers, redundant tests) with its own state, run by hand; an empty pass is clean | `scripts/dev/model-review` (after committing); `scripts/dev/model-review --focus simplify` |
| `scripts/dev/start-development` | Prune/sync; create or resume a stack worktree. `--refresh` exits 1 with `ERROR: REFRESH_FETCH_FAILED` when the fetch of `main` fails; a branch whose tip has not moved since it was created, less than a day ago (`START_DEVELOPMENT_EMPTY_BRANCH_GRACE_S`, `0` turns it off), is not swept as merged by the no-PR rules (a MERGED or CLOSED PR, a `dep-updates/*` branch with no PR and an unreadable reflog are still cleaned up) | `scripts/dev/start-development --worktree my-change --no-interactive` |
| `scripts/dev/submit-stack` | Register the branch as a gh stack, refuse a branch whose PR is already queued, `pre-pr-checks` → stack submit → CI wait | `scripts/dev/submit-stack` |
| `scripts/dev/merge-stack` | Land a PR through the merge queue: `gh stack merge` for a stacked PR, `gh pr merge --auto` when the base branch has a merge queue, `--auto --squash` with auto-merge only, a direct `gh pr merge --squash` with neither, only when the PR targets the default branch, is confirmed not to be in a stack, and is `CLEAN` with every check green (`--allow-no-checks` for a repository with no CI) (a refusal otherwise, or for a `graphite` marker). Refuses unverified commits, using the signature check from `main` (#929). Refuses a PR (or any open PR of its stack) with an unresolved review thread (`--allow-unresolved-threads` overrides, #936), and one whose current head has no clean review from any enabled agent reviewer, naming the `wait-for-agent-review loop --pr <n>` command and failing closed when the review state cannot be read (`--allow-pending-agent-review` overrides, #967) | `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n> [--wait]` |
| `scripts/dev/with-tmp-layout` | Run a command with its temp files under `$TMPDIR/<project>/<branch>/<tool>` (detached HEAD: `detached-head/<sha>`): test tools are removed after a passing run and kept after a failing one, uv and pnpm caches are kept, and marked directories older than 3 days (`TMP_LAYOUT_RETENTION_DAYS`) are swept at the next run; `run-tests` uses the same layout; consumer CI reaches it through the composite action [`actions/setup-tmp-layout`](actions/setup-tmp-layout/README.md) (#832) | `scripts/dev/with-tmp-layout pytest -- uv run pytest` |

Never implement on the primary clone — always `cd` into the stack worktree first. See [Development](#development).

### Other helpers

| Script | Purpose |
| --- | --- |
| `scripts/check-lockfile-drift` | Compare lockfiles to registry constraints (safe throwaway worktree) |
| `scripts/check-merge-settings` | Thin wrapper: merge + GitHub MQ checks only |
| `scripts/check-token-expiry` | Preflight a CI environment PAT's expiry; warn before CI starts failing |
| `scripts/lib/github-app-auth` | Run the timer jobs under an org GitHub App installation token, key from a local file or Azure Key Vault ([docs/github-app-auth.md](docs/github-app-auth.md)) |
| `scripts/gh-api` | Throttled `gh` passthrough for agent flows (primary/secondary rate-limit backoff) |
| `scripts/grandfather-pnpm-release-age` | One-time pnpm `minimumReleaseAge` / exclude cutover for existing lockfiles |
| `scripts/on-deploy` | Example deploy hook; consumer repos implement their own |
| `scripts/trigger-agent-review` | Request a review from the configured agent profile (`--confirm-clean` asks CodeRabbit for a full review of an already-reviewed head; `check` / `status` report `last_reviewed_sha`, an object-based hint rather than a verdict that must be read together with `head_reviewed`, and `head_reviewed_by`, the agent whose review is on the head) |

Shared libraries live under `scripts/lib/` (`agent-review`, `ci-secret-scan`, `on-deploy-deps`, `release-age-defaults`, `repo-practices`, `runner`, …).

**`scripts/gh-api`** wraps a one-off `gh` call in the shared GitHub rate-limit backoff (`scripts/lib/github-api-rate-limit`): it reads `Retry-After` / `X-RateLimit-Reset`, sleeps until reset, and emits `NOTE: GITHUB_RATE_LIMIT_*` breadcrumbs — the same logic `wait-for-agent-review` / `github-repo-lint` use internally, so ad-hoc agent calls (`gh api`, `gh pr view`, posting a reply) survive a tripped secondary limiter instead of 403'ing. Args, stdin, stdout, and the exit code (including `125` for quota-intact fail-fast) pass straight through. Interactive `gh` (`auth`, prompts, `--web`) is rejected; `scripts/gh-api -- …` opts a non-listed subcommand in. Tune with `GITHUB_API_RATE_LIMIT_MAX_RETRIES`, `GITHUB_API_RATE_LIMIT_MAX_WAIT_S`, `GITHUB_API_RATE_LIMIT_QUOTA_INTACT_FAIL_FAST`, `GITHUB_API_SECONDARY_RATE_LIMIT_BACKOFF_S`, `GITHUB_API_ATTEMPT_TIMEOUT_S` (per-attempt cap, default 300s; a hung read is cut off and retried, a mutation is never repeated) (`scripts/gh-api --help`).

### Systemd / services

| Script | Purpose |
| --- | --- |
| `scripts/setup-github-repo-lint` | Install `github-repo-lint` enforcer unit + timer |
| `scripts/setup-service` | Install worktree-aware `dep-updater` systemd user unit + timer |
| `scripts/show-services` | Read-only status of all service templates in this repo |

```bash
scripts/setup-service --status
scripts/setup-github-repo-lint --status
scripts/show-services
```

### `clu` container

clu (after the Tron program that keeps the Grid in order) is the timer fleet in one container image: `audit-log-digest`, `github-repo-lint`, `secret-audit` and `dep-updater`. The image runs one job and exits, so the scheduler is the only thing awake between runs: systemd timers on a podman host, Container Apps Jobs on the Consumption plan in Azure (billed only while a job runs). Both authenticate as an org GitHub App installation, so no personal token is needed for the jobs themselves (the one exception is the audit-log digest's org audit-log section, which still needs an org owner's `read:audit_log` token and is omitted without it) ([docs/github-app-auth.md](docs/github-app-auth.md), #958).

Where it runs:

- **home-warden** ([the-hcma/home-warden](https://github.com/the-hcma/home-warden)) is the first service host. home-warden installs clu there with `scripts/setup-clu-podman` and owns the host side (the App key file, the env file, the state directory, the SMTP relay and the service-host guard). This repository owns the image, the installers and the docs.
- **Azure** is the next target, with the same image and configuration: `scripts/clu-azure-deploy` and `deploy/azure/main.bicep`. Nothing has been deployed there yet.

| Piece | What it is |
| --- | --- |
| `container/Dockerfile` | Two targets: `light` (default; the three report jobs) and `full` (adds node, corepack, uv, rust and the `gh stack` extension for `dep-updater`) |
| `scripts/clu-entrypoint` | Runs one job (`audit-log-digest`, `github-repo-lint`, `secret-audit`, `dep-updater`) or `doctor`, `version`, `shell` |
| `scripts/setup-clu-podman` | Host-generic podman installer: one service and one timer per job, `--instance` for a second org or scope, a service-host guard, `--print` to preview, `--uninstall`, `--status` |
| `scripts/clu-azure-deploy` | Deploys the Bicep stack (Container Apps Jobs, user-assigned identity, Key Vault, Azure Files) and stores the App key in the vault |
| `scripts/clu-doctor` | Probes the App's permissions and lists the repositories in scope (`clu doctor`) |
| `etc/clu.env.example` | The configuration template for podman (`CLU_ORG`, `CLU_INCLUDE_PRIVATE`, `CLU_INCLUDE_REPOS`, `CLU_EXCLUDE_REPOS`, SMTP) |

Quick start on a podman host (the full walkthrough, the App creation steps and the cutover from the bare-metal timers are in [docs/clu.md](docs/clu.md)):

```bash
install -m 600 etc/clu.env.example ~/.config/clu.env   # then edit CLU_ORG and the SMTP relay
scripts/setup-clu-podman --app-key-file /var/lib/repository-helpers/app-key.pem --print
scripts/setup-clu-podman --app-key-file /var/lib/repository-helpers/app-key.pem
scripts/setup-clu-podman --status
```

The image is published to GHCR by `.github/workflows/container.yml` as `ghcr.io/the-hcma/repository-helpers/clu` and `.../clu-full`. Both packages are public, so a host (tron pulls them) and the Azure jobs need no registry credentials; GitHub creates a new package as private, so make it public once after its first publish from `main`, and until then a host needs `podman login ghcr.io`.

### Upcoming

Tracked work that extends the tools above (not shipped yet):

| Issue | What it will add |
| --- | --- |
| ~~[#509](https://github.com/the-hcma/repository-helpers/issues/509)~~ | **Shipped:** TruffleHog deep secret audit (`scripts/secret-audit`), host-local intake ledger ([#573](https://github.com/the-hcma/repository-helpers/issues/573)), lint check, systemd timer — see [docs/secret-audit-trufflehog.md](docs/secret-audit-trufflehog.md). |

### `wait-for-agent-review` / `ship-and-review`

After CI is green, `wait-for-agent-review` drives the PR review loop (CodeRabbit, Copilot, Bugbot, humans): reply-before-resolve triage, quota fallback, early complete when nothing is outstanding, and operator email. It does **not** self-approve. Configure `~/.config/agent-review.env` from `etc/agent-review.env.example`.

```bash
scripts/wait-for-agent-review loop --pr <n>
scripts/wait-for-agent-review check --pr <n>
scripts/wait-for-agent-review complete --pr <n>   # emails operator when complete_ready
scripts/wait-for-agent-review hold --pr <n>       # pause CodeRabbit while a series of fix pushes is made
scripts/wait-for-agent-review release --pr <n>    # resume it: one review of the whole series (loop exit 14 = held)
```

`scripts/dev/ship-and-review` runs the full ship path: `pre-pr-checks` → stack submit → CI wait (approves WAITING environments on the operator’s behalf) → `wait-for-agent-review loop`.

```bash
scripts/dev/ship-and-review
scripts/dev/ship-and-review --no-submit --pr <n>   # PR already open
```

## Daily Services

This repo ships two optional systemd user services. They are separate on purpose: dependency updates can create PRs, while repository-practices monitoring only reports compliance drift and points to the explicit `--apply-fix` remediation command.

| Service | Script | Schedule | Purpose |
| --- | --- | --- | --- |
| `dep-updater.service` | `scripts/dep-updater-batch-run` | 03:00 daily | Create/update dependency PRs for org repos with local clones and email the run report. |
| `github-repo-lint.service` | `scripts/github-repo-lint` | 04:00 daily | Monitor org repos (GitHub API; default `the-hcma`) and email the repository-practices report. |

`dep-updater.service` is the automation worker. It fetches every local clone under the scan root, runs `dep-updater --batch --all` (org API membership + local checkouts), streams the run to `~/scratch/repository-helpers/dep-updater-batch.log`, and sends a success, failure, or timeout report by email. When updates are created, the report lists them from structured JSON; when none are created, it says so explicitly. Org repos with no local clone appear under **Skipped (no local clone)**.

`github-repo-lint.service` is the compliance monitor. It discovers repositories from the GitHub org API (`orgs/<ORG>/repos`, default `the-hcma`; same source as `github-repo-lint --org the-hcma --all`), runs strict repository-practices checks for each one, emails the daily report, and exits non-zero when any repository fails. It does not apply repairs automatically. Local scan-root clones are not required for the audit (only for some `--apply-fix` workflow stacks).

Install or inspect them from this repository:

```bash
cp etc/dep-updater.env.example ~/.config/dep-updater.env
chmod 600 ~/.config/dep-updater.env

scripts/setup-service
scripts/setup-service --status

scripts/setup-github-repo-lint
scripts/setup-github-repo-lint --status

scripts/show-services
```

`github-repo-lint` (no args) reuses `~/.config/dep-updater.env` for SMTP by default. Use `~/.config/github-repo-lint.env` when you need a different org (`GITHUB_REPO_LINT_ORG`), include-private, or report settings.

`scripts/show-services` prints a read-only summary of every systemd service template in this repo, including installed status, active/enabled state, timer next run, configuration files, log tail commands, and setup command.

See [docs/SYSTEMD.md](docs/SYSTEMD.md) for service configuration, logs, timers, and manual trial runs.

## Dependency Updates

Invocation and flags: [`dep-updater`](#dep-updater) / [`dep-updater-batch-run`](#dep-updater-batch-run). A plain `dep-updater --dir <repo>` opens **one combined PR** (one CI run, one review, one deploy); `--batch` is still accepted and means the same. `--per-package` stacks one PR per package, which is only worth it to bisect a failing bump: on a uv repository it can open dozens of PRs (transitive packages included) and exhaust the hourly GitHub API quota. A failing major bump blocks the whole combined PR, so rerun with `--per-package` or fix that package first. `dep-updater-batch-run` and `--batch --all` are unchanged: they already opened one combined PR per repository. Supported ecosystems and policy defaults:

- **npm / pnpm:** reads `package.json`, lockfiles, and workspace config. Exact pins are updated in place; workspace, local, file, link, and git refs are skipped.
- **pnpm transitive packages:** a pnpm lockfile's packages that `package.json` does not name are updated lockfile-only inside their parents' ranges (one `dep-updates/npm-transitive` PR, or part of the batch PR), under the same release-age gate; a transitive advisory with a patched version is fixed the same way. `DEP_UPDATER_NPM_TRANSITIVE=0` turns it off.
- **Python / pip:** supports `requirements.txt` and `pyproject.toml`, writes `>=` floor constraints, and respects intentional `==` pins.
- **Python / uv:** supports `uv.lock`; `==` pins are updated and promoted to `>=`, with dry-run install checks guarding transitive constraints.
- **Python / Poetry:** supports `poetry.lock`, respecting intentional `==` pins.
- **Python / Pipenv:** supports `Pipfile.lock`, respecting intentional `==` pins.
- **Rust / Cargo:** supports `Cargo.toml` / `Cargo.lock` using `cargo outdated` JSON and `cargo add`, preserving dev/build kind and workspace package targeting. Requires a Rust toolchain on the host (plus the `clippy` component for post-bump recovery):

  ```bash
  rustup component add clippy
  cargo install cargo-outdated --locked
  ```

  apt's Rust is too old for current `cargo-outdated` — install via rustup, and on Debian/Ubuntu add `build-essential pkg-config libssl-dev` for `openssl-sys` / `libgit2-sys`. Note that `~/.cargo/bin` is not on a systemd/cron `PATH` by default, so a timer-run batch can still report the tool missing after a successful interactive install. A host without it no longer fails the whole run: `--batch --all` skips those repos and lists them under **Skipped (missing tooling)** in the batch email, while a single-repo run still fails loudly.
- **GitHub Actions:** supports `.github/workflows/*.yml`, preserving existing `v` prefix style, updating major-only pins only on newer majors, and skipping SHA or local action pins.

For npm, PyPI, and GitHub Actions, registry releases newer than 9 days are skipped unless the bump fixes a CVE.

See [dep-updater.plan.md](dep-updater.plan.md) for implementation details and [dep-updater-hybrid-architecture.plan.md](dep-updater-hybrid-architecture.plan.md) for the Bash + Python extraction proposal.

## Repository Practices

Invocation and flags: [`github-repo-lint`](#github-repo-lint). The audit covers GitHub native merge queue wiring (org default), `protect-main`, classic branch protection, branch cleanup workflows, release-age policy, license/CODEOWNERS metadata, cursor rules, and uv Python CVE checks.

`--apply-fix` can repair supported GitHub settings such as Release Please squash settings, the `protect-main` ruleset (squash-only + `merge_queue` SQUASH + `required_signatures` + `require_code_owner_review` with an `OrganizationAdmin` bypass), and classic `main` branch protection (GitHub MQ profile). `--only` and `--skip` limit that run to named groups (`settings`, `ruleset`, `classic-protection`, `candidate-files`, `codeowners`, `labels`, `security`, `actions`, `agent-review-properties`); a group that is not selected is left unchanged, and each group is reported as applied, failed, already compliant, skipped by selection, or not checked. `--print` writes nothing and prints the exact `gh api` commands plus the rendered candidate files (placeholders already substituted) on stdout. `--dry-run` honors the same selection. When run from the target repository clone, it also prepares candidate workflow fixes in a dedicated `.worktrees/repo-practices-candidate-fixes-wt` worktree and submits them as a stack for review (`gh stack init` / `gh stack submit`; the target's own `.github/stacking-tool` marker is not consulted for this, and a leftover `graphite` marker there is flagged by the audit). Candidate workflow templates live under `scripts/lib/repo-practices-workflows/` so they can be reviewed and linted directly. Disable org repos in Graphite’s merge-queue UI so Graphite does not also try to land PRs (Graphite stacking is retired; stacking is `gh-stack` via `.github/stacking-tool`).

### `github-repo-lint` checks

`scripts/lib/repo-practices` implements the audit. Use `--merge-only` (via `scripts/check-merge-settings`) to run only the merge-queue subset.

| Check | Full audit | Merge-only | What it validates |
| --- | --- | --- | --- |
| Release Please squash settings | yes | yes | Repos with `release-please.yml` use squash-only merges on `main` |
| `protect-main` ruleset | yes | yes | Squash-only + GitHub `merge_queue` (`SQUASH`) + `required_signatures` + `pull_request` `require_code_owner_review` on `refs/heads/main` when GitHub MQ, Release Please, or strict onboarding |
| `protect-main` `required_signatures` | yes | yes | Ruleset rejects any push/merge with an unverified commit; a missing rule FAILS in every mode (repository-helpers#782); `--apply-fix` adds the rule — repository-helpers#609 |
| `protect-main` `require_code_owner_review` | yes* | yes | Ruleset enforces CODEOWNER review (matching classic protection), with an `OrganizationAdmin` bypass (`bypass_mode: pull_request`) so the org owner can still land PRs (*missing rule FAILS `--new-repo` / `--strict-onboarding`, SUGGESTs routine `--all` / `--suggest`; rule present without the bypass FAILS always; `--apply-fix` adds both — repository-helpers#626) |
| Main HEAD commit verification | yes | — | Default-branch HEAD reports `commit.verification.verified` (bot authors skipped); an unverified HEAD FAILS in every mode, and unverified human commits among the last 20 are a SUGGEST; no `--apply-fix` — repository-helpers#609, #782 |
| Classic `main` protection | yes | — | CODEOWNERS reviews, CI contexts; no Graphite-only push restrictions (GitHub MQ profile) |
| GitHub merge queue wiring | yes | yes | `protect-main` `merge_queue`, `ci.yml` `merge_group` |
| Merged PR Closer retired | yes | — | SUGGEST-only: a leftover `.github/workflows/merged-pr-closer.yml` is reported and `--apply-fix` queues its deletion in the candidate PR (a deletion needs a local clone) |
| CI guard CodeRabbit-edit skip | yes | — | SUGGEST-only during the rollout: a `ci.yml` guard that skips CI on a CodeRabbit description edit reports the required check as skipped, which counts as passing and can override a failed check on the same head; `--apply-fix` removes the skip (from a local clone: the API-only fallback skips workflow files), and for a skip it cannot remove `--suggest` asks for a manual removal (#931) |
| `ci.yml` push trigger | yes | — | SUGGEST-only during the rollout, never a FAIL: a `ci.yml` with a `push:` trigger runs a second CI run on every push to a PR branch; the org guard skips it while a PR is open, which leaves a skipped copy of the required check on the head next to the `pull_request` one, and a hand rerun of it writes a newer skipped result over a failed check (#931); `--apply-fix` removes a block-form `push:` trigger (a quoted `"on":` key and any indentation included) and the guard's push-dedup block, which stays as dead code when it has an `else` or `elif` branch; the trigger is left for a manual removal, with a SUGGEST naming the reason, when it is in a one-line, list or flow form, when the workflow has no `pull_request:` trigger, or when `pull_request` has a `branches`, `branches-ignore`, `paths` or `paths-ignore` filter, or a `types:` filter whose own list lacks `synchronize`, or an alias (`*name`) standing for the mapping (a PR update could then start no CI; a flow mapping or quoted key is detected and left for a manual removal too) |
| Dependabot auto-merge retired | yes | — | SUGGEST-only: a leftover `.github/workflows/dependabot-auto-merge.yml` or `auto-merge-dependabot.yml` is reported (the repo is not red) and `--apply-fix` queues its deletion in the candidate PR, one file each (a deletion needs a local clone: run `--apply-fix` from the clone, because the API-only fallback warns and skips it, and `--dry-run` says so); Dependabot only opens PRs, and `pull_request_target` is restricted on public repos by default; a GitHub API error reading the workflow FAILS |
| Signed PR commits CI | yes* | — | `.github/workflows/ci.yml` runs the composite action `actions/check-signed-commits` pinned to a full 40-char SHA on `main` (containing `action.yml`) in an ungated, non-excluded job (no `if:` other than `always()`, no `continue-on-error` other than literal `false`, no `needs:` without `always()`, and an unfiltered `pull_request` trigger covering `opened`, `synchronize`, and `reopened` (no flow-mapping `on: { ... }`, only supported events (`pull_request`, `merge_group`, `push`, `schedule`, `workflow_call`, `workflow_dispatch`; a `workflow_call` caller must itself run on one of them); this repository validates `ci-part-signed-commits` and its `check` rollup); `--apply-fix` inserts the canonical `ubuntu-24.04` job from `scripts/lib/repo-practices-workflows/ci-signed-commits-job.snippet` (*FAILs a repo whose `ci.yml` lacks a valid job (a repo with no `ci.yml` is not checked), existing repos included, now that the job is rolled out org-wide (`rp_signed_commits_ci_enforce_existing`, default 1; 0 falls back to the rollout SUGGEST and API read errors warn); #928) |
| Workflow file extensions | yes | — | `.github/workflows/*` use `.yml` (not `.yaml`) |
| Branch cleanup workflows | yes | — | `cleanup-branch-on-merge.yml`, `cleanup-merged-branches.yml` |
| License / copyright / CODEOWNERS | yes | — | Top-level LICENSE with copyright notice; `.github/CODEOWNERS` with org owner |
| Agent review agents rule | yes* | — | `.agents/rules/pr-ship-and-review.md` + thin `.cursor/rules/*.mdc` shim + `.agents/skills/ship-and-review/SKILL.md` reference `wait-for-agent-review` and reply-before-resolve (*missing agents layout FAILS only `--new-repo` during #637 rollout / SUGGEST under `--strict-onboarding`; invalid agents body or invalid shim FAILS `--new-repo` / `--strict-onboarding`; legacy full-body `.mdc` with no `.agents/rules/<name>.md` SUGGEST migrate under `--strict-onboarding` / FAILS `--new-repo`; when the canonical agents rule exists but the `.mdc` is still a full body, the invalid-shim FAIL applies); a valid rule that lacks the repair-push note (a repair push leaves `--open` off while another layer is unfinished, repository-helpers#900) is a SUGGEST, and `--apply-fix` queues the refresh from the template |
| Pre-PR checks agents rule | yes* | — | `.agents/rules/pre-pr-checks.md` (+ Cursor shim): format before check + no truncated output; consumer repos resolve `scripts/dev/` via the repository-helpers clone (#579) (*same #637 dual-path severity as agent-review; bare-path FAILS `--new-repo` / `--strict-onboarding` (#575/#579); routine `--all` / `--suggest` emits SUGGEST and succeeds) |
| Git commit identity agents rule | yes* | — | `.agents/rules/git-commit-identity.md` (+ Cursor shim) forbids agent/machine co-authors; agents must verify commit signing and `~/.cursor/cli-config.json` attribution (*#637 dual-path severity) |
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
| Secret-audit intake ledger | yes | — | Host-local `~/scratch/repository-helpers/secret-audit-intake.json` entry (`status=clean`, fresh) after a TruffleHog deep scan; missing / stale / corrupt FAILs `--new-repo` / `--strict-onboarding` (#575), unless `GITHUB_REPO_LINT_INTAKE_ADVISORY=1` (set by `scripts/dev/pre-pr-checks`, repository-helpers#874) makes it a SUGGEST; not checked in CI ([docs/secret-audit-trufflehog.md](docs/secret-audit-trufflehog.md)) |
| Stacking-tool marker + rule | yes* | — | `.github/stacking-tool` (`graphite`\|`gh-stack`) and `.agents/rules/stacking-tool.md` + thin Cursor shim (*#637 dual-path) A `graphite` marker on a repo whose `protect-main` has `required_signatures` always FAILS, as part of retiring Graphite org-wide, since its merge queue builds unsigned commits (repository-helpers#772) |
| Stacking docs consistency | yes | — | `gh-stack` marker vs leftover Graphite docs (`AGENTS.md` / pr-ship / `GRAPHITE.md`) |
| UV Python CVE check | yes | — | `uv.lock` + `pyproject.toml` repos require canonical `.github/workflows/cve-check.yml` |
| UV + Release Please lock sync | yes | — | uv + `release-please.yml` repos require `release-please-config` `extra-files` bumping `uv.lock` via `@.name.value` jsonpath ([release-please#2561](https://github.com/googleapis/release-please/issues/2561)) |
| Python static CI job | yes | — | Python (`pyproject.toml` + ruff) repos run ruff check/format + typecheck in one `Python lint & format checks` job via `.github/ci/python-static`; no split `Ruff`/`Pyright`/`Mypy`/`Backend Lint` publishers in **any** workflow; cutover must share the combined job/step conclusion |
| `.cursor/rules` / `.agents/rules` / `.agents/skills` gitignore | yes | — | `.gitignore` must not block `.cursor/rules/`, `.agents/rules/`, or `.agents/skills/` |
| Dependabot release age | yes | — | `cooldown` on every `dependabot.yml` updates entry (`release-age-defaults`) |
| pnpm release age | yes | — | `minimumReleaseAge` in `pnpm-workspace.yaml` when present |
| pnpm Corepack CI | yes | — | Exact `packageManager: pnpm@X.Y.Z` when lockfile exists; no `pnpm/action-setup` / `setup-node` `cache: pnpm`; use org composite [`actions/setup-pnpm-corepack`](actions/setup-pnpm-corepack/README.md) (pin SHA on `main`) |
| Temp layout CI | yes | — | Workflows and `.github/ci` wrappers that run `uv`, `pnpm` or `pytest` go through `scripts/dev/with-tmp-layout` (temp files under `$TMPDIR/<project>/<branch>/<tool>`) and the workflow uses `actions/setup-tmp-layout@<full SHA on main>` (repository-helpers#832); FAILS every repo, existing ones included, now that every consumer has the layout (`rp_tmp_layout_enforce_existing`, set to 0 only to fall back to the rollout SUGGEST) |
| `ci-secret-scan` gitleaks pin | yes* | — | Warn when `scripts/lib/ci-secret-scan` pins gitleaks (`ci_secret_scan_version` / `ci_secret_scan_sha256`) behind the release-age-eligible version (*this repo only) |
| `ci-shellcheck` pin | yes* | — | Warn when `scripts/lib/ci-shellcheck` pins shellcheck (`ci_shellcheck_version` / `ci_shellcheck_sha256`) behind the release-age-eligible version (*this repo only) |
| `ci-desloppify` pin | yes* | — | Warn when `scripts/lib/ci-desloppify` pins desloppify (`ci_desloppify_version`) behind the newest PyPI release past the release-age gate, and suggests bumping `ci_desloppify_version` in that file (there is no checksum to regenerate) and then syncing the consumer copies with `--apply-fix` (the `Desloppify gate adoption` row) (*this repo only; `rp_check_ci_desloppify_pin`, repository-helpers#925) |
| Desloppify gate adoption | yes | — | Required in every repository (repository-helpers#925, mandatory since #1037). A repository with no `.github/ci/desloppify`, a copy that differs from the canonical `scripts/lib/ci-desloppify` as text (ignoring trailing newlines; the message names both `ci_desloppify_version` pins), or a `ci.yml` that does not run it is a FAIL when `rp_desloppify_enforce_existing` is 1 or under `--new-repo`, and a SUGGEST otherwise (the switch defaults to 1 now that every consumer reports OK, #1037; set it to 0 only to fall back to the rollout SUGGEST; it is part of both reuse keys). `--apply-fix` queues the canonical text in the candidate PR, adding the file when it is missing (`candidate-files` group; it needs a local clone, like a workflow edit, because the Contents API fallback skips the path); its `ci.yml` must run `bash .github/ci/desloppify` as a command (not in a comment or as another command's argument) in a step that gets `DESLOPPIFY_BASE` and `DESLOPPIFY_HEAD` from the `env` map of the step, of its job or of the workflow (a line-based reading of the indentation, not a YAML parser; a step may open with `- env:`), otherwise the report points at `scripts/lib/repo-practices-workflows/ci-desloppify-job.snippet` (the job is not inserted for you). An unreadable wrapper or `ci.yml` is a warning and leaves the repository unjudged for `--apply-fix`; this repository is not judged against itself (`rp_check_ci_desloppify_wrapper`) |
| Shellcheck wrapper adoption | yes | — | A repository with bash files in `scripts/`, `scripts/dev/`, `scripts/lib/` (and one level of its subdirectories), `tests/` or `tests/lib/` (likewise), which are the places the canonical runner reads (a `*.sh` or `*.bash`, or one of the first five other files per directory, skipping the extensions the runner skips, whose first line is a bash or sh shebang: a file with no shebang, or a `dash` one, is not counted, which is narrower than what the runner lints) needs `.github/ci/shellcheck`, a copy of the canonical `scripts/lib/ci-shellcheck` (compared as text, ignoring trailing newlines; the message names both `ci_shellcheck_version` pins). Separately, any workflow that installs shellcheck from a package manager (`apt` or `apt-get` with `install`, `brew`, `dnf` or `yum` with `install`, `apk add`, or `ci-apt-install`, a command continued over lines with a backslash included; `apt-cache policy` and `remove` do not count) is reported, whether or not shell files were found, because its version is not the org pin. Each gap is a SUGGEST while `rp_shellcheck_enforce_existing` is 0 (the default during the rollout) and a FAIL under `--new-repo` or when it is 1 (part of both reuse keys). `--apply-fix` queues the canonical text in the candidate PR, adding the file when it is missing (`candidate-files` group, from a local clone); a workflow is never edited for you. An unreadable file or workflow is a warning and leaves the repository unjudged for `--apply-fix`; this repository is not judged against itself (`rp_check_ci_shellcheck_wrapper`, repository-helpers#1025) |
| GitHub-native security settings | yes* | — | Dependabot alerts, Dependabot security updates, secret scanning + push protection (free on public repos, GHAS-gated on private — advisory only there), private vulnerability reporting; `--apply-fix` toggles each via the GitHub API (*enforceable (public-repo-available) settings FAIL under `--new-repo` and `--strict-onboarding`; private-repo advisory-only settings (secret scanning, private vulnerability reporting when GHAS-gated) always SUGGEST, never FAIL; routine `--all` / `--suggest` SUGGESTs throughout — org-wide rollout complete, repository-helpers#588) |
| Actions hardening | yes* | — | `default_workflow_permissions: read` and `can_approve_pull_request_reviews: false` (`--apply-fix` sets both); `sha_pinning_required: true` when every third-party workflow `uses:` is already SHA-pinned and any `setup-pnpm-corepack` pins have nested third-party `uses:` SHA-pinned too (`--apply-fix` enables it under that gate — repository-helpers#640 / #646); `allowed_actions` is SUGGEST-only always (*workflow perms FAIL under `--new-repo` / `--strict-onboarding`; `sha_pinning_required` FAILs under those modes only when uses: (and nested composite pins) are already SHA-pinned, else SUGGEST; routine `--all` / `--suggest` SUGGESTs — repository-helpers#588) |
| Actions workflow `uses:` pinning | yes* | — | Third-party `uses:` refs pinned to a full commit SHA; a release/publish workflow (holds OIDC / write tokens) with a non-SHA pin is promoted past a generic suggestion (*generic non-SHA pins are SUGGEST always; release/publish workflow pins FAIL under `--new-repo` and `--strict-onboarding` — org-wide rollout complete, repository-helpers#588) |
| systemd unit hardening | yes | — | SUGGEST-only, never FAILs (suggestions print with `--suggest`; a GitHub API error is a WARN, never a silent skip): repos shipping `etc/systemd/*.service` templates are nudged to set `NoNewPrivileges=true` and to consider `ProtectSystem=` / `ProtectHome=` / `PrivateTmp=` / `RestrictAddressFamilies=` / `CapabilityBoundingSet=` (values are service-specific and are never auto-applied; repository-helpers#634). A unit that mails through setgid `sendmail(1)` is exempt (repository-helpers#765): `NoNewPrivileges=` and the seccomp-style directives (`RestrictAddressFamilies=`, `SystemCallFilter=`, `SystemCallArchitectures=`, ...) force `no_new_privs` in a user manager, the kernel then ignores the setgid bit and `sendmail` hangs. Mark such a unit with a `mails-via-sendmail` comment (any case, on its own comment line in the unit): that comment exempts the whole unit, and nothing is inferred from `Exec*=` or `Environment=`, since the SMTP host usually comes from an `EnvironmentFile=` the audit cannot see. A unit that must call another setgid helper, such as PAM `unix_chkpwd`, takes a `needs-setgid-helper` comment instead: that comment exempts the whole unit, because the audit sees only the unit text and cannot tell a user manager from the system manager. In a user manager `ProtectHome=`, `PrivateTmp=` and `CapabilityBoundingSet=` imply `PrivateUsers=`, `ProtectSystem=` is unavailable unless `PrivateUsers=` is on, and `RestrictAddressFamilies=` and the other seccomp directives imply `no_new_privs`. Any of those drops the setgid helper. A system-manager unit may still set `ProtectSystem=` or `PrivateTmp=`; the linter just does not require them for a marked unit |
| Deployment environment protection | yes* | — | Any environment a workflow deploys to must have a protection rule (required reviewer) or a `deployment_branch_policy` (*missing FAILS `--new-repo` and `--strict-onboarding`; SUGGESTs in routine `--all` / `--suggest` — org-wide rollout complete, repository-helpers#588) |
| Release protection (repos that deploy) | yes | — | SUGGEST until `GITHUB_REPO_LINT_RELEASE_PROTECTION_ENFORCE=1` (then FAIL; `--new-repo` always FAILs; the daily `--enforcer` sets it), never edited by `--apply-fix` (repository-helpers#1049, `scripts/lib/release-protection`). A repository with a `production` environment is compared to one baseline: the active rulesets that target the default branch or `main` (every one, whatever its name, is inspected for bypass actors; only one that applies to `refs/heads/main` itself is credited with rules) together have a merge queue, required signatures, pull requests and CODEOWNER review (so a workflow file cannot change without the owners); the `production` environment has a required-reviewers rule and deploys from `main` only (a custom branch policy naming exactly `main`); every bypass actor of every one of those rulesets is on the allowed list `GITHUB_REPO_LINT_ALLOWED_BYPASS_ACTORS` (space or comma separated `<actor_type>[:<ref>]:<bypass_mode>`, `<ref>` being the team slug (or id) for a Team and the id for an actor that has one, and left out for an actor with none such as `OrganizationAdmin` or `DeployKey`; default `OrganizationAdmin:pull_request`), so a team that can bypass `always` is a finding naming the team, the ruleset and the mode, and saying to remove it or add it to the list if the owner accepts it; deploy keys are absent or read-only. The daily `--enforcer` run sets the switch to 1 unless the environment says otherwise (the compact report lists only failed repositories), so its email lists the findings. A ruleset that hides its bypass actors from the token (GitHub shows them only to a caller with write access to the ruleset) is a finding too. |
| Agent review properties | yes | — | Org custom properties `agent-review-order` (single-select of an ordered list such as `copilot,coderabbit`), `agent-reviewers` (multi-select: `coderabbit`, `copilot`, `bugbot`; used when the order is unset, asked `copilot` first; both unset means `copilot` then `coderabbit`) and `agent-review-enabled` (true/false; `false` turns agent review off) pick which agent reviewers are active per repo (`scripts/lib/agent-review-reviewers`, repository-helpers#716), and `agent-review-max-rounds` (single-select `0` to `5`; unset means 5, `0` means no cap) caps the review rounds before `wait-for-agent-review loop` accepts a PR with CI green and nothing unanswered (`scripts/lib/agent-review-max-rounds`, repository-helpers#861). Every property, default, override and failure mode is in [docs/custom-properties.md](docs/custom-properties.md). Undefined properties SUGGEST (`--apply-fix` defines all four org schemas); a malformed value (unknown reviewer or order, a non-boolean `agent-review-enabled`, or a round cap outside `0` to `5`) FAILS |
| Copilot review on push | yes | — | SUGGEST-only, never FAILs: a `protect-main` `copilot_code_review` rule with `review_on_push: true` makes Copilot review every push before CI settles; set it to `false` and let the review loop request Copilot once CI is green. The account-level Copilot setting (github.com/settings/copilot/code_review: "Automatic Copilot code review", "Review new pushes") is not readable through the API and is not a ruleset, so it is not checked, and it covers every repo the account opens PRs in; the review loop prints `NOTE: AGENT_REVIEW_AUTO_REVIEW_DETECTED` when it sees a Copilot review requested on a head whose CI was still pending, and the operator email says so ([docs/custom-properties.md](docs/custom-properties.md), repository-helpers#1011) |
| Protection-mechanism consistency | yes | — | Advisory only: flags a genuine disagreement between classic `main` protection and the `protect-main` ruleset — this org runs both by design, so their coexistence is never itself flagged. `require_code_owner_reviews` is now enforced on both sides (repository-helpers#626), so this check is normally quiet (repository-helpers#588) |

**Plan limits (#889):** when GitHub answers a ruleset, classic `main` protection or merge-queue read with HTTP 403 "Upgrade to GitHub Pro or make this repository public" (a private repository on a plan without them), those checks (and the graphite/signatures check) print `SKIP: … unavailable on this plan (private repository without GitHub Pro)` in every mode, including `--new-repo` / `--strict-onboarding`, and do not set the exit status; the SKIP line stays visible under `--compact`. A 403 with any other message still FAILS. Checks the repository can satisfy itself (workflows, license, labels) are unaffected.

`--suggest` prints remediation lines; `--apply-fix` queues candidate workflow/cursor-rule PRs via the stacking backend selected by `.github/stacking-tool` (`gh stack init` / `gh stack submit`; a leftover `graphite` marker is flagged by the audit and refused by the tooling).

Further detail (protect-main rules, branch hygiene, CVE workflow template): [AGENTS.md](AGENTS.md#repository-practices-new-and-existing-repos).

## Systemd Service Setup

`scripts/setup-service` reads unit templates from `etc/systemd/<unit>.service` in the invoking repository, substitutes `@@REPO_DIR@@`, injects `DEPLOYED_COMMIT` and `ConditionHost=|<machine-id>` guards, installs under `~/.config/systemd/user/`, and keeps a readable copy under `~/.config/share/systemd-units/` for `scripts/show-services`. Enables companion timers when `etc/systemd/<unit>.timer` exists.

**Opt-out:** a repo that manages its own systemd convention (system-scope units, a different placeholder set, a host-guard library, etc.) ships its own executable `scripts/setup-service` whose **content differs** from this repo's generic helper (`cmp -s`). A byte-identical copy (e.g. another worktree of repository-helpers) is not an opt-out. Differing content is self-documenting signal to skip generic user-scope adoption — this repo's `scripts/setup-service` becomes a no-op for that checkout (repository-helpers#630). When the refreshed HEAD records an executable `scripts/setup-service` whose content differs from the generic helper, and records `scripts/deploy` as an executable regular file whose checkout copy matches it, `start-development --refresh` runs that entry instead of skipping; the entry uses the `on-deploy` exit codes, and a failure fails `--refresh` with one `ERROR: REFRESH_DEPLOY_FAILED` line. When the refreshed HEAD opts out and `scripts/deploy` is not a declared entry, `--refresh` keeps the skip and does not call the generic `setup-service` (repository-helpers#1026). `GITHUB_REPO_LINT_SERVICE_UNIT` (e.g. `scripts/setup-github-repo-lint`) only selects a unit basename on the generic path; the content-diff opt-out is checked first and still wins. Details: [docs/SYSTEMD.md](docs/SYSTEMD.md#opting-out-repos-with-their-own-systemd-convention).

For service repositories, provide an executable `scripts/on-deploy` hook:

| Exit code | Meaning |
| --- | --- |
| `0` | Build or sync steps ran; the service must restart. |
| `1` | Nothing changed; restart may be skipped. |
| `2+` | Failure; setup aborts. |

Use `scripts/lib/on-deploy-deps` from this repo for Python and pnpm dependency staleness checks. See [AGENTS.md](AGENTS.md#on-deploy-hooks) and [docs/on-deploy-deps-load.snippet](docs/on-deploy-deps-load.snippet).

## Development

Stacking backend is selected by `.github/stacking-tool` (`gh-stack`; Graphite is retired and a leftover `graphite` marker is refused). Never edit the primary clone directly — work in a stack worktree.

```bash
scripts/dev/start-development --worktree my-change --no-interactive
cd .worktrees/my-change-wt

# gh-stack (this repo):
gh stack init my-change/topic
# … commit …
# gh stack add my-change/next-layer   # optional extra layer
```

Local quality gates and submit (prefer these over bare `gh stack submit`):

```bash
scripts/dev/pre-pr-checks          # detect-first local CI mirror (includes secret-scan when adopted)
scripts/dev/secret-scan            # optional: same gitleaks path without full pre-pr
scripts/dev/submit-stack           # pre-pr-checks + stack submit + CI wait
```

`pre-pr-checks` plans a **secret-scan** job when `.github/ci/secret-scan` or `scripts/dev/secret-scan` exists. That is the submit-path gate; CI `secret-scan` still runs after push for triage. Skip only with `PRE_PR_CHECKS_SKIP=secret-scan`. Org-wide / historical deep scans are tracked separately (repository-helpers#509).

`pre-pr-checks` also plans an optional **e2e-smoke** job when `.github/ci/e2e-smoke` exists (repository-helpers#921). It runs the repo's own wrapper file, not a reimplementation, as CI does, inside a `with-tmp-layout` run (a wrapper without the executable bit fails with a chmod hint, as it would in CI), against the working tree of the stack worktree, and a non-zero exit fails the gate. The wrapper checks its own prerequisites (for example a container runtime) and says what to install. It may write screenshots, traces and logs under `$E2E_SMOKE_ARTIFACTS`, and a failing run prints that path when the wrapper wrote anything there. A passing run removes the layout run directory. A failing run keeps it, with or without artifacts, until the layout's stale sweep removes it. It is the slowest job, so `PRE_PR_CHECKS_JOBS` applies. The gate skips it, and logs why, when the branch diff holds only documentation (`*.md`, `*.rst`, `README.txt`-style top-level text files and PDF and image files under `docs/`, `LICENSE`, `.github/ISSUE_TEMPLATE/**`, `.github/pull_request_template.md`; checked on the whole change: the diff against main, staged, unstaged and untracked files; an unknown or empty diff runs the job) with one `SKIPPED: e2e-smoke (docs-only change: N files, none touch the product)` line, or with `PRE_PR_CHECKS_SKIP=e2e-smoke`. A path that feeds the smoke test never counts as documentation: the wrapper, a compose file, any path containing `e2e` or `smoke`, and every glob listed (one per line, `#` comments allowed) in `.github/ci/e2e-smoke-paths`. `PRE_PR_CHECKS_FORCE=e2e-smoke` runs the job whatever the diff holds. A repo without the wrapper gets no job and no output.

End-to-end ship (submit + CI + agent review loop):

```bash
scripts/dev/ship-and-review
# or, when the PR already exists:
scripts/dev/ship-and-review --no-submit --pr <n>
```

After every push, wait for CI on the PR head (included in `submit-stack` by default):

```bash
scripts/dev/post-pr-submission-checks --pr <n>
```

When CI is green, run the agent review loop. **Reply on-thread before resolving** (exit code 3 means feedback still needs a human reply):

```bash
scripts/wait-for-agent-review loop --pr <n>
```

When `check` reports `complete_ready: true` (agent sign-off on the current head):

```bash
scripts/wait-for-agent-review complete --pr <n>   # emails the operator; does not self-approve
```

**Merging (org default):** land a PR with the main checkout's `"${REPOSITORY_HELPERS_DIR:-$HOME/work/ai/repository-helpers}"/scripts/dev/merge-stack --pr <n>`, which uses GitHub's merge queue, auto-merge or `gh stack merge` as the repository needs and checks commit signatures first ([why](docs/signed-commits.md)). Do not run `gh pr merge` or `gh stack merge` by hand: both skip that check. Do **not** use the `merge-it` label to land PRs — leftover labels are ignored. Graphite is retired (its merge queue builds unsigned commits); disable Graphite’s merge-queue UI for org repos.

Configure `~/.config/agent-review.env` from `etc/agent-review.env.example` (SMTP, `AGENT_REVIEW_REPORT_TO`, early-complete when nothing outstanding, **12h** PR non-convergence cap).

See [AGENTS.md](AGENTS.md) for coding conventions, utility index, and agent-review details; [`.cursor/rules/stacking-tool.mdc`](.cursor/rules/stacking-tool.mdc) for backend selection; [`.agents/skills/ship-and-review/SKILL.md`](.agents/skills/ship-and-review/SKILL.md) for the full review playbook; skills under `.agents/skills/{graphite,gh-stack}/`.

## Testing

Run the full local CI mirror:

```bash
scripts/dev/pre-pr-checks
```

Focused tests live in `tests/` and can be run directly:

```bash
bash tests/dep-updater.test
bash tests/dep-updater-batch-run.test
bash tests/github-repo-lint-part-1.test   # parts 1-7; see tests/lib/github-repo-lint-part-init
scripts/dev/run-tests --jobs 8        # the whole suite, files in parallel
bash tests/a-github-repo-lint-enforcer.test
bash tests/setup-service.test
```

### shellcheck version

`shellcheck` is **pinned** (currently `0.12.0`) so a local run and CI never disagree on lint findings (e.g. `SC2329`). Both `.github/workflows/ci.yml` and `scripts/dev/pre-pr-checks` resolve `shellcheck` through `scripts/lib/ci-shellcheck`, which downloads the pinned release binary (Linux/macOS, x86_64/aarch64) when the pinned version is not already resolvable — locally into `~/.cache/repository-helpers/bin`, in CI (`CI` set) into `/usr/local/bin` with `sudo -n`, and never with sudo by default on a developer host (only an explicit `CI_SHELLCHECK_BIN_DIR=/usr/local/bin` asks for it, and then as `sudo -n`; `CI_SHELLCHECK_SUDO_UNAVAILABLE` when passwordless sudo fails; `CI_SHELLCHECK_BIN_DIR` overrides; #948). The download is verified against a hardcoded SHA-256 and the installed binary is re-checked so a stale `shellcheck` earlier on `PATH` can't silently win. Override the version for local experiments with `SHELLCHECK_VERSION` (checksum check is then skipped).

`scripts/github-repo-lint` warns when `ci_shellcheck_version` / `ci_shellcheck_sha256` in `scripts/lib/ci-shellcheck` fall behind the newest shellcheck release that clears the dep-updater release-age gate (same mechanism as the `ci-secret-scan` gitleaks pin). On a bump, update the version **and** all four checksums, then re-sync any consumer `.github/ci/shellcheck`.

## License

MIT. Copyright (c) 2026 Henrique Andrade / thehcma. See [LICENSE](LICENSE).
