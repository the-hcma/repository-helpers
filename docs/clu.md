# clu: the timer fleet as a container (podman host and Azure)

clu packages the daily jobs of this repository (`audit-log-digest`, `github-repo-lint`, `secret-audit`, `dep-updater`) as one container image that runs one job and exits. The name is the program in Tron that keeps the grid tidy while the operator is away. It is one constant (`clu` in the image name, unit names and Azure resources) if you want another.

The same image runs on any Linux service host under podman (systemd timers start it; [home-warden](https://github.com/the-hcma/home-warden) is the first one) and in Azure (Container Apps Jobs start it on a cron). Nothing inside the image stays running, so the scheduler is the only thing awake between runs. The GitHub identity is the org App installation from [github-app-auth.md](./github-app-auth.md) in both places; only the source of the App private key differs.

## What runs where

| Job | podman host | Azure | Notes |
| --- | --- | --- | --- |
| `audit-log-digest` | yes | yes (default) | Light image. The org audit log still needs an owner's `read:audit_log` token (`AUDIT_LOG_DIGEST_TOKEN`), which the installation token cannot replace. Without it the digest still runs and exits 0: the email and the job log carry `NOTE: AUDIT_LOG_NOT_CONFIGURED` and the subject says `audit log not configured`, and only the workflow-file commits are listed. A token that is set and refused (`AUDIT_LOG_TOKEN_REJECTED`, `AUDIT_LOG_ACCESS_DENIED`) still fails the run. podman: put the token in the env file (mode 600). Azure: store it as a Key Vault secret and set `auditLogTokenSecretName`. |
| `github-repo-lint` | yes | yes (default) | Light image. Read-heavy, matches the per-job table in `github-app-auth.md`. |
| `secret-audit` | opt in | opt in (`enableSecretAudit`) | Light image. Enabled daily (`0 5 * * *`) in the samples under the App, as a trial (#963). TruffleHog's GitHub source refuses an installation token (it calls `GET /user`), so under the App the job mirror-clones each repository with a fresh token and scans the clone with `trufflehog git` (#1132); the batch's two-hour limit still bounds the whole sweep. Read the first reports before relying on it. A configuration sets `GITHUB_APP_SECRET_SOURCE_SECRET_AUDIT` from `use_app`. |
| `dep-updater` | opt in | opt in (`enableDepUpdater`) | `full` image (node, pnpm, uv, rust) and a git signing key, because the org requires signed commits. Deploy it in two steps like the SMTP password: leave `depUpdaterSigningKeySecretName` empty, run `put-secret`, then set the name and apply again. Not yet validated end to end; treat the first run as a trial. |

## The image

`container/Dockerfile` has two targets.

- `light` (default): Ubuntu, bash 5, git, gh, jq, ripgrep, curl, openssl, python3 (the Graph mail sender and `clu-config`) and a pinned TruffleHog. It is the small one, so a cold start is fast and cheap.
- `full`: `light` plus node, pnpm (corepack), uv and a rust toolchain with `cargo-outdated`, for `dep-updater`.

`scripts/clu-entrypoint <job>` runs one job (`audit-log-digest`, `github-repo-lint`, `secret-audit`, `dep-updater`) or `doctor`, `version`, `shell`. The CI workflow `.github/workflows/container.yml` builds both targets on every relevant PR and publishes them to GHCR on `main` as `ghcr.io/the-hcma/repository-helpers/clu` and `.../clu-full` (tags `latest` and the 12-character commit). The repository is public and the image holds no secret, so both packages are public (the `the-hcma` packages are) and nothing needs registry credentials: a podman host, tron included, and the Azure jobs pull them anonymously, and the units' `--pull=newer` keeps a host current without a rebuild. GitHub creates a new package as private, so after the first publish of a package make it public once (package settings, Change visibility; the REST API cannot do it); until then neither podman nor Azure can pull it: either do that, or log in (`podman login ghcr.io` on the podman host) and give the Azure jobs registry credentials yourself. An organisation that does not allow public packages builds the image on the host, below.

Build it yourself with `podman build --target light --tag clu:dev --file container/Dockerfile .`.

Old package versions are pruned by `.github/workflows/ghcr-prune.yml` (daily at 06:17 UTC, or by hand), which runs `scripts/ghcr-prune` with the workflow's `GITHUB_TOKEN` (#1101). It keeps the version tagged `latest`, the newest 20 tagged versions (`latest` counts as one) and any tagged version younger than 14 days, and leaves untagged versions alone unless asked (below); a few weeks of commit tags stay, so a host that still runs an older image can pull it. A scheduled run only lists what it would delete until the repository variable `GHCR_PRUNE_APPLY` is `true`: run the workflow by hand first (`apply` false), read the list in the log, then set the variable. A manual run takes `apply`, `keep` and `days` as inputs; `keep` is at least 1, so the newest tagged version always stays and a prune that overlaps a publish never deletes the version that is about to become `latest`. Untagged versions are deleted first, each deletion is logged as it succeeds, and a failed delete stops the run. A commit tag that a host or an Azure job pins (`--image` of `setup-clu-podman`, `image` and `fullImage` of the Bicep parameters) is deleted like any other once it is outside the retention, so list it in the repository variable `GHCR_PRUNE_PROTECT_TAGS` (space separated; the manual input `protect_tags` adds to it) and it stays, and read the dry run for a pinned tag before turning apply on. The version list is a snapshot, so just before each delete the run reads the version's tags again and skips one that has become `latest` or a protected tag since (a publish, a retag, a rollback); a retag in the moments between that read and the delete cannot be excluded, which is why pruning runs at 06:17 UTC and why `keep` is at least 1. Deleting with the workflow's token needs the repository to have the Admin role on each package (package settings, Manage Actions access); Write is not enough and every delete then fails, which fails the run. Untagged versions are kept by default because a pushed image index (a multi-platform image, or the provenance and attestation manifests BuildKit adds) is stored with each child as an untagged version, and deleting a child breaks the tag that kept the index. The images are built with `--provenance=false --sbom=false` and `scripts/clu-image-assert-manifest` fails the publish if the pushed commit tag is an index, before `latest` moves (#1171), so a version published from then on is one plain manifest and an untagged version next to it is a real leftover; the versions published before that each have an index and two untagged children. Set `GHCR_PRUNE_DELETE_UNTAGGED` to `true` (or pass `delete_untagged` to a manual run) only when every tag the run keeps in both packages (`clu` and `clu-full`: `latest`, each retained commit tag and each tag in `GHCR_PRUNE_PROTECT_TAGS`) is one image manifest, which is so once the oldest tagged version the run keeps is newer than that change (the run keeps the newest 20 and every tagged version younger than 14 days, whichever reaches further back, and each protected tag), and `docker buildx imagetools inspect` of a kept tag shows a single manifest; to start clean sooner, run it by hand twice after a publish from this change, both times with `keep` 1, `days` 0 and `delete_untagged`: first with `apply` false and read the list, then with `apply` true, once every tagged version the dry run lists as kept is one image manifest. The run keeps `latest` and any protected tag (a version that is both takes no keep slot, so the next tagged version can stay as well, and the dry-run list says exactly which) and deletes every older tagged version and every untagged version that is more than a day old (a younger untagged version stays until the next run, so one more apply run a day later finishes the clean-up), so clear `GHCR_PRUNE_PROTECT_TAGS` first if a protected tag is an old index. With untagged deletion on, an untagged version is deleted once it is a day old, and the per-version recheck reads only the tags of the version it is about to delete, never the index an untagged child belongs to, so do not retag, roll back or change `GHCR_PRUNE_PROTECT_TAGS` between the dry run and the apply run (repeat the dry run and the manifest check if any of them changed), and keep every kept tag a single manifest for as long as untagged deletion is on, because moving `latest` or a protected tag to an old index would let the next run delete that index's children. This is the registry side. A host prunes its own images after every run (#1166).

A host that cannot pull the packages (an organisation that does not allow public packages, and no registry login on the host; tron is not one of these, it pulls the public images) builds the image from its own checkout and installs the units with that tag: `podman build --target light --tag localhost/clu:local --build-arg CLU_VCS_REF="$(git rev-parse --short=12 HEAD)" --file container/Dockerfile .`, then `scripts/setup-clu-podman --config FILE --image localhost/clu:local`. The units run whatever that tag holds, so rebuild it after every pull of this repository. `CLU_VCS_REF` names the source in the report footer and the `version` line; without it the image says `unknown`.

Things the container needs that a systemd host gave for free:

- **A mail relay.** The image has no local MTA, so `DEP_UPDATER_SMTP_HOST` must be a real SMTP relay (or, on Azure, `mail.transport: "graph"`, below). `localhost` is refused up front with `ERROR: CLU_SMTP_NOT_CONFIGURED`.
- **Configuration through the environment.** The jobs want an env file; the entrypoint leaves an empty `~/.config/dep-updater.env` so the real environment applies, and never overwrites one you mount.
- **State.** `~/scratch/repository-helpers` (the intake ledger, the clean-scan reuse records, timings) is a volume. On a podman host it is a host-local directory, in Azure a 1 GiB file share. Without it a job still runs, but `secret-audit` rescans everything each day.

## Cost on Azure

The design goal is to pay only while a job runs. A Container Apps Job on the Consumption plan has no replicas between runs and no idle charge, and there is no registry bill while the image is a public GHCR package, which is what `deploy/azure/main.bicep` assumes. A private package's pulls count against the account's Packages transfer quota and need a login, so an organisation that cannot publish publicly would need an Azure Container Registry instead; the template does not create one yet (repository-helpers#1092). The standing resources are a Key Vault (per operation), a Log Analytics workspace capped at 0.1 GB a day, a 1 GiB file share and a managed identity.

Billing is per second of vCPU and memory while a run executes, and each subscription gets 180,000 vCPU-seconds and 360,000 GiB-seconds free per calendar month (see [Billing in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/billing)). The template defaults to 0.5 vCPU and 1 GiB per run.

Worst case, if both default jobs ran to their time limits every day (75 minutes and 90 minutes, which real runs should not come close to):

- 9,900 seconds a day at 0.5 vCPU is about 148,500 vCPU-seconds a month, and at 1 GiB about 297,000 GiB-seconds. Both are inside the free grant, if the subscription uses nothing else.
- Adding `secret-audit` (150 minutes a day at its limit) gives about 283,500 vCPU-seconds and 567,000 GiB-seconds. At roughly $0.000024 per vCPU-second and $0.000003 per GiB-second (third-party figures for US East, June 2026; check the [pricing page](https://azure.microsoft.com/en-us/pricing/details/container-apps/)) the overage is about $3 a month.

Actual runs are shorter than their limits, so these are ceilings, not forecasts. The numbers above are arithmetic on those published rates, not a quote.

Why not the alternatives: Container Instances has no built-in scheduler, so something else would have to start it; Azure Functions would need the jobs rewritten, and its long runs (dep-updater takes hours) do not fit its time limits; an always-on VM or Container App pays for the 23 hours of waiting.

## Choosing what the jobs act on

One configuration surface, the same in both environments (`~/.config/clu.env` for podman, the parameters of `deploy/azure/main.bicepparam` for Azure). The entrypoint maps it onto the variables each tool already reads, so the tools work the same outside the container.

| Setting | podman env file | Azure parameter | Meaning |
| --- | --- | --- | --- |
| Org | `CLU_ORG` | `org` | The org the jobs act on. Required: the container never falls back to a built-in default org. |
| Private repositories | `CLU_INCLUDE_PRIVATE` (`0` or `1`) | `includePrivate` | Include private repositories in `github-repo-lint` and `dep-updater`, and in the repository list `secret-audit` writes to its intake ledger. The App installation must cover them. Default: public only. The `secret-audit` TruffleHog sweep itself scans every repository the installation can see, whatever this says (narrow it with the include and exclude patterns), and `audit-log-digest` reads the org audit log, so it does not follow this switch. |
| Include | `CLU_INCLUDE_REPOS` | `includeRepos` | Only repository names matching these globs. Empty means every repository. |
| Exclude | `CLU_EXCLUDE_REPOS` | `excludeRepos` | Never repository names matching these globs. Wins over the include. |

Patterns are comma, space or newline separated globs (`*` and `?`) on the repository name, not `OWNER/NAME`, and match without regard to case. For example `CLU_INCLUDE_REPOS=app-*,shared-lib` with `CLU_EXCLUDE_REPOS=*-archive,sandbox` acts on every `app-*` repository and `shared-lib`, minus the archives and the sandbox. An archived repository is skipped by the tools as before.

The scope applies wherever a tool lists the org's repositories: `github-repo-lint`, `dep-updater --batch --all`, `secret-audit` and its batch run, `audit-log-digest` (for the workflow-file commits it lists), and the TruffleHog org sweep (through its own `--include-repos` and `--exclude-repos`). Two things are deliberately not filtered: a run that names one repository (`--repo OWNER/NAME`), because naming it is a decision, and the org audit log, which is org-wide by nature.

It fails closed. A malformed pattern (anything but letters, digits, `.`, `_`, `-`, `*`, `?`) or an include that holds only separators stops the job before it starts with `ERROR: REPO_SCOPE_INVALID`, and an unset org stops it with `ERROR: CLU_ORG_NOT_CONFIGURED`. A typo never widens the scope to every repository, which matters most for `dep-updater`, which opens pull requests. A filtered listing prints one `NOTE: REPO_SCOPE kept=N dropped=M` line.

A per-tool variable still overrides the shared one, for example `SECRET_AUDIT_ORG=other-org` to sweep a different org from the other jobs.

To see exactly what a configuration will act on before the first scheduled run, use `doctor`: its `repositories in scope` line lists the count and the first names, computed the way the jobs do it, through the installation token.

### More than one org or scope

A GitHub App installation belongs to exactly one org, so a second org has its own `GITHUB_APP_INSTALLATION_ID` (the same App ID and key). Run one instance per org or per scope, each with its own configuration, so a mistake in one never reaches the other.

- podman: install a named instance, `scripts/setup-clu-podman --instance other-org --env-file ~/.config/clu-other-org.env --state-dir /var/lib/repository-helpers/clu-other-org --app-key-file /var/lib/repository-helpers/app-key.pem`. Its units are `clu-other-org-<job>` and it shares nothing with the default install, so it needs the App key mount of its own (the same key file serves both installations).
- Azure: deploy another stack with a different `namePrefix` and its own parameter file. Each stack has its own vault, identity and jobs, so the cost is the few standing resources plus the run time of its jobs.

## Connecting to GitHub

The identity is the org App `conveyorx` (one org App for everything, per #522); do not register another unless it cannot hold the permissions below. A fresh org needs the same steps with its own App.

1. **App permissions.** Repository: `contents` read (write for dep-updater), `metadata` read, `administration` read, `actions` read (write for dep-updater), `pull_requests` read (write for dep-updater), `issues` read, `checks` read, `statuses` read, `workflows` write (dep-updater only). Organization: `custom properties` read. The per-job table with the reasons is in [github-app-auth.md](./github-app-auth.md#permissions-per-job).
2. **Install it on the org** for all repositories (org settings, GitHub Apps, Configure). The number at the end of the installation page URL is `GITHUB_APP_INSTALLATION_ID`; the App ID is on the App's settings page.
3. **Private key.** Generate one in the App settings. It goes to a mode-600 file on the podman host (`--app-key-file`) or into Key Vault (`put-secret`). It never goes into git, an org or repo secret, an env file, a log or an email.
4. **Check the connection.** `clu doctor` mints a token the way the jobs do and probes one read per permission, printing PASS or FAIL for each (`scripts/clu-doctor`, run as `<image> doctor`). It also shows the installation's own rate-limit bucket. Run it after install and after every key rotation.

## Install on a podman host (home-warden first)

The first service host is [home-warden](https://github.com/the-hcma/home-warden): that repository owns the host side (the App key file, the env file, the state directory, the SMTP relay and the service-host guard) and runs the steps below; this repository owns the image, the installers and these docs. The steps work on any Linux host with podman and a systemd user manager.

Prerequisites: podman (rootless) and systemd user units on the host that will run the timers. Nothing here is specific to one machine. The units carry a `ConditionHost=` guard so a standby host that shares the same home directory (NFS) never fires them, and the host it pins to is, in order: `--service-host NAME` (with `--service-machine-id ID`, or the machine-id read from `/etc/machine-id` when you run it on that host), the host `setup-service` recorded in `~/.config/user-services-*` (see [SYSTEMD.md](./SYSTEMD.md#service-host-single-machine-guard)), or else the machine you run it on (it says so). `--no-host-guard` writes units with no guard, for a home directory that is not shared.

The units carry a `# managed-by: setup-clu-podman` line. `scripts/setup-service` (which `start-development --refresh` runs) skips any unit whose first line it is, or a `clu-` unit written before the marker existed (recognised by the installer's own `Description=` line). While an enabled clu timer runs exactly that job on this host (its `Description=` names the job and its host guard names this machine), `setup-service` leaves the bare-metal timer of that job off (and `--status` calls it disabled on purpose), so a refresh does not start a second schedule and a second report; so a refresh of the checkout never removes them. Only `setup-clu-podman` removes its own units: `--uninstall` removes the units of the selected jobs, and a `--config` install deletes the service and timer of a job the configuration now disables (#1103).

Under the GitHub App, a ruleset response has no `bypass_actors` field (GitHub shows it only to an administrator of the repository), so `github-repo-lint` warns that the `OrganizationAdmin` bypass of `protect-main` was not checked and does not fail it; a personal login still judges it (#1105).

```bash
# 1. Host-local state and key, on the host's own disk (not a shared home).
sudo install -d -o "$USER" -m 755 /var/lib/repository-helpers
sudo install -d -o "$USER" -m 700 /var/lib/repository-helpers/clu-state
install -m 600 /path/to/downloaded-app-key.pem /var/lib/repository-helpers/app-key.pem

# 2. Configuration (identifiers and relay; no key bytes). Written for podman --env-file: no quotes.
install -m 600 etc/clu.env.example ~/.config/clu.env
"${EDITOR:-vi}" ~/.config/clu.env

# 3. Turn off the bare-metal timers of the jobs you are moving (the installer refuses to run beside an enabled one).
#    On a host shared over NFS do this only on the service host, and see the cutover notes in github-app-auth.md first.
systemctl --user disable --now github-repo-lint.timer audit-log-digest.timer
#    dep-updater keeps its bare-metal timer until you move it too: that needs the full image and a signing key, so do it as its own
#    cutover (--jobs dep-updater --image <full image>, see the dep-updater notes below) and disable dep-updater.timer then.

# 4. Install the podman timers (preview first with --print).
scripts/setup-clu-podman --app-key-file /var/lib/repository-helpers/app-key.pem --print
scripts/setup-clu-podman --app-key-file /var/lib/repository-helpers/app-key.pem

# 5. Prove the connection, then run one job by hand.
podman run --rm --userns=keep-id:uid=10001,gid=10001 --env-file ~/.config/clu.env \
  --volume /var/lib/repository-helpers/app-key.pem:/run/secrets/github-app-key.pem:ro,z \
  --env GITHUB_APP_PRIVATE_KEY_FILE=/run/secrets/github-app-key.pem \
  ghcr.io/the-hcma/repository-helpers/clu:latest doctor
systemctl --user start clu-github-repo-lint.service
journalctl --user -u clu-github-repo-lint.service -n 50
```

`--jobs` picks the jobs (default `audit-log-digest,github-repo-lint`), `--image` picks the image (use the `clu-full` image for `dep-updater`), `--uninstall` and `--status` do what they say. The timers keep the schedules and time budgets of the bare-metal units (the test suite checks they match). The units pull a newer image when one exists (`--pull=newer`), so a merge to `main` reaches the podman host on the next run.

Moving the service host from one machine to another (meerkat to tron) (re-pinning, stopping the old host, copying `~/scratch/repository-helpers`) is the checklist in [github-app-auth.md](./github-app-auth.md#moving-the-timers-to-tron). With the podman flavour the state directory is `--state-dir` instead of `~/scratch/repository-helpers`, so copy the intake ledger there.

## Install on a podman host from a JSON configuration (tron)

This is the configured way to run one instance, and the one home-warden manages on tron (#1081). The configuration is a JSON file that holds no secret, only references to secrets, and `scripts/clu-config` validates it against `schemas/clu.schema.json`: unknown keys, a missing instance, a password written inline, a `localhost` relay, unsorted keys or lists, and a job argument that is not on that job's allowlist (the digest's `--window-hours` is a one-off look-back that skips the saved checkpoint, so leave it out of a scheduled run unless that is what you want) are all refused, with one `ERROR: CLU_CONFIG_INVALID` line each. A sample for each target is in `etc/clu/` (`the-hcma.example.json` for podman, `brk-labs.example.json` for Azure); every value in them is a placeholder.

```bash
# 1. Check your copy of the sample (no network, no secrets read).
scripts/clu-config check ~/home/hosts/tron/clu/the-hcma.json

# 2. Secrets: one systemd credential per secret, from a file or standard input (never an argument). The units
#    are user units, so encrypt with --user (systemd 256 or newer: confirm `systemd-creds --version` first).
#    The names must match the "name" of each reference in the configuration.
sudo install -d -o "$USER" -m 700 /var/lib/repository-helpers/creds /var/lib/repository-helpers/clu-state
systemd-creds encrypt --user --name=app-key /path/to/app-key.pem /var/lib/repository-helpers/creds/app-key.cred
shred --remove /path/to/app-key.pem   # then repeat for smtp-password and audit-log-token

# 3. Preview first (it refuses a schedule it cannot express), then turn off the bare-metal timers of the jobs you are
#    moving, then install.
scripts/setup-clu-podman --config ~/home/hosts/tron/clu/the-hcma.json --print
scripts/setup-clu-podman --config ~/home/hosts/tron/clu/the-hcma.json
```

Mail TLS: `mail.smtp_tls` is `starttls` (the default, certificate verified), `ssl` or `plain`. `plain` is for a relay on a trusted network that does not authenticate and whose STARTTLS certificate does not name the relay (the verified STARTTLS then fails with `curl: (60)`); it is refused together with `smtp_user` or `smtp_password`, which would cross the wire in the clear.

What the install does: it names the units for the instance (`clu-the-hcma-<job>`), takes each job's schedule from `jobs.<name>.schedule` (a cron that the installer turns into `OnCalendar`, read in the zone named by the top-level `timezone` or a job's own `timezone`, which is `UTC` or an IANA name with an area such as `America/New_York` or `Etc/GMT` (any other bare name, such as `CET`, `EST` or `GMT`, is refused, because systemd can read it as a fixed offset when it matches the host zone abbreviation) and defaults to `UTC`: a zone makes `0 3 * * *` mean 03:00 local time all year, following daylight saving, as the bare-metal timers do, and an unknown zone is refused by `clu-config check` when the host has a zone database, and an Azure target takes UTC only because Container Apps Job crons are UTC; a job with no `schedule` keeps the installer's built-in time, which is 11:00 UTC for the digest but the host's local time for the other jobs, so set one explicitly; a step, a day of the month or a month is refused on podman instead of being approximated, and weekdays are written Monday first, so `0-3` becomes `Mon..Wed,Sun`), loads each `systemd-creds` secret with `LoadCredentialEncrypted=` and mounts it read-only into the container, and runs `scripts/clu-config render` as `ExecStartPre=` of every run. The render writes the `podman --env-file` atomically with mode 600, so a pulled change to the scope, the mail settings, the schedule-independent values or a job's arguments reaches the next run without reinstalling, and a configuration that fails validation stops that run and leaves the last good file in place. What is written into the unit at install time does not follow a pull: the instance, the jobs, the schedules, the state directory and the secret references (which credential file is loaded). Credential mounts carry no SELinux relabel (`:z`); on an enforcing host, confirm the first run can read them before relying on it. After changing one of those, run `scripts/setup-clu-podman --config FILE` again. Renaming the `instance` is the exception: the installer cleans up only the units of the instance in the file, so uninstall with the old file first (`--config OLD.json --uninstall`), then install with the new one, or both instances keep running. Disabling every job is the other exception: the install refuses a configuration that enables nothing, so run `scripts/setup-clu-podman --config FILE --uninstall`, which removes the units of the disabled jobs. The container reads each secret from its mounted file (`*_FILE`), never from the environment, and `mail.display_host` sets the label in the sender name (`audit-log-digest (tron)`).

Limits for now: `--config` has run `github-repo-lint` on tron but not yet every job; only the `systemd-creds` secret source is installed by `--config` (a `local` source is refused), `dep-updater` is installed from a configuration with `enabled: true`, `image: "full"`, `signing_key` (a `systemd-creds` credential mounted into that unit only), `git_user_name` and `git_user_email`; its unit runs the `full` variant of the image (the image repository with `-full` appended, for example `.../clu-full:latest`, the tag unchanged; a digest reference is refused) and keeps the 4.5 hour budget, and an Azure configuration is refused by the podman installer: Azure is deployed with `clu-azure-deploy ... --config FILE` (below) or through its own parameters file.

## Install in Azure

Prerequisites: the Azure CLI logged into the target subscription, a resource group, and the App ID and installation ID from above.

```bash
az group create --name rg-clu --location eastus

# 1. Parameters. Identifiers only; keys, tokens and passwords go to Key Vault, never here.
#    Set operatorObjectId to your own id (az ad signed-in-user show --query id -o tsv): the vault uses RBAC, and
#    Owner or Contributor on the subscription cannot write secrets, so the template grants you Secrets Officer.
cp deploy/azure/main.example.bicepparam deploy/azure/main.bicepparam
"${EDITOR:-vi}" deploy/azure/main.bicepparam

# 2. Preview, then deploy. The JSON configuration must set `target.name_prefix` (3 to 10 lowercase letters or digits). A second stack in the same resource group needs its own namePrefix and --prefix; the deployment
#    name follows the prefix, so put-secret always finds the right vault.
#    Preview, then deploy. The vault is created by this deploy, so a secret that a parameter names (smtpPasswordSecretName,
#    auditLogTokenSecretName) cannot exist yet: leave those names empty now.
# 2b. Or deploy from the same JSON configuration as podman (target.type "azure", for example etc/clu/brk-labs.example.json).
#    `clu-config bicepparam` turns it into the Bicep parameters (a private temporary directory, removed afterwards): the
#    resource group, name prefix, schedules, repository scope, mail transport (the SMTP relay settings, or `graph`, which needs no mail secret) and
#    jobs all come from the file, and a -g, -p or --prefix that disagrees with it is refused. What the template cannot
#    express is refused too: job args, a secret that is not in Key Vault, secret-audit off the App, and audit-log-digest or
#    github-repo-lint set to enabled false (the template always deploys those two). The vault is the one this deploy
#    creates: the template reads every secret from it and ignores the vault_uri of a reference, so keep that field equal to
#    the keyVaultUri output of the deploy. The images are the template's defaults until a parameters file pins them. The first deploy needs --bootstrap, because the secrets
#    the file names cannot exist before the vault does, and --operator with your object id, because Owner and Contributor
#    have no Key Vault data access under RBAC. Then put the secrets and deploy again without --bootstrap.
scripts/clu-azure-deploy what-if -c etc/clu/brk-labs.json --bootstrap --operator "$(az ad signed-in-user show --query id -o tsv)"
scripts/clu-azure-deploy apply   -c etc/clu/brk-labs.json --bootstrap --operator "$(az ad signed-in-user show --query id -o tsv)"
scripts/clu-azure-deploy put-secret -g rg-clu-brk-labs --prefix clulabs github-app-private-key /path/to/downloaded-app-key.pem
# Only when mail.transport is "smtp" or left out (smtp is the default) and the relay needs a password. The shipped sample
# uses "graph", which has no mail secret: after the first apply, grant the identity send access to the mailbox as
# described in "Mail from Azure without a password" below.
scripts/clu-azure-deploy put-secret -g rg-clu-brk-labs --prefix clulabs smtp-password /path/to/smtp-password.txt
scripts/clu-azure-deploy put-secret -g rg-clu-brk-labs --prefix clulabs audit-log-token /path/to/audit-log-token.txt
scripts/clu-azure-deploy apply   -c etc/clu/brk-labs.json --operator "$(az ad signed-in-user show --query id -o tsv)"

scripts/clu-azure-deploy what-if -g rg-clu -p deploy/azure/main.bicepparam
scripts/clu-azure-deploy apply   -g rg-clu -p deploy/azure/main.bicepparam

# 3. Put the secrets into the vault (read from a file, value never on a command line or in output).
scripts/clu-azure-deploy put-secret -g rg-clu github-app-private-key /path/to/downloaded-app-key.pem
scripts/clu-azure-deploy put-secret -g rg-clu smtp-password /path/to/smtp-password.txt        # only if the relay needs AUTH
scripts/clu-azure-deploy put-secret -g rg-clu audit-log-token /path/to/audit-log-token.txt    # only for the org audit log
#    Then set smtpPasswordSecretName / auditLogTokenSecretName to those names in the parameters and run `apply` again.

# 4. Prove the deployment works, then run a job by hand. `verify` starts the doctor job, waits for the execution and
#    exits 0 only when it Succeeded; `apply --verify` does the same right after a deployment (not with --bootstrap).
scripts/clu-azure-deploy verify -g rg-clu
scripts/clu-azure-deploy start  -g rg-clu github-repo-lint
scripts/clu-azure-deploy runs   -g rg-clu github-repo-lint
```

`verify` is the check that a deploy is done. It starts the `doctor` job, polls its execution every `CLU_VERIFY_INTERVAL` seconds (default 15, at least 1, and the last sleep is cut to the time left) for up to `CLU_VERIFY_TIMEOUT` seconds of wall-clock time (default 900: the job's own 600-second timeout plus the time Azure takes to schedule the replica and pull the image; the limit is checked between polls, so a poll that is running when it passes can run on to `CLU_AZ_TIMEOUT`, which must be at least 1 when verifying, and both limits are whole seconds of at most 9 digits, checked before anything is deployed), prints the execution's log when Azure still serves it (it often does not for a finished execution, and then names the `<prefix>-logs` workspace) and exits 0 only when the execution `Succeeded`. A `Failed`, `Stopped` or `Degraded` ending prints one `ERROR: DOCTOR_VERIFY_FAILED execution=... status=...` line and exits 1, and a wait that runs out prints one `ERROR: WAIT_TIMEOUT what=doctor-execution ...` line and exits 1. `apply --verify` runs it after the deployment and exits with its status. It needs the secrets in the vault, so the first deployment (`--bootstrap`) cannot use it: put the secrets, then run `verify` by hand. The result is the container's exit status: `clu-doctor` returns non-zero when a required probe fails and the entrypoint runs it with `exec`, so a failed check fails the execution. The doctor reads GitHub through the App, so a pass shows the App key, the installation and the managed identity's vault access all work; it does not run the other jobs.

What the template creates (`deploy/azure/main.bicep`): a user-assigned managed identity that can read secrets from one Key Vault (the `Key Vault Secrets User` role), the vault (RBAC, soft delete, purge protection optional) with a Secrets Officer role for the operator when `operatorObjectId` is set, a Container Apps environment on the Consumption plan, one Container Apps Job per enabled job on a UTC cron plus a manual `doctor` job that never runs on its own, a capped Log Analytics workspace and a 1 GiB file share mounted at the state path. The dep-updater job works on the container's own ephemeral disk (`CLU_UPDATER_WORKDIR=/tmp/clu-updater`), not on the share, because Azure Files is SMB and cannot hold the named pipes dep-updater creates; it runs at `updaterCpu` 1.0 and `updaterMemory` 2Gi so the replica has about 4 GiB of ephemeral storage, above the 3072 MiB dep-updater needs free. A failed Azure run therefore keeps no recovery checkouts; the next run rebuilds them. The container gets only coordinates (vault URI, secret name, App and installation IDs); it reads the key with its managed identity, so no `az` CLI or client secret is in the image. The cron schedules are UTC and default to the bare-metal times read as UTC; change them with `auditLogDigestCron`, `githubRepoLintCron`, `auditSweepCron` and `depUpdaterCron`.

To run a different build, set `target.image` (and `target.full_image` for dep-updater) in the configuration to a full reference pinned by the 12-character commit tag or by digest (`ghcr.io/the-hcma/repository-helpers/clu:0123456789ab`, `...@sha256:<64 hex>`), or set the `image` and `fullImage` parameters of the template by hand, and deploy again. Configuration validation refuses any other reference, `:latest` included, because it is not a pin; parameters set by hand in a `.bicepparam` are not checked. `clu-azure-deploy apply` prints one `job=image` line per job after the deployment (the template's `jobImages` output), so the build a deployment installed is on screen and the first line of each run (above) says which one actually ran.

Decision: the default stays `latest`. A push to `main` publishes `latest` and the next scheduled run uses it, so a fix reaches Azure with no deploy, and the revision line plus the `jobImages` list show what ran. The cost is that an unreviewed `main` build runs unattended; an operator who wants a reviewed build pins `target.image` to a commit tag or digest, at the price of redeploying to move it. The `light` image serves audit-log-digest, github-repo-lint, secret-audit and doctor, and the `full` image dep-updater, so pin both when dep-updater is enabled.

### Mail from Azure without a password: `mail.transport: "graph"`

Password SMTP AUTH is being retired by Microsoft and is blocked by security defaults, so the Azure instance can send its reports through Microsoft Graph as the stack's managed identity instead. Set `"transport": "graph"` in `mail` and drop `smtp_host`, `smtp_port`, `smtp_user`, `smtp_password` and `smtp_tls` (the schema refuses them together with it). `mail.from` is then the mailbox the mail is sent as, and `mail.to` the recipients. The Azure deploy needs no mail secret for it.

One admin step is needed in the tenant that owns the mailbox, after the first deploy (the identity does not exist before it): register the stack's managed identity in Exchange Online (the `identityClientId` output of the deploy is the `-AppId` and the `identityPrincipalId` output the `-ObjectId` of `New-ServicePrincipal`) and limit it to the `mail.from` mailbox, by one of two procedures that must not be mixed. The mailbox must live in the same Microsoft Entra tenant as the Azure subscription, because the managed identity cannot authenticate to another tenant, and `mail.from` must be the mailbox's user principal name, because Graph finds it by `/users/{id|userPrincipalName}`: when the UPN and the primary SMTP address differ, use the UPN (the report then shows it as the sender), and an alias never works. With RBAC for Applications, do not grant Microsoft Entra `Mail.Send` at all: assign the Exchange "Application Mail.Send" role to the identity through a management scope that matches only that mailbox (an Entra grant would stay tenant-wide, because Exchange role assignments add to it and never narrow it). With the older application access policy, grant Entra `Mail.Send` and add an access policy with `RestrictAccess` for a group that holds only that mailbox. Either way, check that a send as another mailbox is refused. A shared mailbox needs no license for this. Without that grant Graph answers HTTP 403 and the run prints `ERROR: GRAPH_MAIL_FAILED reason=Graph sendMail failed: HTTP 403`. The sender is `scripts/lib/graph-mail` (Python, standard library only), selected by `DEP_UPDATER_MAIL_TRANSPORT=graph`, and every job that mails through `smtp-mail` uses it.

### Failed-execution alerts on Azure: `alerts`

The report email is the only signal a job gives, and it cannot report its own failure (a broken mail send, a job that never starts). `alerts.to` adds a second path that does not depend on the report mailbox: Azure Monitor emails those addresses when a scheduled job execution fails.

```json
"alerts": { "to": ["ops@example.com"] }
```

- **What it watches.** A log alert rule reads `ContainerAppSystemLogs_CL` every 5 minutes over a 15 minute window for `Reason_s` of `BackoffLimitExceeded` or `DeadlineExceeded` (a job that runs past its replica timeout) on the scheduled jobs. A failed execution leaves the first row a few seconds after its container exits, and a successful one leaves `Completed` instead (seen on the first Azure instance), so the alert does not wait for the replica timeout. Each failed execution is its own alert, named by `JobName_s` and `ExecutionName_s`, and the email comes from an action group with the common alert schema.
- **The log cap.** The workspace stores at most 0.1 GB a day (`workspaceCapping.dailyQuotaGb`). After a day of very verbose logs the cap stops ingestion, and the rows the alert reads are not stored, so a failure late in such a day can go unreported. Raise the cap if that matters.
- **What it does not watch.** The manual `doctor` job, whose result whoever starts it reads.
- **A job that stopped running.** A second rule, `<prefix>-job-missed`, runs every hour over a 26 hour window and alerts for each watched job that left no system log row at all, because a job that never started leaves no failure row for the first rule to see. 26 hours is a day plus two hours of slack, which suits the daily schedules; it assumes the default daily cron of each job (`auditLogDigestCron`, `githubRepoLintCron`, `auditSweepCron` and `depUpdaterCron` can be changed, and nothing checks that they stay daily). A job on a longer schedule fires the alert once when it passes 26 hours and the alert stays fired until the job runs (a stateful alert does not email again while it stays fired), and `alerts.exclude_jobs` is the only way to prevent it, which also turns off that job's failed-execution alerts, because both rules watch the same list. The rule uses a 2 day window with the query keeping the last 26 hours, because log alerts accept only fixed window sizes. A new instance, or a job added later, alerts until its first run and then resolves by itself. A job that runs but fails is the first rule's business, and a day on which the workspace cap stopped ingestion can look like a missed run.
- **A findings exit does not count.** `github-repo-lint` exits 4 when it audited and found failing repositories, and the container entrypoint ends that job with 0 (`NOTE: CLU_LINT_FINDINGS`), so a daily run with findings neither fails the unit nor alerts: the report email carries the findings. Exit 1 (no repository list, a scope error, a crashed audit, findings that are all GitHub API errors, which say nothing about the repositories, or an audit worker that died) and 2 (the App token could not be minted) still fail the job and alert (#1095). `audit-log-digest` is the exception to exclude with `alerts.exclude_jobs` while the instance leaves the audit-log token out on purpose (it ends Failed every day, see #1154).
- **No alerts block, no resources.** Without `alerts`, the template creates no action group and no rule. Deployments are incremental, so removing the `alerts` block (or excluding every scheduled job) from an instance that already has them does not delete them: delete the action group and both rules (`-job-failed` and `-job-missed`) by hand. `alerts` needs an Azure target, and `alerts.to` and `alerts.exclude_jobs` are sorted lists.
- **Log ingestion delay.** The rule reads logs, so an alert can arrive a few minutes after the failure. The 15 minute window is wider than the 5 minute step so a row that is ingested late is still seen, and the rule is stateful (`autoMitigate: true`): each failed execution fires one alert, which stays fired while its row is inside the window, so the overlapping evaluations do not email again. The alert resolves about 15 minutes later and Azure Monitor sends a second, "resolved" email for it, so expect two emails per failure.
- **Not yet proven on a live instance.** The template compiles and the failed-execution query matches what the first instance logged, but nobody has seen an alert email arrive, and the missed-run query has not been run against a real workspace. The last box of the alerting group in #1157 is to fail a job on purpose on a throwaway copy and watch it arrive.

### A monthly budget on Azure: `budget`

The jobs bill only while they run, so the expected bill is small, and a number that is far above it is the sign of something wrong (a job stuck in a loop, a log cap that was raised). `budget` adds a Cost Management budget on the resource group that emails you before that gets expensive.

```json
"budget": { "monthly_amount": 50, "to": ["ops@example.com"] }
```

- **What it sends.** Cost Management emails the recipients when the actual cost of the month passes 80% and 100% of `monthly_amount`, and when the forecast for the month passes 100%. The amount is a whole number in the currency of the Azure billing account, and `to` takes at most 5 addresses (a Cost Management limit).
- **Visibility, not a limit.** A budget stops nothing: the jobs keep running past 100%. It is the second signal after the failure alerts, for a cost that grows without anything failing.
- **Delay.** A budget is slow by design. Cost data can take up to 72 hours to reach Cost Management on a pay-as-you-go subscription, budgets are then evaluated about every 24 hours, and the email follows within about an hour. A runaway job is therefore noticed a day or more later, not within minutes. Use the failure alerts for what must be seen at once.
- **No budget block, no resource.** Without `budget` (or with an amount of 0 or no recipient in the template parameters) the template creates no budget. Deployments are incremental, so removing the block from an instance that already has a budget does not delete it: delete the `<prefix>-monthly` budget in the portal or with `az consumption budget delete`.
- **Start date.** Without `start_date` the budget starts in the month of the deployment (the first day of that month, read from `utcNow` at deploy time). A redeploy in a later month would then send a different start date for the same budget, and Azure has refused a changed start date on an existing budget before, so after the first deploy pin it to that month: `"start_date": "2026-12-01"` (the first day of a month).
- **Not yet proven on a live instance.** The template compiles and the parameters render, but no budget has been created in a real subscription, so whether a redeploy with an unchanged start date is accepted and whether the emails arrive are unconfirmed. The cost figure for the two daily jobs also still has to be measured from real runs (the last boxes of group 4 in #1157).

## Which organizations can have the audit-log digest

The org audit-log REST API exists only for organizations on GitHub Enterprise Cloud. On a free or team plan it answers 404 to every token, whatever its scopes, so `audit-log-digest` has nothing to read there: set `jobs.audit-log-digest.enabled` to `false` in that instance's configuration instead of leaving it to report `AUDIT_LOG_NOT_CONFIGURED` every day. `gh api orgs/<org> --jq .plan.name` shows the plan.

Where the audit log exists (an Enterprise Cloud organization, for example one in a separate GitHub enterprise), the digest needs an org owner's token: a classic token with the `read:audit_log` scope, or a fine-grained token with the organization permission Administration: read (GitHub's audit-log API accepts either). The account must be an owner of the org, and the token must be authorized for SSO when the org enforces it.

### One account, two tokens

When one account owns both the approver token and the audit-log token, keep them as two tokens, each in its own credential: the approver token has one permission (Pull requests: read and write) and only reaches the dep-updater unit, the audit-log token has `read:audit_log` and only reaches the digest unit. Never reuse one token for both, because a token that can read the audit log and approve pull requests turns a leak of either job into both. Each has its own expiry, so renew them separately. The approver's expiry is mailed for you; the audit-log token is not yet.

## Approver token

An App cannot be a code owner, so every dep-updater pull request waits for a person. With the default `--merge-via gh`, dep-updater now stops waiting once a PR is green and armed (`NOTE: AWAITING_OWNER_REVIEW`, listed under "Waiting for approval" in the report, never a failure). With an `approver` configured it also approves the PR itself, as a separate reviewer account that CODEOWNERS names (repository-helpers#1156). The merge still goes through the merge queue.

Configure it on the `dep-updater` job: `"approver": {"login": "<reviewer>", "token": {"source": "systemd-creds", "name": "clu-pr-approver-token", "file": "/var/lib/repository-helpers/creds/clu-pr-approver-token.cred"}, "warn_days": 14}`. Podman target only for now.

### What the token can do

The token is a mounted file that only `scripts/lib/pr-approve` reads, and the job's environment holds its path, never its value. The file is still readable by the job's own user, so dependency code that dep-updater runs (install scripts, `build.rs`) could read it, and whoever holds it can approve pull requests in the repositories it reaches. Keep it to one permission and the in-scope repositories, prefer a dedicated reviewer account, and renew it before it expires.

### Mint the token

The reviewer account needs write access on the in-scope repositories and a CODEOWNERS entry. Sign in as that account and open the pre-filled form (the repositories cannot be pre-filled and you still click Generate token): `https://github.com/settings/personal-access-tokens/new?name=clu-approver&description=clu+dep-updater+approver&target_name=<org>&expires_in=30&pull_requests=write`. Choose "Only select repositories" and pick the in-scope ones, keep Pull requests: Read and write as the only permission, and use the shortest expiry the org allows. If the org requires approval of fine-grained tokens, the token stays pending until an owner approves it.

### Store it on the podman host

Never paste the token into a chat, issue, log, argument list or environment variable. On the host, read it without echo and encrypt it straight into the credential file: `read -rs T && printf '%s' "$T" | systemd-creds encrypt --user --name=clu-pr-approver-token - /var/lib/repository-helpers/creds/clu-pr-approver-token.cred; unset T`. Then rerun `setup-clu-podman --config FILE` once. A plain `clu-doctor` run does not see the token (it is mounted on the dep-updater unit only) and says so. The expiry email is the dependable signal: the batch run checks the token on every run. A run that approves a PR also prints `NOTE: APPROVER_TOKEN_EXPIRES`, and `clu-doctor` reports the token only when it runs with the dep-updater unit's mounts and environment.

### Renew, and what expiry looks like

Mint a new token the same way, re-create the credential (the next run loads it at unit start), then confirm it with a one-off check that reads it the way the unit does: `systemd-creds decrypt --user --name=clu-pr-approver-token FILE - | python3 -I scripts/lib/pr-approve check --login LOGIN --token-file /dev/stdin` (it prints the login and the days left, and never the token), and only then revoke the old token in GitHub. A run that approves a PR prints `NOTE: APPROVER_TOKEN_EXPIRES days=N` at or below `warn_days`, and `dep-updater-batch-run` checks the token on every run and emails once at `warn_days`, once at 7 days and daily from 3 days; an expired or rejected token (`ERROR: APPROVER_TOKEN_INVALID`, a `clu-doctor` FAIL) mails at once and then daily. A token file that is missing or empty, or a token for another login, is mailed the same way as an expired one. Meanwhile PRs simply wait for the owner and nothing is lost. The email never contains the token.

## Rotation

Both hosts rotate the same way (GitHub Apps hold two keys at once): generate a new key in the App settings, put it where the job reads it (replace the file on the podman host atomically, or `put-secret` a new version in Key Vault), run `doctor`, then run each job that reads a key once (`clu-azure-deploy start` and `runs` in Azure, `systemctl --user start` on a podman host) and confirm it finished successfully. Delete the old key only after that: `doctor` exercises the `github-repo-lint` path only, and in Azure it reports that the run started, not that it finished. No image rebuild or restart is involved. See [github-app-auth.md](./github-app-auth.md#rotation).

## Requirements for every job

These hold for each job the entrypoint runs, and a new job follows them: it runs as the unprivileged `clu` user with nothing that needs root; it creates the directories it needs itself when it starts, and does not write into the application checkout, which is read-only because the image is the version; it selects repositories with the same shared scope filters as every other job (non-archived repositories of the org, minus the excluded ones, narrowed by the include list, see [Choosing what the jobs act on](#choosing-what-the-jobs-act-on)), which does not make the resulting sets identical: `audit-log-digest` deliberately includes private and archived repositories so a change made before archival stays reportable, `CLU_INCLUDE_PRIVATE` does not reach it, and the `secret-audit` sweep ignores it; a tool that scans repository contents and cannot use the App's installation token is fed local clones made with that token, never a second credential (the one exception is `audit-log-digest`, whose audit API has no clone to read and which keeps its owner's `AUDIT_LOG_DIGEST_TOKEN`); a pinned external tool is to be updated by dep-updater after the release-age cooldown (not built yet, #1134); and a host need is to be named and checked up front, free disk first (not built yet: today the entrypoint checks nothing, and dep-updater's own 3072 MB free-space floor is the one check that exists, #1130). The same list is in `AGENTS.md`.

## Known limits

- `dep-updater` in a container is unproven: it needs the `full` image, a signing key whose public half is registered on the account of the commit author (`CLU_GIT_SIGNING_KEY_FILE`, `CLU_GIT_USER_NAME`, `CLU_GIT_USER_EMAIL`; the entrypoint copies the key to a private file because `ssh-keygen` refuses a world-readable one), and the `gh stack` extension has not been confirmed in the image. Python support in the container is uv-first: a repository with a `uv.lock` gets the full treatment, including the `pip-audit` security scan (run through `uv`). `poetry` and `pipenv` are installed so `dep-updater` can pick them for a repository with `poetry.lock` or `Pipfile.lock`, but the image has no `pip-audit` for those, so their security scan is skipped (a bump still follows the 9-day release-age rule). A repository with only a `requirements.txt` is not supported in the container: `dep-updater` lists the installed packages and the fresh image holds none of the project's, so keep such a repository on a bare-metal timer. The limits in `github-app-auth.md` (environment approvals, code owner review) apply unchanged.
- `secret-audit` under the App is a trial until #963 shows that TruffleHog accepts an installation token and that a full sweep fits inside the one-hour token: either failure shows as an authentication error in that day's report, and the next day's run starts again. To turn it off, set `enabled` to false and run `setup-clu-podman --config` again: the installer removes the unit of a job that is not enabled, and editing the file alone leaves the installed timer running.
- One identity reads the whole Azure vault. Every job (and `doctor`) runs as the same managed identity, so a credential stored in the vault (the audit-log token, the signing key) is readable by every job even though the template only injects it into the job that needs it. The vault is dedicated to the stack, which bounds the exposure to the stack. A per-job identity with a per-secret grant is the stricter design; it is not built yet.
- The Azure deployment is incremental. Turning `enableSecretAudit` or `enableDepUpdater` off omits that job from the template but does not delete one that exists: delete it with `az containerapp job delete`. Changing `operatorObjectId` adds a Secrets Officer assignment for the new principal and leaves the old one: remove it with `az role assignment delete`. Re-applying successfully does not prove either authority is gone.
- The `dep-updater` job runs as the unprivileged `clu` user and creates what it needs itself: the scan root (`DEP_UPDATER_BATCH_SCAN_ROOT`, an empty directory by default, so each repository is cloned ephemerally) and its temp workspace. It does not refresh the checkout inside the image (`NOTE: GIT_FETCH_SKIPPED`): the image is the version, and a newer one comes from pulling the image. The batch also wants 3072 MB free in its temp workspace, and rootless podman keeps an ID-mapped copy of each image (about the image size again), so size the host disk for both.
- **Scratch use of a `dep-updater` run (#1139).** A full run on tron (image revision 85dad7f) used about 6 GB at its peak. Inside the container `/home/clu` grew to 3.0 GB (`~/.cache/uv` 1.8 GB, `~/.rustup/toolchains` 0.6 GB, `~/.cargo` 0.35 GB) and `/tmp/clu-runner-sessions` to 0.36 GB; on the host the state directory's `tmp` held 1.8 GB at the peak (worktrees and clones of the repositories in progress) and 0.4 GB after the run ended. The container's own layer goes away with the container, so only the state directory outlives a run. The entrypoint therefore points the uv and npm caches (and `XDG_CACHE_HOME`) at one `clu-cache.*` directory under the job's temp workspace and removes it when the job ends, whatever the exit status (the job runs in its own process group, `podman stop` reaches all of it, and the cache goes only after the group is empty); one left by a run that was killed outright is swept at the next start once it is more than 12 hours old. The pnpm store stays where pnpm puts it, because a resumed worktree keeps the `node_modules` of the store it was installed from and a store at another path makes pnpm ask to purge them, which fails without a terminal. `RUSTUP_HOME` and `CARGO_HOME` are not caches (the toolchain and `cargo-outdated` are installed there by the image), so they stay, and the runner sessions stay in the container's `/tmp`, which keeps captured output off the persisted volume and disappears with the container. The batch's stale-root reaper also removes `dep-updater-wt-*` worktrees and retained clone and result directories older than three days at the start of the next run (a worktree that a `.dep-updater-state-*` file still names is kept with the clone root behind it, because that run can be resumed, and nothing is deleted when a state file cannot be read). The caches now count against the state directory while a run lasts, so size its filesystem for about 4 GB of `tmp` at the peak (the measured 1.8 GB of worktrees and clones plus about 2 GB of tool caches) plus the 3 GB free space the batch asks for, about 7 GB.
- **Disk space on a podman host (#1130).** A rootless unit that maps the user namespace (the units here use `--userns=keep-id`) makes an ID-mapped copy of every layer of the image before the first run, so an image needs about its own size again on top of itself, plus room for a pull in progress. Plan for 2.5 times the size of each image on the filesystem that holds podman's storage (`podman info --format '{{.Store.GraphRoot}}'`): about 1 GB for the light image (about 400 MB) and about 5.5 GB for the `clu-full` image (about 2.2 GB), added up when a host runs both. The `dep-updater` job also wants 3 GB free in its own temp workspace, which is under the state directory (`--state-dir`, `CLU_UPDATER_WORKDIR`) and may be a different filesystem: that space is separate, and the installer's check does not count it. When there is not enough, a run fails at container creation with `storage-chown-by-maps: lchown ...: no space left on device` before any job code runs, the unit exits with status 125, and every later podman command fails with `loading primary layer store data: ... no space left on device` until space is freed. `setup-clu-podman` checks this at install time against the images it will run and prints one `NOTE: CLU_DISK_OK ...` line, or `WARNING: CLU_LOW_DISK path=... free_mb=... need_mb=... images=...` when the free space is short; it warns and still installs, because the disk can be grown afterwards. An image that is not stored yet needs the whole 2.5 times from free space (its size is estimated); one already stored has its own bytes out of the free space, so the check asks for the other 1.5 times (the copy and pull room), using the stored size. An old image keeps its space until it is pruned (#1102): every unit runs `podman image prune --force` after its job (`ExecStopPost`, also after a failed run), so the untagged image that `--pull=newer` leaves behind is removed at once and never piles up (#1166); an image a container still uses is kept, and a tagged image (the other image of the host, an old tag) is never removed. A host installed before that change needs the installer run again, the way it was installed (`--config FILE`, or its original flags), for its units to pick it up.
- `doctor`'s `repositories in scope` line is the list for `github-repo-lint` and `dep-updater`, with archived repositories marked `(archived)`; both `github-repo-lint` (#1114) and `dep-updater` skip them in an organization run, and `github-repo-lint --repo OWNER/NAME` still audits one. It is not a preview of every job: `audit-log-digest` also reads private and archived repositories for workflow commits, the `secret-audit` sweep scans every visible repository, and a per-tool org override (`GITHUB_REPO_LINT_ORG`, `SECRET_AUDIT_ORG`, ...) can point a job at another org.
- A new state directory has no intake ledger. `github-repo-lint` treats an absent ledger as advisory, but a ledger with no entry for a repository fails the strict intake check, so install `secret-audit` too (it writes the entries) or copy the old ledger across once (#1105); `clu-doctor` says whether the file is there (`INFO  secret-audit intake ledger`).
- The intake ledger moves with `--state-dir` (or the Azure file share). The default install moves `github-repo-lint` (the reader) and, with `--jobs secret-audit`, its producer; if you move only the reader, copy the old `secret-audit-intake.json` across once and install `secret-audit` too, because an absent ledger is advisory and a stale one ages out the strict check.
- The audit-log digest still needs an owner token for the org audit log (`AUDIT_LOG_DIGEST_TOKEN`, see the table above); `clu doctor` reports whether the installation token can read it itself (it should print INFO, not PASS, because only the owner's token can).
- The Azure template was compiled and reviewed but not deployed from CI: run `what-if` and read it before `apply`.
- Azure Files is an SMB share, so file locks there are local to one run. That is fine because each job is one execution; do not point two executions of the same job at one share at once.
- Azure Files has no Unix file permissions, so `chmod` on the state share is refused. The jobs treat that as a warning and carry on (`WARNING: could not chmod 0600 ...`), so the `0600` that keeps the batch log and the scan transcripts private on a podman host does not apply there. On the share, privacy comes from the storage account's credentials: the template turns off public blob access and requires HTTPS with TLS 1.2, but it does not restrict the network or disable shared-key access, so anyone who holds the storage account key can read the share. Keep that key out of reach and do not mount the share anywhere else. The first `secret-audit` run on Azure ended in about 40 seconds on this refusal before TruffleHog started (#1154); after the change, read the log of the first full run before calling the job working, because the lock file, the intake ledger and the clean-scan record live on the same share and the next unsupported call may stop it.
- The images are `linux/amd64` only. The Container Apps and the podman host both run amd64, so the workflow builds no arm64 image (a multi-arch build would double the build time and nothing uses it). On an arm64 machine (Apple silicon), run a local container under emulation with `podman run --platform linux/amd64 ...` (or `docker run --platform linux/amd64 ...`); without it the pull fails with a manifest error for the platform.

## What is in an image

`clu-entrypoint version` (and `doctor`, as its first lines; the program is `scripts/clu-version`) prints the image's identity and the version of every tool a job runs, so a report pasted into an issue is enough to reproduce a run with the same tools: the build (12-character commit and full revision, the same values as the `org.opencontainers.image.version` and `.revision` labels), the target (`light` or `full`), the architecture, and `bash`, `git`, `gh`, the `gh-stack` tag, `jq`, `trufflehog`, `uv`, `python`, `node`, `npm`, `corepack`, `cargo`, `cargo-outdated`, `poetry` and `pipenv`. A tool the image does not have prints `not installed`, which is expected for the light image: it carries `bash`, `git`, `gh`, `jq`, `trufflehog` and `python`, and `uv`, `corepack`, `node`, `npm`, `cargo`, `cargo-outdated`, `poetry`, `pipenv` and the `gh-stack` extension are only in the full image. `pnpm` is not listed because each repository's `packageManager` picks it and corepack downloads it on first use. In the full image `uv` must be 0.10.12 or newer: older releases re-resolve the whole lockfile and bypass the release-age gate (#1160), so a bug report from a run with an older `uv` is that bug.

## Which build ran: the first line of every run

Every scheduled job (`audit-log-digest`, `github-repo-lint`, `secret-audit`, `dep-updater`) starts by writing one line to standard error, before it does anything else: `clu <version> (<revision>) job=<job> target=<light|full>`. A run in the platform's log, a Container Apps execution or a journal entry, can therefore be tied to the commit of the image that produced it, which matters while the jobs run the `latest` tag and a push to `main` reaches the next run with no deploy. It is on standard error so a job's own output is unchanged, and an image built without the build arguments shows the Dockerfile defaults, `clu dev (unknown) job=... target=...` (the target is always set by the image). In Azure it is the first line of the execution's console log (see the next section). `version` and `doctor` print the longer block above instead, and `shell` and `--help` are not runs.

## Reading the full log of an Azure run

The execution list (`clu-azure-deploy runs`) gives a status, not the output. The container's console output goes to the Log Analytics workspace of the stack, in the table `ContainerAppConsoleLogs_CL` (the table without the `_CL` suffix is empty). Take the execution name from `runs`, then run, with the workspace's customer id:

```bash
az monitor log-analytics query --workspace <customerId> --output tsv --analytics-query \
  "ContainerAppConsoleLogs_CL | where ContainerGroupName_s startswith '<execution name>' | order by TimeGenerated asc | project TimeGenerated, Stream_s, Log_s"
```

Things that surprise people:

- Ingestion lags by a few seconds, and the end-of-execution system rows can take up to three minutes: query about five minutes after the run ends.
- Several lines can share one `TimeGenerated`, so the order is reliable only to the second.
- `first` is a reserved word in the query language: name a variable `t0` or `t1`, not `first`.
- A workspace with a daily ingestion cap (the template sets a small one) stops ingesting when it is reached, and the rest of that day's output is lost without a message. The reset hour is the workspace's own, not always 09:00 UTC: read it on the workspace's Daily Cap page, and look for the event the workspace records in its `Operation` table when the cap stops ingestion. A log that ends in the middle of a run may be that, so check the cap before concluding the run crashed.

## Operating the Azure instance

The commands below use the example resource group `rg-clu-brk-labs` and prefix `clulabs`. Nothing here has been run against a live instance yet except where it says so, and the Azure CLI commands that delete resources have not been exercised on this stack.

### Rotate the GitHub App private key without a gap

A GitHub App holds two private keys at once, and the jobs read the current version of the Key Vault secret each time they start (the template sets no `AZURE_KEYVAULT_SECRET_VERSION`), so a new key takes effect on the next run with nothing to restart.

1. In the App settings, generate a new key. The old one stays valid.
2. Store it as a new version of the same secret, from the downloaded file: `scripts/clu-azure-deploy put-secret -g rg-clu-brk-labs --prefix clulabs github-app-private-key /path/to/new-key.pem`. The value never goes on a command line or into a log. Keep the old key's file until step 5, because the way back below needs it.
3. Run `scripts/clu-azure-deploy verify -g rg-clu-brk-labs --prefix clulabs`. A pass proves the new key mints an installation token and passes the permission probes of the doctor job.
4. The doctor job does not do each job's own work, so start every scheduled job the instance deploys once (`secret-audit` and `dep-updater` are created only when their `enabled` was true at an `apply`, and the sample file leaves `dep-updater` off, so starting one that was never created fails; one created earlier stays until it is deleted, as "Redeploy, roll back, run or disable one job" explains) (`scripts/clu-azure-deploy start -g rg-clu-brk-labs --prefix clulabs github-repo-lint`, and the others the same way) and confirm with `runs` that it Succeeded, or wait for each one's next scheduled run. Every scheduled job must end Succeeded, `audit-log-digest` included: with no audit-log token it exits 0 and prints `NOTE: AUDIT_LOG_NOT_CONFIGURED`, so a Failed digest after a rotation is a real failure. The one exception is `secret-audit` ending Failed with exit 183: that is a credential finding, so read its report instead of treating it as a rotation failure. It proves the new key worked only if the output has no `ERROR: SECRET_AUDIT_SCAN_FAILED` line, because a sweep can find credentials in one repository and fail to renew the App token for another, and the finding then hides an incomplete scan: with that line present, treat the run as failed and fix it before deleting the old key.
5. Only then delete the old key in the App settings, and delete both key files (the old and the new one) from the machine that held them.

If the new key turns out to be wrong, the old one is still valid in GitHub: `put-secret` the old file again, which makes it the current version, and the next run uses it. If the old file is already gone, generate another key in the App settings and store that one the same way: Key Vault keeps the old versions, but `put-secret` can only send a file.

### What a failed run means

The container's exit status is the job's result. Retries are off (`replicaRetryLimit` is 0), so one non-zero exit is a `Failed` execution, and the system log shows it as `BackoffLimitExceeded`. A run that goes past its replica timeout is ended and logs `DeadlineExceeded`. The timeouts are 75 minutes for `audit-log-digest`, 90 for `github-repo-lint`, 150 for `secret-audit`, 270 for `dep-updater` and 10 for the manual `doctor`. The failed-execution alert watches both reasons.

- **Findings are not a failure.** `github-repo-lint` exits 4 when it audited and found failing repositories, and the entrypoint ends the job 0 with `NOTE: CLU_LINT_FINDINGS`, so the execution is `Succeeded` and the findings are in the emailed report. A `Failed` `github-repo-lint` means the run broke somewhere other than by finding failing repositories: before the audit (mail or secret configuration, an `ERROR: CLU_...` line), in the audit or the App token, or afterwards in the report (for example `ERROR: GRAPH_MAIL_FAILED`). Read the last `ERROR:` line of its output to see which.
- **`secret-audit` exit 183 is a finding, not a crash.** TruffleHog found matching credentials, the batch run reports `SECRET_AUDIT_LEAK` and keeps 183 as the job's exit status, so the execution is `Failed` and the failed-execution alert fires. Read the report email, treat each match as a leaked credential to revoke and rotate, and do not just start the job again.
- **Any other non-zero exit is a crash** of that job. A configuration problem stops the job before it starts its work and prints one `ERROR: CLU_...` line (for example `CLU_ORG_NOT_CONFIGURED`, `CLU_SECRET_UNREADABLE` or `CLU_SIGNING_NOT_CONFIGURED`), so look for the last `ERROR:` line first.
- **No execution at all** is a different failure: the missed-run alert fires for a scheduled job that left no system log row in 26 hours.

To read a failed execution, take its name from `scripts/clu-azure-deploy runs -g rg-clu-brk-labs --prefix clulabs JOB`, then read its output from the Log Analytics workspace as described in "Reading the full log of an Azure run". The first line of the output names the build that ran (`clu <version> (<revision>) job=... target=...`), which tells you whether the failure is in the image you think you deployed. Once the cause is fixed, `start` the job again by hand.

### Redeploy, roll back, run or disable one job

There is no per-job deployment: `apply` deploys the whole template, and what has not changed is left alone. After a configuration change, preview it with `what-if` and deploy with `apply --verify`, so a deployment that leaves the doctor job failing does not look finished.

- **Run one job now:** `scripts/clu-azure-deploy start -g rg-clu-brk-labs --prefix clulabs JOB`.
- **Roll back a bad build.** The jobs run the `latest` image unless the configuration pins one, so a bad push to `main` reaches the next scheduled run. Set `target.image` (and `target.full_image` when `dep-updater` is enabled) to the full reference of the last good build (for example `ghcr.io/org/repo/clu:0123456789ab`, the image path with the 12-character commit tag, or `@sha256:` and a digest; a bare tag is refused by the schema) and run `apply`; the `job=image` lines it prints show what was installed. To follow `main` again, remove the two fields and run `apply`.
- **Roll back a configuration change:** `apply` the previous configuration file.
- **Disable a job on purpose.** The template has no pause switch. `secret-audit` and `dep-updater` are deployed only while their `enabled` is true, but a deployment is incremental, so setting it to false does not delete a job that already exists: delete it with `az containerapp job delete --resource-group rg-clu-brk-labs --name clulabs-<job>` (for example `clulabs-secret-audit`), check that it is gone with `az containerapp job list --resource-group rg-clu-brk-labs --query '[].name' --output tsv`, and the next `apply` with `enabled` true creates it again. `audit-log-digest` and `github-repo-lint` are always deployed. To stop a job's failures from alerting while it is expected to fail, list it in `alerts.exclude_jobs`.

### Redo the steps an administrator does outside the deploy

Two things are done by a person with the right to do them, not by the deploy, and either can need doing again.

- **The mail grant (`mail.transport` `graph`).** The managed identity is named `<prefix>-id`, so a redeploy with the same prefix keeps it and the grant stays valid. A stack that was deleted and created again, or one deployed under a new prefix, has a new identity with a new `identityClientId` and `identityPrincipalId`: redo the Exchange registration and the mailbox-scoped role for it as described in "Mail from Azure without a password", and check that a send as another mailbox is refused. The sign that it is missing is `ERROR: GRAPH_MAIL_FAILED` with HTTP 403 in a job's log.
- **The operator's Key Vault role.** The vault uses RBAC, so putting a secret needs the Secrets Officer role, which the deploy grants to the object id given as `--operator`. If `put-secret` is refused with a 403, run `apply -c CONFIG --operator "$(az ad signed-in-user show --query id -o tsv)"` again as the person who needs the role.

## Cutting over the digest checkpoint

The audit-log digest keeps its checkpoint in the state directory. Before moving the digest from the bare-metal timer to `clu` (or to fresh state), stop the old timer so no writer is running, copy `audit-log-digest` state to the new state directory or share, run one delivery and confirm the email arrives, then disable the old timer. To roll back, stop the `clu` timer and re-enable the old one with the copied state. Starting from empty state re-sends the lookback window once.

## What a scoped digest covers

The digest's workflow-file commit section covers only repositories in scope (`CLU_INCLUDE_REPOS` / `CLU_EXCLUDE_REPOS`), so a "none" there means none in scope, not none in the org. Widening the scope later does not report past changes; the org audit log itself stays complete.
