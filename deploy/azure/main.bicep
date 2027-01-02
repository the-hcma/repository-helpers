// clu on Azure: the repository-helpers timer fleet as Container Apps Jobs (repository-helpers#958).
//
// Cost shape: a Container Apps Job on the Consumption plan is billed only for the seconds a run executes, so a
// daily job that runs minutes costs close to nothing and nothing is billed between runs (no replicas, no always-on
// plan, no registry: the image is public on GHCR). The only standing resources are a Key Vault (per-operation
// pricing), a Log Analytics workspace (daily-capped), a 1 GiB file share and a managed identity.
//
// Scope: resource group.  Deploy with scripts/clu-azure-deploy (which runs what-if first), not by hand.
targetScope = 'resourceGroup'

@description('Name prefix for every resource (letters and digits, 3 to 10 characters).')
@minLength(3)
@maxLength(10)
param namePrefix string = 'clu'

param location string = resourceGroup().location

@description('Image for audit-log-digest, github-repo-lint, secret-audit and doctor (target "light"). The default follows :latest, so a push to main reaches the next run; pin a commit tag or digest (target.image in a configuration) to run a reviewed build.')
param image string = 'ghcr.io/the-hcma/repository-helpers/clu:latest'

@description('Image for dep-updater (target "full"); only used when enableDepUpdater is true.')
param fullImage string = 'ghcr.io/the-hcma/repository-helpers/clu-full:latest'

@description('Numeric GitHub App ID (an identifier, not a secret).')
param githubAppId string

@description('Numeric installation ID of the App on the org (an identifier, not a secret).')
param githubAppInstallationId string

@description('Key Vault secret that holds the App private key (PEM, or base64 of it). Create it after the deploy: see docs/clu.md.')
param appKeySecretName string = 'github-app-private-key'

@description('Org the jobs act on (CLU_ORG). Deploy one stack per org: use a different namePrefix for each.')
param org string

@description('Include private repositories (CLU_INCLUDE_PRIVATE) in github-repo-lint, dep-updater and the secret-audit intake list; the secret-audit sweep scans every visible repository. The App installation must cover them.')
param includePrivate bool = false

@description('Only repository names matching these globs, comma separated (CLU_INCLUDE_REPOS). Empty: every repository in the org.')
param includeRepos string = ''

@description('Never repository names matching these globs, comma separated (CLU_EXCLUDE_REPOS). Wins over includeRepos.')
param excludeRepos string = ''

@description('How the reports leave: smtp (the relay below) or graph (Microsoft Graph as this stack\'s managed identity: no password; an admin of the mailbox\'s Entra tenant, which must be this subscription\'s tenant, limits the identity to the reportFrom mailbox in Exchange Online using the identityClientId and identityPrincipalId outputs, see docs/clu.md).')
@allowed(['smtp', 'graph'])
param mailTransport string = 'smtp'
@description('SMTP relay for the reports when mailTransport is smtp (the image has no local MTA, so this must be a real relay). Always required, so a missing relay fails the deploy, not the first run; with mailTransport graph it is ignored, so pass graph.microsoft.com.')
@minLength(1)
param smtpHost string
param smtpPort string = '587'
@description('TLS mode of the relay (DEP_UPDATER_SMTP_TLS): starttls, ssl or plain. Empty keeps the sender default (starttls). Never combine plain with smtpUser: the credentials would cross the wire in the clear (the JSON configuration and the mail sender both refuse that pair for a non-local relay).')
@allowed(['', 'starttls', 'ssl', 'plain'])
param smtpTls string = ''
@description('Label in the From display name, as in "audit-log-digest (<label>)" (REPOSITORY_HELPERS_EMAIL_HOST). Empty keeps the container host name.')
param emailHost string = ''
param smtpUser string = ''
@description('Key Vault secret name that holds the SMTP password; empty when the relay needs no AUTH. Must exist before the deploy when set.')
param smtpPasswordSecretName string = ''
param reportTo string
param reportFrom string

@description('vCPU per run. 0.5 is enough for the audit and lint jobs.')
param cpu string = '0.5'
@description('Memory per run.')
param memory string = '1Gi'
@description('vCPU for the dep-updater job. Replica ephemeral storage scales with it (about 4 GiB at 1 vCPU), and dep-updater refuses to start below 3072 MiB free.')
param updaterCpu string = '1.0'
@description('Memory for the dep-updater job (pairs with updaterCpu on the Consumption plan).')
param updaterMemory string = '2Gi'

@description('Daily schedules, UTC cron (Container Apps cron is always UTC).')
param auditLogDigestCron string = '0 11 * * *'
param githubRepoLintCron string = '0 4 * * *'
param auditSweepCron string = '0 5 * * *'
param depUpdaterCron string = '0 3 * * *'

@description('secret-audit under the App is opt-in until #963 proves a full sweep (a token cannot be renewed under a running TruffleHog process).')
param enableSecretAudit bool = false

@description('dep-updater needs the full image and a git signing key (Key Vault secret depUpdaterSigningKeySecretName). Opt-in.')
param enableDepUpdater bool = false
@description('Leave empty on the first deploy: the vault is created by it, so the secret cannot exist yet. Store the key with put-secret, then deploy again with the name.')
param depUpdaterSigningKeySecretName string = ''
param gitUserName string = ''
param gitUserEmail string = ''

@description('Irreversible once on (the vault name stays reserved for the soft-delete period after a delete). Recommended for production.')
param purgeProtection bool = false

@description('Object id of the person who runs `clu-azure-deploy put-secret`. They get Key Vault Secrets Officer on the vault: Owner and Contributor have no secret data access under RBAC. Find yours with `az ad signed-in-user show --query id -o tsv`. Empty: assign the role yourself.')
param operatorObjectId string = ''
@allowed(['User', 'Group', 'ServicePrincipal'])
param operatorPrincipalType string = 'User'

@description('Key Vault secret holding the org owner token (classic, read:audit_log) that audit-log-digest needs for the org audit log; empty leaves the audit-log section reporting AUDIT_LOG_NOT_CONFIGURED (a clean exit). Must exist before the deploy when set.')
param auditLogTokenSecretName string = ''

@description('Log retention in days. Logs are capped at 0.1 GB/day to bound cost.')
param logRetentionDays int = 30

@description('Addresses that get an email when a scheduled job execution fails (Azure Monitor, so it works when the report mailbox itself is the thing that broke). Empty creates no alert.')
param alertEmails array = []
@description('Scheduled jobs whose failed runs do not alert, for a job whose non-zero exit is expected (a findings exit, a deliberately missing token).')
param alertExcludeJobs array = []

@description('Monthly budget on this resource group, in the currency of the billing account. 0 creates no budget.')
@minValue(0)
param budgetMonthlyAmount int = 0
@description('Addresses (at most 5) that Cost Management emails when the actual cost passes 80% and 100% of the budget, or the forecast passes 100%. Empty creates no budget.')
param budgetEmails array = []
@description('First day of the month the budget starts in (yyyy-MM-01). Leave it out to start in the month of the deployment, then pin it to that month: a redeploy in a later month would otherwise send a new start date for the same budget, which Azure may refuse.')
param budgetStartDate string = utcNow('yyyy-MM-01')

var suffix = uniqueString(resourceGroup().id)
var vaultName = take('${namePrefix}-kv-${suffix}', 24)
var storageName = take(toLower('${namePrefix}st${suffix}'), 24)
// Built-in Azure role ids (public). Reader: read secret values. Officer: also create and update them.
var vaultReaderRoleId = '4633458b-17de-408a-b874-0445c86b69e6'
var vaultOfficerRoleId = 'b86a8fe4-44ce-4948-aee5-eccb2c155cd7'
var vaultUri = 'https://${vaultName}${environment().suffixes.keyvaultDns}/'
var stateMount = '/home/clu/scratch/repository-helpers'

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: '${namePrefix}-logs'
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: logRetentionDays
    workspaceCapping: { dailyQuotaGb: json('0.1') }
  }
}

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: '${namePrefix}-id'
  location: location
}

resource vault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: vaultName
  location: location
  properties: {
    tenantId: subscription().tenantId
    sku: { family: 'A', name: 'standard' }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: softDeleteRetentionDays
    enablePurgeProtection: purgeProtection ? true : null
  }
}

// Read-only access to this vault's secrets for the jobs' identity. Operators add the secret values themselves.
resource vaultReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: vault
  name: guid(vault.id, identity.id, vaultReaderRoleId)
  properties: {
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', vaultReaderRoleId)
  }
}

// Lets the operator store the App key and other secrets (data-plane access is separate from Owner/Contributor).
resource operatorOfficer 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(operatorObjectId)) {
  scope: vault
  name: guid(vault.id, operatorObjectId, vaultOfficerRoleId)
  properties: {
    principalId: operatorObjectId
    principalType: operatorPrincipalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', vaultOfficerRoleId)
  }
}

// Host-local state of the jobs (secret-audit intake ledger, clean-scan reuse, timings): a 1 GiB share, cents per month.
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    minimumTlsVersion: 'TLS1_2'
    allowBlobPublicAccess: false
    supportsHttpsTrafficOnly: true
  }
}

resource fileService 'Microsoft.Storage/storageAccounts/fileServices@2023-05-01' = {
  parent: storage
  name: 'default'
}

resource share 'Microsoft.Storage/storageAccounts/fileServices/shares@2023-05-01' = {
  parent: fileService
  name: 'clu-state'
  properties: { shareQuota: 1 }
}

// Consumption only (no workload profile): nothing is reserved, so nothing is billed between runs.
resource env 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: '${namePrefix}-env'
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: workspace.properties.customerId
        sharedKey: workspace.listKeys().primarySharedKey
      }
    }
  }
}

resource envStorage 'Microsoft.App/managedEnvironments/storages@2024-03-01' = {
  parent: env
  name: 'clu-state'
  properties: {
    azureFile: {
      accountName: storage.name
      accountKey: storage.listKeys().keys[0].value
      shareName: share.name
      accessMode: 'ReadWrite'
    }
  }
}

// dep-updater works in the container's own ephemeral disk (CLU_UPDATER_WORKDIR): Azure Files is SMB, which cannot hold the
// named pipes dep-updater creates, and a failed run's checkouts are rebuilt by the next one anyway.
var updaterWorkDir = '/tmp/clu-updater'

// Soft delete keeps a deleted vault or secret recoverable this long; the vault and the doctor's safeguards line both use it.
var softDeleteRetentionDays = 90
var purgeProtectionState = purgeProtection ? 'on' : 'off'

// The Key Vault secrets this stack depends on, for the doctor's expiry check (CLU_SECRET_EXPIRY_NAMES, comma separated):
// the App key, and the mail, audit-log and signing secrets that are configured. The doctor reads each one's expiry.
var expiryNames = join(filter([
  appKeySecretName
  smtpPasswordSecretName
  auditLogTokenSecretName
  enableDepUpdater ? depUpdaterSigningKeySecretName : ''
], name => !empty(name)), ',')

var baseEnv = [
  { name: 'GITHUB_APP_SECRET_SOURCE', value: 'azure-keyvault' }
  { name: 'GITHUB_APP_ID', value: githubAppId }
  { name: 'GITHUB_APP_INSTALLATION_ID', value: githubAppInstallationId }
  { name: 'AZURE_KEYVAULT_URI', value: vaultUri }
  { name: 'AZURE_KEYVAULT_SECRET_NAME', value: appKeySecretName }
  { name: 'CLU_SECRET_EXPIRY_NAMES', value: expiryNames }
  // What the template configured on the vault, for the doctor to print: the job identity has only the data-plane role
  // and cannot read the vault resource.
  { name: 'CLU_VAULT_SAFEGUARDS', value: 'soft-delete=${softDeleteRetentionDays}d purge-protection=${purgeProtectionState}' }
  { name: 'AZURE_CLIENT_ID', value: identity.properties.clientId }
  { name: 'DEP_UPDATER_SMTP_HOST', value: mailTransport == 'graph' ? 'graph.microsoft.com' : smtpHost }
  { name: 'DEP_UPDATER_SMTP_PORT', value: smtpPort }
  { name: 'DEP_UPDATER_SMTP_USER', value: smtpUser }
  { name: 'DEP_UPDATER_REPORT_TO', value: reportTo }
  { name: 'DEP_UPDATER_REPORT_FROM', value: reportFrom }
  { name: 'CLU_ORG', value: org }
  { name: 'CLU_INCLUDE_PRIVATE', value: includePrivate ? '1' : '0' }
  { name: 'CLU_INCLUDE_REPOS', value: includeRepos }
  { name: 'CLU_EXCLUDE_REPOS', value: excludeRepos }
]

var mailExtraEnv = concat(
  mailTransport == 'graph' ? [{ name: 'DEP_UPDATER_MAIL_TRANSPORT', value: 'graph' }] : [],
  empty(smtpTls) ? [] : [{ name: 'DEP_UPDATER_SMTP_TLS', value: smtpTls }],
  empty(emailHost) ? [] : [{ name: 'REPOSITORY_HELPERS_EMAIL_HOST', value: emailHost }]
)

var smtpSecrets = empty(smtpPasswordSecretName) ? [] : [
  {
    name: 'smtp-password'
    keyVaultUrl: '${vaultUri}secrets/${smtpPasswordSecretName}'
    identity: identity.id
  }
]
var smtpEnv = empty(smtpPasswordSecretName) ? [] : [
  { name: 'DEP_UPDATER_SMTP_PASSWORD', secretRef: 'smtp-password' }
]

var auditTokenSecrets = empty(auditLogTokenSecretName) ? [] : [
  {
    name: 'audit-log-token'
    keyVaultUrl: '${vaultUri}secrets/${auditLogTokenSecretName}'
    identity: identity.id
  }
]
var auditTokenEnv = empty(auditLogTokenSecretName) ? [] : [
  { name: 'AUDIT_LOG_DIGEST_TOKEN', secretRef: 'audit-log-token' }
]

var jobs = concat(
  [
    { name: 'audit-log-digest', trigger: 'Schedule', cron: auditLogDigestCron, timeout: 4500, image: image, extraEnv: auditTokenEnv }
    { name: 'github-repo-lint', trigger: 'Schedule', cron: githubRepoLintCron, timeout: 5400, image: image, extraEnv: [] }
    // Manual job: never runs on its own and costs nothing until started (clu-azure-deploy doctor).
    { name: 'doctor', trigger: 'Manual', cron: '', timeout: 600, image: image, extraEnv: [] }
  ],
  enableSecretAudit ? [
    {
      name: 'secret-audit'
      trigger: 'Schedule'
      cron: auditSweepCron
      timeout: 9000
      image: image
      extraEnv: [{ name: 'GITHUB_APP_SECRET_SOURCE_SECRET_AUDIT', value: 'azure-keyvault' }]
    }
  ] : [],
  enableDepUpdater ? [
    {
      name: 'dep-updater'
      trigger: 'Schedule'
      cron: depUpdaterCron
      timeout: 16200
      image: fullImage
      extraEnv: [
        { name: 'CLU_UPDATER_WORKDIR', value: updaterWorkDir }
        { name: 'CLU_GIT_SIGNING_KEY_FILE', value: '/run/secrets/clu/signing-key' }
        { name: 'CLU_GIT_USER_NAME', value: gitUserName }
        { name: 'CLU_GIT_USER_EMAIL', value: gitUserEmail }
      ]
    }
  ] : []
)

resource job 'Microsoft.App/jobs@2024-03-01' = [for j in jobs: {
  name: '${namePrefix}-${j.name}'
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${identity.id}': {} }
  }
  properties: {
    environmentId: env.id
    configuration: {
      triggerType: j.trigger
      replicaTimeout: j.timeout
      replicaRetryLimit: 0
      scheduleTriggerConfig: j.trigger == 'Schedule' ? {
        cronExpression: j.cron
        parallelism: 1
        replicaCompletionCount: 1
      } : null
      manualTriggerConfig: j.trigger == 'Manual' ? {
        parallelism: 1
        replicaCompletionCount: 1
      } : null
      secrets: concat(smtpSecrets, j.name == 'audit-log-digest' ? auditTokenSecrets : [], j.name == 'dep-updater' && !empty(depUpdaterSigningKeySecretName) ? [
        {
          name: 'git-signing-key'
          keyVaultUrl: '${vaultUri}secrets/${depUpdaterSigningKeySecretName}'
          identity: identity.id
        }
      ] : [])
    }
    template: {
      containers: [
        {
          name: j.name
          image: j.image
          args: [j.name]
          resources: j.name == 'dep-updater' ? { cpu: json(updaterCpu), memory: updaterMemory } : { cpu: json(cpu), memory: memory }
          env: concat(baseEnv, mailExtraEnv, smtpEnv, j.extraEnv)
          volumeMounts: concat(
            [{ volumeName: 'state', mountPath: stateMount }],
            j.name == 'dep-updater' && !empty(depUpdaterSigningKeySecretName) ? [{ volumeName: 'signing', mountPath: '/run/secrets/clu' }] : []
          )
        }
      ]
      volumes: concat(
        [{ name: 'state', storageType: 'AzureFile', storageName: envStorage.name }],
        j.name == 'dep-updater' && !empty(depUpdaterSigningKeySecretName) ? [
          {
            name: 'signing'
            storageType: 'Secret'
            secrets: [{ secretRef: 'git-signing-key', path: 'signing-key' }]
          }
        ] : []
      )
    }
  }
  dependsOn: [vaultReader, envStorage]
}]

// Failed-execution alert. A failed execution leaves one ContainerAppSystemLogs_CL row with Reason_s BackoffLimitExceeded a
// few seconds after its container exits, where a successful one leaves Completed (measured on the first Azure instance), so
// the alert does not have to wait for the replica timeout. Only scheduled jobs are watched: the manual doctor reports to
// whoever starts it. Azure Monitor sends the email itself, so it still arrives when the report mailbox is what broke.
var alertedJobNames = map(filter(jobs, j => j.trigger == 'Schedule' && !contains(alertExcludeJobs, j.name)), j => '${namePrefix}-${j.name}')
var alertsOn = !empty(alertEmails) && !empty(alertedJobNames)
var failedJobQuery = 'ContainerAppSystemLogs_CL | where Reason_s in ("BackoffLimitExceeded", "DeadlineExceeded") | where JobName_s in (${join(map(alertedJobNames, n => '"${n}"'), ', ')}) | project TimeGenerated, JobName_s, ExecutionName_s, Reason_s, Log_s'

resource alertGroup 'Microsoft.Insights/actionGroups@2023-01-01' = if (alertsOn) {
  name: '${namePrefix}-alerts'
  location: 'global'
  properties: {
    groupShortName: take(namePrefix, 12)
    enabled: true
    emailReceivers: [for (address, i) in alertEmails: {
      name: 'email-${i}'
      emailAddress: address
      useCommonAlertSchema: true
    }]
  }
}

resource failedJobAlert 'Microsoft.Insights/scheduledQueryRules@2022-06-15' = if (alertsOn) {
  name: '${namePrefix}-job-failed'
  location: location
  properties: {
    displayName: '${namePrefix}: a scheduled job execution failed'
    description: 'A clu job execution ended with BackoffLimitExceeded or DeadlineExceeded. github-repo-lint ends 0 when it only found failing repositories (the entrypoint maps its exit 4), so it alerts only when the audit itself broke; exclude a job with alerts.exclude_jobs when its non-zero exit is expected.'
    enabled: true
    // Stateful: one alert per execution (fired once, resolved when its row leaves the window), so the
    // overlapping 15 minute window does not email again on every 5 minute evaluation.
    autoMitigate: true
    // The rule may be created in the same deployment that creates the log table.
    skipQueryValidation: true
    severity: 2
    scopes: [workspace.id]
    evaluationFrequency: 'PT5M'
    windowSize: 'PT15M'
    criteria: {
      allOf: [
        {
          query: failedJobQuery
          timeAggregation: 'Count'
          operator: 'GreaterThan'
          threshold: 0
          dimensions: [
            { name: 'JobName_s', operator: 'Include', values: ['*'] }
            { name: 'ExecutionName_s', operator: 'Include', values: ['*'] }
          ]
          failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 }
        }
      ]
    }
    actions: { actionGroups: [alertGroup.id] }
  }
}

// Missed-run alert. A job that stopped running leaves no row at all, so the failed-execution rule above never sees it. The
// query lists each watched job that has no system log row in the last 26 hours. That assumes a daily schedule (a day plus
// two hours of slack): the cron parameters can be changed, and a job on a longer schedule alerts until it is excluded.
// Log alerts accept only fixed window sizes (up to PT6H, then P1D and P2D), so the rule uses P2D and the query itself
// keeps the last 26 hours. The query ends by adding TimeGenerated, which the alert needs on every row it counts. It unions
// the table with an empty typed datatable under isfuzzy, so a new workspace whose table does not exist yet reports every
// job as missed instead of failing to run the query.
var missedRunWindowHours = 26
var missedRunJobList = join(map(alertedJobNames, n => '"${n}"'), ', ')
var missedRunQuery = 'let seen = union isfuzzy=true (datatable(TimeGenerated: datetime, JobName_s: string)[]), ContainerAppSystemLogs_CL | where TimeGenerated > ago(${missedRunWindowHours}h) | where JobName_s in (${missedRunJobList}) | distinct JobName_s; datatable(JobName_s: string)[${missedRunJobList}] | join kind=leftanti seen on JobName_s | extend TimeGenerated = now()'

resource missedRunAlert 'Microsoft.Insights/scheduledQueryRules@2022-06-15' = if (alertsOn) {
  name: '${namePrefix}-job-missed'
  location: location
  properties: {
    displayName: '${namePrefix}: a scheduled job has not run in ${missedRunWindowHours} hours'
    description: 'A watched clu job left no system log row in the last ${missedRunWindowHours} hours. Check its schedule, and whether the workspace daily cap stopped log ingestion.'
    enabled: true
    autoMitigate: true
    skipQueryValidation: true
    severity: 2
    scopes: [workspace.id]
    evaluationFrequency: 'PT1H'
    windowSize: 'P2D'
    criteria: {
      allOf: [
        {
          query: missedRunQuery
          timeAggregation: 'Count'
          operator: 'GreaterThan'
          threshold: 0
          dimensions: [
            { name: 'JobName_s', operator: 'Include', values: ['*'] }
          ]
          failingPeriods: { numberOfEvaluationPeriods: 1, minFailingPeriodsToAlert: 1 }
        }
      ]
    }
    actions: { actionGroups: [alertGroup.id] }
  }
}

output keyVaultName string = vault.name
output keyVaultUri string = vaultUri
output identityClientId string = identity.properties.clientId
output identityPrincipalId string = identity.properties.principalId
output jobImages array = [for (j, i) in jobs: '${job[i].name}=${j.image}']
output jobNames array = [for (j, i) in jobs: job[i].name]

// Monthly budget. The jobs bill only while they run, so the expected spend is small; the budget is the tripwire for what is
// not expected (a job stuck in a loop, a log cap raised). Cost Management sends the emails itself and the budget does not
// stop anything: it is visibility, not a limit.
var budgetOn = budgetMonthlyAmount > 0 && !empty(budgetEmails)

resource monthlyBudget 'Microsoft.Consumption/budgets@2023-05-01' = if (budgetOn) {
  name: '${namePrefix}-monthly'
  properties: {
    category: 'Cost'
    amount: budgetMonthlyAmount
    timeGrain: 'Monthly'
    timePeriod: { startDate: budgetStartDate }
    notifications: {
      actual80: { enabled: true, operator: 'GreaterThan', threshold: 80, thresholdType: 'Actual', contactEmails: budgetEmails }
      actual100: { enabled: true, operator: 'GreaterThan', threshold: 100, thresholdType: 'Actual', contactEmails: budgetEmails }
      forecast100: { enabled: true, operator: 'GreaterThan', threshold: 100, thresholdType: 'Forecasted', contactEmails: budgetEmails }
    }
  }
}
