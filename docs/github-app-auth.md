# GitHub App authentication for the timer fleet (#958)

The daily jobs (`audit-log-digest`, `dep-updater`, the `github-repo-lint` enforcer and `secret-audit`) can run under an org GitHub App installation instead of the operator's `gh` login or PAT. The same configuration works for the systemd user timers on the service host (tron) and for repository-helpers packaged in a container in Azure. Only one thing differs between the two: where the App private key comes from.

## How it works

`scripts/lib/github-app-auth` runs at the start of each job, right after its env file is loaded:

1. It reads `GITHUB_APP_SECRET_SOURCE` and decides where the App private key (a PEM) comes from.
2. It signs a short-lived (9 minute) RS256 JWT for the App and exchanges it for an installation access token with `POST /app/installations/<id>/access_tokens`. The request is made with `curl` and an `Authorization: Bearer` header, because GitHub requires `Bearer` for an App JWT and `gh` would send it as `token`. It has a connect and total timeout and a bounded retry on 429 and 5xx, like the Key Vault read. It does not retry a 403 with `retry-after` (GitHub's secondary rate limit), which the shared executor would have waited out: such a mint fails with the HTTP status and the next run tries again.
3. It exports that token as `GH_TOKEN` for the rest of the run. `gh`, `git` over HTTPS and `secret-audit` already honor `GH_TOKEN`, so nothing else changes.

Installation tokens last one hour, and the jobs can run for hours, so they are renewed whenever less than `GITHUB_APP_TOKEN_MIN_TTL_S` (default 1200) seconds are left, at these points: `audit-log-digest` before its repository reads, `dep-updater` before each repository and at the head of its CI-wait and merge-wait loops, and the audit process that the `github-repo-lint` enforcer starts, before each repository (that child inherits the activation and loads the same library). With `--jobs N` above 1 (the default for both the batch and the audit) a worker renews inside its own process, so the parent's expiry stays stale and, after about 40 minutes, each later repository mints its own token, which is correct but costs one mint call (and a Key Vault read) per repository. The batch email's "local gh credential" expiry line is skipped under App auth, because the token it would describe is the installation token. A token that cannot be renewed fails the work in progress: in a `dep-updater` wait loop the run stops (its open PRs stay open for the next run), and for a repository about to start in the batch or in the audit that repository is reported as failed and the next one tries again, each with the `ERROR` line below. The activation itself happens right after the job's singleton lock, so an overlapping run never reaches the credential services, and the `--print` modes never authenticate.

Guarantees:

- **Opt-in.** With `GITHUB_APP_SECRET_SOURCE` unset nothing changes: the job keeps its ambient `gh` credentials and prints one `NOTE: GITHUB_APP_AUTH_DISABLED` line.
- **Fail closed.** With a source set, any failure (bad config, unreadable key, Key Vault refusal, GitHub refusing the mint) stops the job with one `ERROR: GITHUB_APP_AUTH_FAILED job=... source=... reason=...` line (`audit-log-digest` is the exception: it reads the audit log with the owner's token, so it still emails a `FAILED` digest without the workflow files and exits 1). The ambient `GH_TOKEN` / `GITHUB_TOKEN` are dropped first, and a failed activation leaves `GH_TOKEN` at a placeholder, so `gh` answers 401 instead of quietly using the operator's keyring login.
- **No secrets in output.** The PEM, the JWT, the Key Vault bearer token and the installation token travel only through shell variables, pipes, `curl --config -` (stdin) and the child's environment, never argv and never a log line. The key reaches `openssl` through a pipe, not a file on disk, and the runner keeps each command's output in its session directory, so the captured output of every command that carries a secret (the mint response, the Key Vault body, the extracted key and tokens) is emptied right after it is read, and those commands run with `--probe` so a failure never prints it.
- **Bounded remote calls.** Every Key Vault and identity request has a 5 second connect and 15 second total timeout and is attempted at most 3 times in total (2 retries), retrying only transport errors, 429 and 5xx (`GITHUB_APP_AUTH_RETRY_SLEEP_S` sets the back-off base, default 2). A 401, 403 or 404 is final.

## Configuration

Identifiers and coordinates only. The key bytes never go in an env file.

| Variable | Used by | Meaning |
| --- | --- | --- |
| `GITHUB_APP_SECRET_SOURCE` | all | `local` or `azure-keyvault`. Unset disables App auth. |
| `GITHUB_APP_ID` | all | Numeric App ID. |
| `GITHUB_APP_INSTALLATION_ID` | all | Numeric installation ID of the org installation. |
| `GITHUB_APP_PRIVATE_KEY_FILE` | `local` | Path to the PEM. It must be mode 600 (no group or other access). |
| `AZURE_KEYVAULT_URI` | `azure-keyvault` | `https://<vault>.vault.azure.net/` (or the Key Vault host of the China, US Government or Germany cloud). Any other host is refused before a bearer token is requested. |
| `AZURE_KEYVAULT_SECRET_NAME` | `azure-keyvault` | Secret name (letters, digits, hyphens). |
| `AZURE_KEYVAULT_SECRET_VERSION` | `azure-keyvault` | Optional. Pin one version. Default: the current version. |
| `AZURE_CLIENT_ID` | `azure-keyvault` | Optional. Selects a user-assigned managed identity. |
| `AZURE_KEYVAULT_RESOURCE` | `azure-keyvault` | Optional token audience for sovereign clouds. Default `https://vault.azure.net`. |
| `GITHUB_APP_PERMISSIONS_<JOB>` / `GITHUB_APP_PERMISSIONS` | all | Optional JSON such as `{"contents":"read"}` (single-quote the whole value in an env file, which is sourced by bash) that narrows the token below the installation's permissions. `<JOB>` is `AUDIT_LOG_DIGEST`, `DEP_UPDATER`, `GITHUB_REPO_LINT` or `SECRET_AUDIT`; the per-job variable wins. |
| `GITHUB_APP_TOKEN_MIN_TTL_S` | `audit-log-digest`, `dep-updater`, `github-repo-lint` | Re-mint when less than this is left. Default 1200. |
| `GITHUB_APP_SECRET_SOURCE_<JOB>` | all | Optional per-job override of the source; set empty to keep one job on the operator login while the others move (for example `GITHUB_APP_SECRET_SOURCE_SECRET_AUDIT=`). |

`GITHUB_APP_TOKEN_BROKER` is reserved for a token broker (Conveyor minting the token so the PEM stays on its own host). No broker endpoint exists yet, so setting it is an error rather than being ignored; it will be implemented when the broker API is defined.

## Where the key lives

| Environment | Source | Notes |
| --- | --- | --- |
| tron (systemd user timers) | `local` | The PEM goes on a **local disk path of tron, not under the NFS-shared home**, for example `/var/lib/repository-helpers/app-key.pem`, owned by the service user, mode 600. The units read it through `GITHUB_APP_PRIVATE_KEY_FILE`. Meerkat is a standby and never fires the timers. |
| Azure container | `azure-keyvault` | The PEM (or its base64) is a Key Vault secret. The image and its environment carry only the vault coordinates. The container's managed identity reads the secret. |
| Interactive laptop | none | Day-to-day `gh` keeps the operator login. Do not put the PEM under a home directory that is shared over NFS. |

The key never goes into git, an org or repo secret, an Actions log or an email.

### Local setup (tron)

```bash
sudo install -d -m 700 -o "$USER" /var/lib/repository-helpers
install -m 600 /path/to/downloaded-app-key.pem /var/lib/repository-helpers/app-key.pem
```

`~/.config/dep-updater.env` (mode 600, shared by the jobs):

```bash
GITHUB_APP_SECRET_SOURCE=local
GITHUB_APP_ID=<numeric App ID>
GITHUB_APP_INSTALLATION_ID=<numeric installation ID>
GITHUB_APP_PRIVATE_KEY_FILE=/var/lib/repository-helpers/app-key.pem
```

### Azure setup (container)

Key Vault secret shape: the PEM text as is, or the base64 of the PEM file (both are accepted; a single-line base64 value is the easiest to set from a pipeline).

```bash
az keyvault secret set --vault-name <vault> --name <secret-name> --file app-key.pem --output none
# or the base64 form, from a mode-600 file that is removed afterwards (never pass key material as a command-line
# value: it shows in the process list):
( umask 077 && base64 < app-key.pem | tr -d '\n' > app-key.b64 ) \
  && az keyvault secret set --vault-name <vault> --name <secret-name> --file app-key.b64 --output none
rm -f app-key.b64
```

`--output none` matters: by default `az keyvault secret set` prints the stored `value` (the key) as JSON, which would land in a terminal scrollback or a pipeline log.

Grant the container's managed identity read access to that one secret (the `Key Vault Secrets User` role, or a `get` access policy on secrets), then give the container this environment (no key material):

```bash
GITHUB_APP_SECRET_SOURCE=azure-keyvault
GITHUB_APP_ID=<numeric App ID>
GITHUB_APP_INSTALLATION_ID=<numeric installation ID>
AZURE_KEYVAULT_URI=https://<vault>.vault.azure.net/
AZURE_KEYVAULT_SECRET_NAME=<secret-name>
# AZURE_CLIENT_ID=<client id of a user-assigned identity>   # only when the container has more than one identity
```

The library uses the identity endpoint the platform provides (`IDENTITY_ENDPOINT` / `IDENTITY_HEADER` on Container Apps and App Service, the instance metadata service on Container Instances, VMs and AKS), so no `az` CLI and no client secret is needed in the image.

### Rotation

GitHub Apps can hold two private keys at once, so rotation has no gap:

1. Generate a new key in the App settings.
2. Put it where the job reads it: for `local`, replace the file atomically (`install -m 600 new.pem /var/lib/repository-helpers/app-key.pem.new && mv /var/lib/repository-helpers/app-key.pem.new /var/lib/repository-helpers/app-key.pem`); for `azure-keyvault`, set a new secret version (`az keyvault secret set` with the same name). A job started later reads the new key; no rebuild or restart of the image is needed.
3. After the next successful run, delete the old key in the App settings.

If `AZURE_KEYVAULT_SECRET_VERSION` pins a version, move the pin to the new version in step 2.

## Permissions per job

Start from the least that each job needs, and widen only for a 403 that names a missing permission. These are starting points; the manual oneshot below is what confirms them for the installation.

| Job | Needs | Notes |
| --- | --- | --- |
| `audit-log-digest` | Repository `contents: read`, `metadata: read`; installed on all repositories | Lists the repositories and reads workflow-file commits. The org audit log is read with the owner's token, never the installation token. |
| `secret-audit` | Repository `contents: read`, `metadata: read` | Read-only clone and scan of every repo in scope. Private repos need the installation to cover them. |
| `github-repo-lint` enforcer | Read-heavy: `metadata`, `contents`, `administration` (rulesets, branch protection and merge settings), `actions`, `pull_requests` and `issues` read, plus `organization_custom_properties` read (the agent-review property schema check reads `GET /orgs/{org}/properties/schema`; the installation must hold it, and the example in `etc/github-repo-lint.env.example` lists it) | It only reports drift; it does not apply fixes. |
| `dep-updater` | `contents: write`, `pull_requests: write`, `workflows: write` (bumps of workflow `uses:` pins), `actions: write` (re-running failed jobs), `checks: read`, `statuses: read` | Opens, updates and enqueues PRs. |

Use `GITHUB_APP_PERMISSIONS_<JOB>` to hold a job below what the installation grants, for example `GITHUB_APP_PERMISSIONS_SECRET_AUDIT='{"contents":"read","metadata":"read"}'` (single quotes, because the env file is sourced by bash).

### Known limits to confirm on the first oneshot

These depend on GitHub's rules for App identities and on how the jobs are built; the library cannot change them:

- **Environment approvals.** `scripts/dev/approve-pending-deployments` approves waiting environment jobs, which needs a required reviewer; an App cannot be one. `dep-updater` runs that during its CI wait, so a path-filtered workflow that waits on a protected environment still needs the operator identity (or a reviewer team) for that step.
- **Code owner review.** `protect-main` bypasses `require_code_owner_review` for the `OrganizationAdmin` role, not for an App, so an App-authored PR still waits for the owner's review before the merge queue lands it.
- **Git over the network.** The installation token authenticates HTTPS only, so with a source set the library rewrites `git@github.com:` and `ssh://git@github.com/` remotes to HTTPS and resets the credential helper list to `gh auth git-credential` (which answers with `GH_TOKEN`) for the job. A clone with an SSH origin or a cached keychain login therefore pushes over HTTPS with the App token. A rule in the service user's own git config that rewrites HTTPS to SSH (`url.<ssh>.insteadOf` or `pushInsteadOf`) is not overridden, so keep such rules out of the service account. The same goes for a repository-local `http.<url>.extraheader` stored in a scanned checkout other than the one the job starts in (the library resets the headers it finds in the starting checkout and the user's own config, not those of every sibling clone), so keep stored `Authorization` headers out of the service account's clones. This needs git 2.31 or newer (`GIT_CONFIG_COUNT`) and `gh` on the unit's `PATH`; check a push on the first oneshot.
- **`secret-audit` has not run live under the App yet, so it does not follow the shared source.** The code enforces that: `secret-audit` runs under the App only when `GITHUB_APP_SECRET_SOURCE_SECRET_AUDIT` is set to a source by name, and the shared `GITHUB_APP_SECRET_SOURCE` of the other jobs never applies to it (it logs `NOTE: GITHUB_APP_AUTH_DISABLED` and keeps the operator login). The nightly sweep with a personal token is one `trufflehog github --org` process with a two hour limit. TruffleHog's GitHub source calls `GET /user`, which an installation token cannot do (403), so under the App the sweep instead mirror-clones each repository with that token, asks for a fresh token before each clone, and scans the clone with `trufflehog git --bare` (repository-helpers#1132, see [secret-audit-trufflehog.md](./secret-audit-trufflehog.md)). That path is proven offline by tests and not yet by a full live run. The clu samples enable `secret-audit` under the App anyway, as a trial: a clu configuration sets `GITHUB_APP_SECRET_SOURCE_SECRET_AUDIT` from `use_app`. Until the first oneshot (#963) proves a full sweep, read each daily report for an authentication error and set `enabled` to false (or leave the variable unset on a bare-metal timer) if one appears.
- **Commit signing is separate.** The commits `dep-updater` makes are signed by the host's git signing key, as before; the App token only authenticates the API and push.

## Moving the timers to tron

The units are pinned to one host with `ConditionHost=` lines that `setup-service` injects from `~/.config/user-services-host`, `user-services-host-fqdn` and `user-services-machine-id` (see [SYSTEMD.md](./SYSTEMD.md#service-host-single-machine-guard)). `~` is NFS-shared, so meerkat and tron see the same files and the guard is what decides which one fires.

1. **Tron prerequisites.** Install the toolchain the jobs call (`gh`, `jq`, `openssl`, `curl`, GNU coreutils, `rg`, `uv`, `pnpm`, `cargo` as listed in AGENTS.md) and clone the scan root (`DEP_UPDATER_BATCH_SCAN_ROOT`, default the parent of this checkout) on tron's local disk.
2. **Key.** Put the PEM on tron's local disk (above) and set the variables in `~/.config/dep-updater.env`.
3. **Host-local state to copy, after step 4.** `~/scratch/repository-helpers/` is not in git and not under the NFS home; in particular `secret-audit-intake.json` (the intake ledger) and, if you want the history, the batch logs and `dep-updater-batch-timings.jsonl`. Do the copy after step 4 has confirmed that all the services on the old host are inactive and before step 6 arms the timers on tron: a sweep still running when you copy can update the ledger afterwards, and tron would start from an older one. Copy it before the first tron run, or the intake ledger check starts from an empty ledger.
4. **Stop the old host first.** Editing the shared unit files does not reload meerkat's running user manager, and `setup-service` runs `daemon-reload` only on the host it is run from, so meerkat would keep its old guards and active timers and both hosts could run the jobs. On meerkat, stop the timers, wait for any running job to finish, and keep them enabled (use `stop`, not `disable`, so the shared wants links survive):

   ```bash
   systemctl --user stop audit-log-digest.timer dep-updater.timer github-repo-lint.timer secret-audit.timer
   systemctl --user is-active audit-log-digest.service dep-updater.service github-repo-lint.service secret-audit.service   # all "inactive" before you go on
   ```

   After tron has regenerated the units (step 6), run `systemctl --user daemon-reload` on meerkat too, so its manager reads the new `ConditionHost=` guards and its timers stay quiet.
5. **Re-pin the host.** On tron, keep the old values as a backup, set the new host and let tron capture its own identity:

   ```bash
   cd ~/.config
   mkdir -p user-services-backup && cp -p user-services-host user-services-host-fqdn user-services-machine-id user-services-backup/
   printf '%s\n' tron >user-services-host
   rm user-services-host-fqdn user-services-machine-id
   ```

6. **Install on tron** from this repository: `./scripts/setup-service`, `./scripts/setup-audit-log-digest`, `./scripts/setup-github-repo-lint` and `./scripts/setup-secret-audit`. Each captures tron's FQDN and `/etc/machine-id`, injects the `ConditionHost=` lines and arms the timers on tron only.
7. **Check that only tron fires.** On tron, `systemctl --user list-timers` lists the timers above with a next run. On meerkat the injected `ConditionHost=` lines name tron, so the units cannot start there even though the files are shared: check that no meerkat-side run appears in `journalctl --user` after the cutover. Never disable timers from the standby (that removes the shared links).

## Validation

Run each unit once on tron and check the evidence:

```bash
systemctl --user start dep-updater.service            # then github-repo-lint.service and secret-audit.service
journalctl --user -u dep-updater.service -n 50        # expect: NOTE: GITHUB_APP_AUTH_ACTIVE job=dep-updater source=local ...
```

To look at the installation's rate-limit bucket, mint a token the way the job does and ask GitHub (from this repository, with the job's env file):

```bash
bash -c 'set -a; source ~/.config/dep-updater.env; set +a; source scripts/lib/github-app-auth; github_app_auth_activate dep-updater && scripts/gh-api api rate_limit --jq .resources.core'
```

- **Attribution.** PRs and comments the job creates show the App's bot as author (`<app-slug>[bot]`), not the operator.
- **Rate limit.** The command above reports the installation's own bucket on GitHub's side, separate from the PAT's. The shared pacing gate (quota cache and rate-limit block) is also kept per installation, under `~/scratch/repository-helpers/github-api-state/app-<installation id>`, so your interactive `gh` sessions and the timers no longer pause each other (set `GITHUB_API_STATE_DIR` to choose another directory).
- **Azure path.** `tests/github-app-auth.test` exercises the Key Vault path against stubbed identity and vault endpoints (success, base64 secret, wrong vault URI, 403, 404, 5xx). In an Azure container, set the `azure-keyvault` variables and run one real job, then look for `source=azure-keyvault` in its output (`--print` modes skip authentication, so they prove nothing here).
- **Mis-configuration fails clearly.** A wrong `GITHUB_APP_SECRET_SOURCE`, a missing key file, a key file readable by others, a vault the identity cannot read, or an unreachable identity endpoint each ends the job with an `ERROR: GITHUB_APP_AUTH_FAILED ... reason=...` line before any GitHub call is made as the operator.

## Container image

The four jobs are also packaged as one image that runs one job and exits (podman units for tron, Azure Container Apps Jobs for Azure), with `scripts/clu-doctor` to check the App connection and permissions. Install steps, the cost model and the Azure template are in [clu.md](./clu.md).

## Out of scope

The Conveyor webhook and event layer for interactive review loops, the house apps' backend migration, the trusted signed-commit gate App (#932) and the full production Azure hosting topology are separate work; this change is the nightly timer fleet and the shared App-auth helper only.
