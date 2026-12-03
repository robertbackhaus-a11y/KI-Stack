[CmdletBinding()]
param([string]$PackageRoot=$PSScriptRoot)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# 2.21 Phase 2: Lifecycle/Backup-KIStack.ps1 (Contracts/BACKUP-RESTORE.md). Offline, fixture-basiert:
# Wegwerf-Roots unter %TEMP%, keine laufenden Dienste. "OpenWebUI läuft" wird durch einen harmlosen
# pwsh-Sleep-Prozess simuliert, dessen CommandLine das OpenWebUI-Erkennungsmuster des Fixture-Roots
# trägt; ein Copy-Fehler durch eine exklusiv gesperrte Quelldatei.

$fail=[Collections.Generic.List[string]]::new()
$checks=[ordered]@{}
$lifecycleSource=Join-Path $PackageRoot 'Lifecycle'
$backupSource=Join-Path $lifecycleSource 'Backup-KIStack.ps1'
$pwsh=(Get-Process -Id $PID).Path
$suite=Join-Path ([IO.Path]::GetTempPath()) ('KIStack-Backup-'+[guid]::NewGuid().ToString('N').Substring(0,12))
$secrets=@('FIXTURE-SECRET-webui-key-0123456789','FIXTURE-SECRET-legacy-key-0123456789','FIXTURE-SECRET-mcp-0123456789abcdef','FIXTURE-SECRET-owui-0123456789abcdef','FIXTURE-SECRET-outside-0123456789')

function Write-Fixture([string]$Root,[string]$Relative,[string]$Value){
    $path=Join-Path $Root $Relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force|Out-Null
    Set-Content -LiteralPath $path -Value $Value -Encoding utf8NoBOM -NoNewline
}
function Get-StackBackupEntries([string]$Root){
    $dir=Join-Path $Root 'backups\stack'
    if(-not(Test-Path -LiteralPath $dir)){return @()}
    @(Get-ChildItem -LiteralPath $dir -Force|ForEach-Object{$_.Name})
}
function Invoke-ExpectFailure([scriptblock]$Action){
    try{& $Action|Out-Null;return $null}catch{return $_.Exception.Message}
}

$blocker=$null;$lock=$null;$junction=$null
try{
    # --- Fixture A: befuellter Root, Skript aus der installierten Lifecycle-Kopie -----------------
    $rootA=Join-Path $suite 'stack-a'
    $lifecycleA=Join-Path $rootA 'installer\complete\Lifecycle'
    New-Item -ItemType Directory -Path $lifecycleA -Force|Out-Null
    foreach($name in 'Backup-KIStack.ps1','Get-KIStackStatus.ps1','KIStackOpenWebUICredential.psm1'){Copy-Item -LiteralPath (Join-Path $lifecycleSource $name) -Destination $lifecycleA}
    Write-Fixture $rootA 'installer\complete\VERSION' '2.20.0'
    Write-Fixture $rootA 'state\complete-installer\components.json' '{"components":{"rag":"0.4.0"}}'
    # B
    Write-Fixture $rootA 'modules\rag\Config\sources.json' '{"sources":[]}'
    Write-Fixture $rootA 'modules\comfyui\extra_model_paths.yaml' 'kistack: {}'
    Write-Fixture $rootA 'tools\desktop-control\current\Config\desktop-control.config.json' '{"c":1}'
    Write-Fixture $rootA 'tools\desktop-control\current\Config\desktop-control.policy.json' '{"p":1}'
    # D
    Write-Fixture $rootA 'OpenWebUI\data\webui.db' 'SQLITE-FIXTURE'
    Write-Fixture $rootA 'OpenWebUI\data\webui.db-wal' 'WAL-FIXTURE'
    Write-Fixture $rootA 'OpenWebUI\data\uploads\doc.txt' 'upload'
    Write-Fixture $rootA 'OpenWebUI\data\vector_db\chroma.sqlite3' 'vectors'
    Write-Fixture $rootA 'data\rag\sources\a.md' '# a'
    Write-Fixture $rootA 'state\rag\state.json' '{"sources":{}}'
    Write-Fixture $rootA 'data\comfyui\user\default\workflows\w.json' '{}'
    # nicht zu sichern: A, C, E und ComfyUI-Output (Default)
    Write-Fixture $rootA 'OpenWebUI\data\cache\embedding\model.bin' 'cache'
    Write-Fixture $rootA 'OpenWebUI\data\.webui_secret_key' $secrets[1]
    Write-Fixture $rootA 'state\openwebui\.webui_secret_key' $secrets[0]
    Write-Fixture $rootA 'state\mcp-runtime\credential.json' $secrets[2]
    Write-Fixture $rootA 'state\openwebui\credential.json' $secrets[3]
    Write-Fixture $rootA 'modules\rag\Config\rag.config.json' '{}'
    Write-Fixture $rootA 'modules\rag\KIStackRAG.psm1' '#'
    Write-Fixture $rootA 'state\rag\rollback-archive.json' '{}'
    Write-Fixture $rootA 'data\comfyui\output\img.png' 'png'
    Write-Fixture $rootA 'python\venvs\openwebui\Lib\site-packages\open_webui-0.11.4.dist-info\METADATA' 'Name: open-webui'
    Write-Fixture $rootA 'models\x.safetensors' 'model'
    Write-Fixture $rootA 'logs\complete-installer\x.log' 'log'
    Write-Fixture $rootA 'cache\python\x.whl' 'cache'
    Write-Fixture $rootA 'state\complete-installer\transactions\T1\transaction.json' '{}'
    Write-Fixture $rootA 'backups\openwebui-database\webui-db-backup-20260101T000000Z.sqlite3' 'db-backup'
    Write-Fixture $suite 'outside\secret.txt' $secrets[4]

    $result=& (Join-Path $lifecycleA 'Backup-KIStack.ps1')
    $backup=[string]$result.backupPath
    $manifest=Get-Content -LiteralPath (Join-Path $backup 'manifest.json') -Raw|ConvertFrom-Json -Depth 20
    $files=@(Get-ChildItem -LiteralPath $backup -Recurse -File -Force|ForEach-Object{[IO.Path]::GetRelativePath($backup,$_.FullName)}|Sort-Object)
    $expected=@('data\data\comfyui\user\default\workflows\w.json','data\data\rag\sources\a.md','data\modules\comfyui\extra_model_paths.yaml','data\modules\rag\Config\sources.json','data\OpenWebUI\data\uploads\doc.txt','data\OpenWebUI\data\vector_db\chroma.sqlite3','data\OpenWebUI\data\webui.db','data\OpenWebUI\data\webui.db-wal','data\state\rag\state.json','data\tools\desktop-control\current\Config\desktop-control.config.json','data\tools\desktop-control\current\Config\desktop-control.policy.json','manifest.json','SHA256SUMS.txt')|Sort-Object
    $checks.backupSucceeded=([bool]$result.passed-and(Split-Path -Leaf $backup)-cmatch'^kistack-backup-\d{8}T\d{6}Z$'-and(Split-Path -Parent $backup)-eq(Join-Path $rootA 'backups\stack'))
    $checks.onlyKnownPaths=((Compare-Object $expected $files -SyncWindow 0|Measure-Object).Count-eq0)
    $checks.excludesACE=-not@($files|Where-Object{$_-match'(?i)cache|output|credential|secret|rag\.config|KIStackRAG|rollback-archive|site-packages|models|logs|transactions|openwebui-database'}).Count
    $allText=(@(Get-ChildItem -LiteralPath $backup -Recurse -File -Force|ForEach-Object{[IO.File]::ReadAllText($_.FullName)})-join"`n")
    $checks.noSecrets=-not@($secrets|Where-Object{$allText.Contains($_)}).Count
    $checks.containsSecretsFalse=($manifest.containsSecrets-is[bool]-and-not$manifest.containsSecrets-and-not$result.containsSecrets)
    $checks.schemaVersion=([string]$manifest.schemaVersion-eq'1.0')
    $checks.targetRoot=([string]$manifest.targetRoot-eq[IO.Path]::GetFullPath($rootA))
    $checks.manifestFields=(@('schemaVersion','createdAtUtc','targetRoot','machineName','kiStackVersion','containsSecrets','components','items'|Where-Object{$manifest.PSObject.Properties.Name-notcontains$_}).Count-eq0-and[string]$manifest.kiStackVersion-eq'2.20.0'-and[string]$manifest.openWebUIVersion-eq'0.11.4'-and[string]$manifest.components.rag.recorded-eq'0.4.0')
    $checks.itemsExplicit=(@($manifest.items).Count-eq8-and-not@($manifest.items|Where-Object{[IO.Path]::IsPathRooted([string]$_.sourceRelativePath)-or([string]$_.sourceRelativePath).Contains('..')-or-not(Test-Path -LiteralPath (Join-Path $backup ([string]$_.backupRelativePath)))}).Count-and-not@($manifest.items|Where-Object{$_.id-eq'comfyui-output'}).Count)
    $sumLines=@(Get-Content -LiteralPath (Join-Path $backup 'SHA256SUMS.txt'))
    $sumPaths=@($sumLines|ForEach-Object{($_ -split '  ',2)[1]})
    $sortedSumPaths=[string[]]@($sumPaths);[Array]::Sort($sortedSumPaths,[StringComparer]::Ordinal)
    $checks.sumsCoverAll=((Compare-Object @($files|Where-Object{$_-ne'SHA256SUMS.txt'}) $sumPaths|Measure-Object).Count-eq0-and($sumPaths-join'|')-ceq($sortedSumPaths-join'|')-and[int]$result.filesHashed-eq$sumLines.Count)
    $checks.hashesMatch=-not@($sumLines|Where-Object{$parts=$_ -split '  ',2;(Get-FileHash -LiteralPath (Join-Path $backup $parts[1]) -Algorithm SHA256).Hash.ToLowerInvariant()-cne$parts[0]}).Count
    $checks.compactResult=(@($result.PSObject.Properties.Name)-join','-eq'passed,backupPath,createdAtUtc,itemsIncluded,filesHashed,sizeBytes,containsSecrets,retention')

    # --- Fixture B: leerer Root, fehlende optionale Pfade, -TargetRoot explizit ------------------
    $rootB=Join-Path $suite 'stack-b'
    New-Item -ItemType Directory -Path $rootB -Force|Out-Null
    $resultB=& $backupSource -TargetRoot $rootB
    $checks.missingOptionalOk=([bool]$resultB.passed-and[int]$resultB.itemsIncluded-eq0-and[int]$resultB.filesHashed-eq1)

    # --- OpenWebUI läuft -> fail-closed, nichts gesichert, nichts gestoppt ------------------------
    $rootC=Join-Path $suite 'stack-c'
    Write-Fixture $rootC 'OpenWebUI\data\webui.db' 'SQLITE-FIXTURE'
    $token=Join-Path ([IO.Path]::GetFullPath($rootC)) 'python\venvs\openwebui\Scripts\python.exe'
    $blocker=Start-Process -FilePath $pwsh -ArgumentList @('-NoLogo','-NoProfile','-Command',"Start-Sleep -Seconds 120 # $token open_webui") -PassThru -WindowStyle Hidden
    $deadline=[DateTime]::UtcNow.AddSeconds(15)
    while([DateTime]::UtcNow-lt$deadline-and-not[string](Get-CimInstance Win32_Process -Filter "ProcessId=$($blocker.Id)").CommandLine){Start-Sleep -Milliseconds 200}
    $runningError=Invoke-ExpectFailure {& $backupSource -TargetRoot $rootC}
    $checks.openWebUIRunningFailsClosed=($null-ne$runningError-and$runningError-match'OpenWebUI läuft'-and$runningError-match'stoppen'-and@(Get-StackBackupEntries $rootC).Count-eq0-and-not$blocker.HasExited)
    Stop-Process -Id $blocker.Id -Force -ErrorAction SilentlyContinue;$blocker=$null

    # --- Output-Schalter + Retention (nur Stack-Backups) -----------------------------------------
    Start-Sleep -Milliseconds 1100
    $resultOut=& $backupSource -TargetRoot $rootA -IncludeComfyUIOutput -RetentionCount 1
    $manifestOut=Get-Content -LiteralPath (Join-Path ([string]$resultOut.backupPath) 'manifest.json') -Raw|ConvertFrom-Json -Depth 20
    $checks.outputSwitch=([bool]$manifestOut.options.includeComfyUIOutput-and@($manifestOut.items|Where-Object{$_.id-eq'comfyui-output'}).Count-eq1-and(Test-Path -LiteralPath (Join-Path ([string]$resultOut.backupPath) 'data\data\comfyui\output\img.png')))
    $checks.retention=(@($resultOut.retention.deleted)-join','-eq(Split-Path -Leaf $backup)-and-not(Test-Path -LiteralPath $backup)-and@(Get-StackBackupEntries $rootA).Count-eq1-and(Test-Path -LiteralPath (Join-Path $rootA 'backups\openwebui-database\webui-db-backup-20260101T000000Z.sqlite3')))

    # --- Copy-Fehler (gesperrte Quelldatei) -> kein gültiges/halbfertiges Backup -----------------
    $before=@(Get-StackBackupEntries $rootA)
    $lock=[IO.File]::Open((Join-Path $rootA 'OpenWebUI\data\uploads\doc.txt'),[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None)
    Start-Sleep -Milliseconds 1100
    $copyError=Invoke-ExpectFailure {& $backupSource -TargetRoot $rootA}
    $lock.Dispose();$lock=$null
    $checks.copyFailureLeavesNothing=($null-ne$copyError-and$copyError-match'kein Backup erzeugt'-and((Compare-Object $before @(Get-StackBackupEntries $rootA)|Measure-Object).Count-eq0))

    # --- Kein Zugriff außerhalb TargetRoot: Junction nach außen -> fail-closed -------------------
    $rootD=Join-Path $suite 'stack-d'
    Write-Fixture $rootD 'data\rag\sources\a.md' '# a'
    $junction=Join-Path $rootD 'data\rag\sources\escape'
    New-Item -ItemType Junction -Path $junction -Target (Join-Path $suite 'outside')|Out-Null
    $junctionError=Invoke-ExpectFailure {& $backupSource -TargetRoot $rootD}
    $checks.noAccessOutsideRoot=($null-ne$junctionError-and$junctionError-match'Reparse Point'-and@(Get-StackBackupEntries $rootD).Count-eq0-and-not$allText.Contains($secrets[4]))

    $source=Get-Content -LiteralPath $backupSource -Raw
    $checks.noDefaultRootLiteral=-not$source.Contains('C:\KI-Stack')
    $tokens=$null;$parseErrors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($backupSource,[ref]$tokens,[ref]$parseErrors)
    $checks.parses=(@($parseErrors).Count-eq0)
}
catch{$fail.Add("Unerwarteter Fehler: $($_.Exception.Message)")}
finally{
    if($null-ne$lock){$lock.Dispose()}
    if($null-ne$blocker){Stop-Process -Id $blocker.Id -Force -ErrorAction SilentlyContinue}
    if($null-ne$junction-and(Test-Path -LiteralPath $junction)){[IO.Directory]::Delete($junction)}
    if(Test-Path -LiteralPath $suite){Remove-Item -LiteralPath $suite -Recurse -Force -ErrorAction SilentlyContinue}
}

foreach($name in $checks.Keys){if(-not[bool]$checks[$name]){$fail.Add($name)}}
$passed=($fail.Count-eq0-and$checks.Count-eq20)
[pscustomobject]@{passed=$passed;checks=$checks;failures=@($fail)}
if(-not$passed){exit 1}
