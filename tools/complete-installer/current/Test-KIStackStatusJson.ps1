[CmdletBinding()]
param([string]$PackageRoot=$PSScriptRoot)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# 2.21 Phase 1: Get-KIStackStatus.ps1 -AsJson. Offline, fixture-basiert: zwei Wegwerf-Roots unter
# %TEMP% (A = befuellter Stack, B = leerer Root). Laufende Dienste werden nicht benoetigt; die
# bestehenden Live-Checks melden auf einem Rechner ohne Stack schlicht Gestoppt/Fehler. Darum wird
# der Exitcode gegen den fachlichen Gesamtstatus des jeweiligen Laufs geprueft, nicht gegen einen
# festen Wert.

$fail=[Collections.Generic.List[string]]::new()
$checks=[ordered]@{}
$statusSource=Join-Path $PackageRoot 'Lifecycle/Get-KIStackStatus.ps1'
$pwsh=(Get-Process -Id $PID).Path
$suite=Join-Path ([IO.Path]::GetTempPath()) ('KIStack-StatusJson-'+[guid]::NewGuid().ToString('N').Substring(0,12))
$fixtureSecrets=@('FIXTURE-SECRET-mcp-0123456789abcdef','FIXTURE-SECRET-ot-0123456789abcdef','FIXTURE-SECRET-owui-0123456789abcdef','FIXTURE-SECRET-webui-key-0123456789')

function Write-FixtureJson([string]$Path,[object]$Value){New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force|Out-Null;$Value|ConvertTo-Json -Depth 20|Set-Content -LiteralPath $Path -Encoding utf8NoBOM}
function Write-FixtureText([string]$Path,[string]$Value){New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force|Out-Null;Set-Content -LiteralPath $Path -Value $Value -Encoding utf8NoBOM -NoNewline}
function Invoke-StatusScript([string]$Script,[string[]]$Arguments){
    $out=& $pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File $Script -TimeoutSeconds 1 @Arguments 2>$null
    [pscustomobject]@{exitCode=$LASTEXITCODE;stdout=(@($out)-join"`n")}
}
function Get-ExpectedExitCode([object]$Report){
    $statuses=@($Report.checks|ForEach-Object{[string]$_.status})
    if(@($statuses|Where-Object{$_-eq'Fehler'}).Count){return 2}
    if(@($statuses|Where-Object{$_-eq'Läuft'}).Count-eq0){return 1}
    if(@($statuses|Where-Object{$_-eq'Gestoppt'}).Count){return 1}
    0
}

try{
    # --- Fixture A: deployed root layout -------------------------------------------------------
    $rootA=Join-Path $suite 'stack-a'
    $lifecycleA=Join-Path $rootA 'installer/complete/Lifecycle'
    New-Item -ItemType Directory -Path $lifecycleA -Force|Out-Null
    Copy-Item -LiteralPath $statusSource -Destination (Join-Path $rootA 'Get-KIStackStatus.ps1')
    Copy-Item -LiteralPath $statusSource -Destination (Join-Path $lifecycleA 'Get-KIStackStatus.ps1')
    Copy-Item -LiteralPath (Join-Path $PackageRoot 'Lifecycle/KIStackOpenWebUICredential.psm1') -Destination $lifecycleA
    New-Item -ItemType Directory -Path (Join-Path $rootA 'installer/complete/Contracts') -Force|Out-Null
    Copy-Item -LiteralPath (Join-Path $PackageRoot 'Contracts/COMPONENTS.json') -Destination (Join-Path $rootA 'installer/complete/Contracts/COMPONENTS.json')
    Write-FixtureText (Join-Path $rootA 'installer/complete/VERSION') '2.20.0'
    Write-FixtureJson (Join-Path $rootA 'state/complete-installer/components.json') ([ordered]@{schemaVersion='1.0';status='ValidatedExistingInstallation';components=[ordered]@{rag='0.4.0';'mcp-runtime'='0.3.0';'legacy-only'='9.9.9'}})
    Write-FixtureJson (Join-Path $rootA 'modules/rag/installation.json') ([ordered]@{schemaVersion='1.0';componentId='rag';version='0.4.0'})
    Write-FixtureJson (Join-Path $rootA 'modules/mcp-runtime/installation.json') ([ordered]@{schemaVersion='1.0';version='0.3.0';host='127.0.0.1';port=1})
    Write-FixtureText (Join-Path $rootA 'tools/desktop-control/VERSION') '0.1.1'
    Write-FixtureJson (Join-Path $rootA 'tools/desktop-control/installation.json') ([ordered]@{schemaVersion='1.0';version='0.1.1'})
    # Secrets that must never surface: DPAPI-shaped stores (undecryptable on purpose) and the plain key file.
    Write-FixtureJson (Join-Path $rootA 'state/mcp-runtime/credential.json') ([ordered]@{schemaVersion='1.0';encryptedApiKey=$fixtureSecrets[0];containsSecrets=$false})
    Write-FixtureJson (Join-Path $rootA 'state/open-terminal/credential.json') ([ordered]@{schemaVersion='1.0';encryptedApiKey=$fixtureSecrets[1];containsSecrets=$false})
    Write-FixtureJson (Join-Path $rootA 'state/openwebui/credential.json') ([ordered]@{schemaVersion='1.0';endpoint='http://127.0.0.1:1';encryptedApiKey=$fixtureSecrets[2];containsSecrets=$false})
    Write-FixtureText (Join-Path $rootA 'state/openwebui/.webui_secret_key') $fixtureSecrets[3]
    # Transactions: the newest by createdAtUtc wins even though another directory name sorts later.
    $txRoot=Join-Path $rootA 'state/complete-installer/transactions'
    Write-FixtureJson (Join-Path $txRoot 'KI-COMPLETE-20261101-100000/transaction.json') ([ordered]@{schemaVersion='1.1';transactionId='KI-COMPLETE-20261101-100000';status='Completed';mode='Install';createdAtUtc='2026-11-01T10:00:00.0000000Z';steps=@([ordered]@{id='rag';status='Completed'})})
    Write-FixtureJson (Join-Path $txRoot 'KI-COMPLETE-20261102-100000/transaction.json') ([ordered]@{schemaVersion='1.1';transactionId='KI-COMPLETE-20261102-100000';status='Failed';mode='Upgrade';createdAtUtc='2026-11-02T10:00:00.0000000Z';steps=@([ordered]@{id='rag';status='Completed'},[ordered]@{id='comfyui';status='Failed'},[ordered]@{id='mcp-runtime';status='Failed'})})
    Write-FixtureJson (Join-Path $txRoot 'ZZ-CUSTOM-OLD/transaction.json') ([ordered]@{schemaVersion='1.1';transactionId='ZZ-CUSTOM-OLD';status='Completed';mode='Repair';createdAtUtc='2026-10-01T10:00:00.0000000Z';steps=@()})
    # Paths: logs, complete-installer transaction backups, OpenWebUI DB backups (+ ignored safety subdir).
    New-Item -ItemType Directory -Path (Join-Path $rootA 'logs/complete-installer/KI-COMPLETE-20261102-100000') -Force|Out-Null
    New-Item -ItemType Directory -Path (Join-Path $rootA 'backups/complete-installer/KI-COMPLETE-20261101-100000'),(Join-Path $rootA 'backups/complete-installer/KI-COMPLETE-20261102-100000') -Force|Out-Null
    $dbBackups=Join-Path $rootA 'backups/openwebui-database'
    New-Item -ItemType Directory -Path (Join-Path $dbBackups 'pre-restore-safety') -Force|Out-Null
    foreach($name in 'webui-db-backup-20261101T100000Z.sqlite3','webui-db-backup-20261102T100000Z.sqlite3'){Write-FixtureText (Join-Path $dbBackups $name) 'x';Write-FixtureText (Join-Path $dbBackups "$name.json") '{}'}
    Write-FixtureText (Join-Path $dbBackups 'pre-restore-safety/webui-db-backup-20261103T100000Z.sqlite3') 'x'

    $runRoot=Invoke-StatusScript (Join-Path $rootA 'Get-KIStackStatus.ps1') @('-AsJson')
    $runLifecycle=Invoke-StatusScript (Join-Path $lifecycleA 'Get-KIStackStatus.ps1') @('-AsJson')
    $runDefault=Invoke-StatusScript (Join-Path $rootA 'Get-KIStackStatus.ps1') @()

    $reportA=$null;try{$reportA=$runRoot.stdout|ConvertFrom-Json}catch{}
    $reportLifecycle=$null;try{$reportLifecycle=$runLifecycle.stdout|ConvertFrom-Json}catch{}
    $checks.validJson=($null-ne$reportA-and$null-ne$reportLifecycle-and-not$runRoot.stdout.Contains('Gesamtstatus'))
    if(-not$checks.validJson){throw "Kein valides JSON: $($runRoot.stdout)"}
    $checks.schemaVersion=([string]$reportA.schemaVersion-eq'1.0')
    $expectedRootA=[IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($rootA))
    $checks.targetRootDeployedCopy=([string]$reportA.targetRoot-eq$expectedRootA)
    $checks.targetRootLifecycleCopy=([string]$reportLifecycle.targetRoot-eq$expectedRootA-and-not([string]$reportLifecycle.targetRoot).EndsWith('Lifecycle'))
    $required=@('schemaVersion','generatedAtUtc','targetRoot','overall','exitCode','checks','versions','desktopControl','winApp','lastTransaction','paths')
    $checks.requiredFields=(@($required|Where-Object{$reportA.PSObject.Properties.Name-notcontains$_}).Count-eq0)
    $checks.checksShape=(@($reportA.checks).Count-ge10-and@($reportA.checks|Where-Object{-not($_.PSObject.Properties.Name-contains'name'-and$_.PSObject.Properties.Name-contains'status'-and$_.PSObject.Properties.Name-contains'detail')}).Count-eq0-and@($reportA.checks.name)-contains'MCP Runtime'-and@($reportA.checks.name)-contains'OpenWebUICredential')
    $components=$reportA.versions.components
    $checks.versionsFromFixtures=([string]$reportA.versions.completeInstaller-eq'2.20.0'-and[string]$components.rag.recorded-eq'0.4.0'-and[string]$components.rag.installed-eq'0.4.0'-and[string]$components.'mcp-runtime'.installed-eq'0.3.0'-and[string]$components.'desktop-control'.installed-eq'0.1.1'-and[string]$components.'legacy-only'.recorded-eq'9.9.9'-and$null-eq$components.'legacy-only'.installed-and$null-eq$components.comfyui.installed-and$null-eq$components.comfyui.recorded)
    $checks.desktopControlWinApp=([bool]$reportA.desktopControl.installed-and[string]$reportA.desktopControl.version-eq'0.1.1'-and-not[bool]$reportA.winApp.installed-and$null-eq$reportA.winApp.version)
    $tx=$reportA.lastTransaction
    $checks.lastTransaction=($null-ne$tx-and[string]$tx.transactionId-eq'KI-COMPLETE-20261102-100000'-and[string]$tx.status-eq'Failed'-and[string]$tx.mode-eq'Upgrade'-and([DateTimeOffset]$tx.createdAtUtc)-eq[DateTimeOffset]'2026-11-02T10:00:00Z'-and((@($tx.failedSteps)-join',')-eq'comfyui,mcp-runtime'))
    $p=$reportA.paths
    $checks.paths=([bool]$p.completeInstallerLogs.exists-and[string]$p.completeInstallerLogs.path-eq(Join-Path $expectedRootA 'logs/complete-installer')-and[bool]$p.backupRoot.exists-and[int]$p.completeInstallerBackups.count-eq2-and[string]$p.completeInstallerBackups.latest-eq'KI-COMPLETE-20261102-100000'-and[int]$p.openWebUIDatabaseBackups.count-eq2-and[string]$p.openWebUIDatabaseBackups.latest-eq'webui-db-backup-20261102T100000Z.sqlite3')
    $raw=$runRoot.stdout+"`n"+$runLifecycle.stdout
    $secretHits=@($fixtureSecrets|Where-Object{$raw.Contains($_)})
    $fieldHits=@('encryptedApiKey','"apiKey"','"token"','"password"','Bearer ')|Where-Object{$raw.Contains($_)}
    $checks.noSecrets=($secretHits.Count-eq0-and@($fieldHits).Count-eq0)
    $checks.exitCodeMatchesOverall=($runRoot.exitCode-eq[int]$reportA.exitCode-and[int]$reportA.exitCode-eq(Get-ExpectedExitCode $reportA)-and$runRoot.exitCode-in@(0,1,2))
    $checks.defaultModeUnchanged=($runDefault.stdout.Contains('KI-Stack Status')-and$runDefault.stdout.Contains('Gesamtstatus:')-and$runDefault.stdout.Contains('MCP Runtime')-and-not$runDefault.stdout.TrimStart().StartsWith('{')-and$runDefault.exitCode-eq$runRoot.exitCode)

    # --- Fixture B: empty root -> optional data is cleanly null/empty ---------------------------
    $rootB=Join-Path $suite 'stack-b'
    New-Item -ItemType Directory -Path $rootB -Force|Out-Null
    $runEmpty=Invoke-StatusScript $statusSource @('-AsJson','-TargetRoot',$rootB)
    $reportB=$null;try{$reportB=$runEmpty.stdout|ConvertFrom-Json}catch{}
    $checks.missingOptionalDataIsNull=($null-ne$reportB-and[string]$reportB.targetRoot-eq[IO.Path]::GetFullPath($rootB)-and$null-eq$reportB.versions.completeInstaller-and@($reportB.versions.components.PSObject.Properties).Count-eq0-and$null-eq$reportB.lastTransaction-and-not[bool]$reportB.desktopControl.installed-and$null-eq$reportB.desktopControl.version-and-not[bool]$reportB.paths.backupRoot.exists-and[int]$reportB.paths.openWebUIDatabaseBackups.count-eq0-and$null-eq$reportB.paths.openWebUIDatabaseBackups.latest-and$runEmpty.exitCode-eq[int]$reportB.exitCode)
}
catch{$fail.Add("Unerwarteter Fehler: $($_.Exception.Message)")}
finally{Remove-Item -LiteralPath $suite -Recurse -Force -ErrorAction SilentlyContinue}

# Static: script still parses and keeps the established self-relative root contract.
$tokens=$null;$parseErrors=$null
[void][Management.Automation.Language.Parser]::ParseFile($statusSource,[ref]$tokens,[ref]$parseErrors)
$checks.parses=(@($parseErrors).Count-eq0)
$checks.noDefaultRootLiteral=(-not([IO.File]::ReadAllText($statusSource)).Contains('C:\KI-Stack'))

foreach($name in $checks.Keys){if(-not$checks[$name]){$fail.Add("$name failed")}}
$passed=$fail.Count-eq0
[pscustomobject]@{passed=$passed;checks=$checks;failures=@($fail)}|ConvertTo-Json -Depth 10
if(-not$passed){throw 'Status-JSON-Regression fehlgeschlagen.'}
