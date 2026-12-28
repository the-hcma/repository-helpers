using './main.bicep'

// Copy to main.bicepparam (git-ignored by the deploy docs, never commit real values you consider private).
// Identifiers and coordinates only: the App private key and any SMTP password live in Key Vault, never here.
param githubAppId = '123456'
param githubAppInstallationId = '12345678'

// What the jobs act on. One stack per org: deploy again with another namePrefix for a second org or scope.
param org = 'your-org'
param includePrivate = false
param includeRepos = ''              // for example 'app-*,shared-lib'; empty means every repository
param excludeRepos = ''              // for example '*-archive,sandbox'; always wins
param smtpHost = 'smtp.example.com'
param smtpTls = ''                  // '', 'starttls', 'ssl' or 'plain'; empty keeps the sender default (starttls)
param emailHost = ''                // the label in the From display name; empty keeps the container host name
param smtpUser = 'reports@example.com'
param smtpPasswordSecretName = ''   // the vault is created by this deploy: deploy once with '', create the secret, set the name, deploy again
param auditLogTokenSecretName = ''  // same two-step flow; the org owner token (read:audit_log) for the audit-log section
param operatorObjectId = ''         // az ad signed-in-user show --query id -o tsv ; lets you run put-secret (Secrets Officer role)
param reportTo = 'ops@example.com'
param reportFrom = 'clu@example.com'

// Opt-in jobs (both off by default; see docs/clu.md "What runs where").
param enableSecretAudit = false
param enableDepUpdater = false
