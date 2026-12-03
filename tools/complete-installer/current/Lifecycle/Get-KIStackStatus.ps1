[CmdletBinding()]
param([int]$TimeoutSeconds = 5,[string]$TargetRoot=$PSScriptRoot,[switch]$AsJson)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if($PSVersionTable.PSEdition -ne 'Core' -or $PSVersionTable.PSVersion.Major -lt 7){throw 'PowerShell 7 ist erforderlich; Windows PowerShell wird nicht unterstützt.'}
# 2.21: -AsJson schreibt statt der Write-Host-Darstellung genau ein JSON-Objekt auf stdout (gleiche
# Checks, gleicher Gesamtstatus, gleicher Exitcode). Kein Fortschrittsbalken im JSON-Modus.
if($AsJson){$ProgressPreference='SilentlyContinue'}

function New-StatusResult {
    param([string]$Name,[string]$Status,[string]$Detail)
    [pscustomobject]@{ Name=$Name; Status=$Status; Detail=$Detail }
}

function Test-HttpStatus {
    param([string]$Name,[string]$Uri,[scriptblock]$ContentCheck)
    try {
        $response=Invoke-WebRequest -Uri $Uri -Method Get -TimeoutSec $TimeoutSeconds -UseBasicParsing
        if($response.StatusCode -lt 200 -or $response.StatusCode -ge 400){return New-StatusResult $Name 'Fehler' "HTTP $($response.StatusCode)"}
        if($ContentCheck -and -not(& $ContentCheck $response.Content)){return New-StatusResult $Name 'Fehler' 'Antwort unplausibel'}
        New-StatusResult $Name 'Läuft' "HTTP $($response.StatusCode)"
    }
    catch {
        $message=$_.Exception.Message
        if($message -match '(?i)connection refused|actively refused|Keine Verbindung|Zielcomputer verweigerte'){return New-StatusResult $Name 'Gestoppt' 'Nicht erreichbar'}
        New-StatusResult $Name 'Fehler' $message
    }
}

$results=[Collections.Generic.List[object]]::new()
$lmProcesses=@(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue|Where-Object{$_.Name -eq 'LM Studio.exe'-and$_.CommandLine -match '(?i)(?:^|\s)--run-as-service(?:\s|$)'})
$results.Add((New-StatusResult 'LM Studio' $(if($lmProcesses.Count){'Läuft'}else{'Gestoppt'}) $(if($lmProcesses.Count){"PID $($lmProcesses[0].ProcessId)"}else{'Kein Dienstprozess'})))
$results.Add((Test-HttpStatus 'LM Studio /v1/models' 'http://127.0.0.1:1234/v1/models' {param($c);try{$null=$c|ConvertFrom-Json;return $true}catch{return $false}}))
$results.Add((Test-HttpStatus 'OpenWebUI' 'http://127.0.0.1:8080/api/config' {param($c);try{return [bool](($c|ConvertFrom-Json).status)}catch{return $false}}))
$results.Add((Test-HttpStatus 'SearXNG HTML' 'http://localhost/searxng/' $null))
$results.Add((Test-HttpStatus 'SearXNG JSON-Suche' 'http://localhost/searxng/search?q=ki-stack&format=json' {param($c);try{$j=$c|ConvertFrom-Json;return $null-ne$j.results}catch{return $false}}))
$results.Add((Test-HttpStatus 'ComfyUI Health' 'http://127.0.0.1:8188/system_stats' {param($c);try{$null=$c|ConvertFrom-Json;return $true}catch{return $false}}))
# TargetRoot: Install-KICompleteCentralStarters stellt dieses Skript direkt unter <TargetRoot>\ bereit,
# dort ist $PSScriptRoot der Root (gleiche Konvention wie Stop-KIStack-Managed.ps1/Update-KIStack-*.ps1,
# explizites -TargetRoot gewinnt). Nur die Paketkopie unter <TargetRoot>\installer\complete\Lifecycle
# liegt drei Ebenen tiefer; für genau diese bekannte Installationsstruktur wird der Root abgeleitet.
if(-not$PSBoundParameters.ContainsKey('TargetRoot')){
    $lifecycleParent=Split-Path -Parent $PSScriptRoot
    if((Split-Path -Leaf $PSScriptRoot)-eq'Lifecycle'-and(Split-Path -Leaf $lifecycleParent)-eq'complete'-and(Split-Path -Leaf (Split-Path -Parent $lifecycleParent))-eq'installer'){
        $TargetRoot=Split-Path -Parent (Split-Path -Parent $lifecycleParent)
    }
}
$targetRoot=[IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($TargetRoot))
$codexMarker=Join-Path $targetRoot 'modules/codex-local/installation.json'
$ragMarker=Join-Path $targetRoot 'modules/rag/installation.json'
# 2.13.0-Consolidation-Workstream, Nebenfund C (real, already-flagged, now fixed): Codex Local
# deliberately never registers a global codex.exe/codex.cmd/codex on PATH (CodexLocal.psm1's
# own managed-runtime contract explicitly forbids that global-fallback pattern) -- a PATH-based
# Get-Command here would always report "CLI nicht gefunden" even on a genuinely healthy,
# installed Codex Local, real PATH lookup replaced with the same real, managed
# node.exe + codex.js paths CodexLocal.psm1's own Get-KICodexPaths resolves, plus the same
# isolated CODEX_HOME override already applied to CompleteInstaller.psm1's
# Test-KICompleteCodexLocalCompliant (never the real, shared %USERPROFILE%\.codex).
$codexNode=Join-Path $targetRoot 'modules/codex-local/runtime/node.exe'
$codexCli=Join-Path $targetRoot 'modules/codex-local/npm-global/node_modules/@openai/codex/bin/codex.js'
$codexInstalled=(Test-Path -LiteralPath $codexMarker -PathType Leaf)-and(Test-Path -LiteralPath $codexNode -PathType Leaf)-and(Test-Path -LiteralPath $codexCli -PathType Leaf)
$codexVersionDetail='CLI nicht gefunden'
if($codexInstalled){
    $originalCodexHomeForThisCheck=$env:CODEX_HOME
    $env:CODEX_HOME=Join-Path $targetRoot 'state/codex-local/codex-home'
    try{$codexVersionOutput=& $codexNode $codexCli --version 2>$null;if($LASTEXITCODE-eq0-and$codexVersionOutput){$codexVersionDetail="CLI $codexVersionOutput"}}
    catch{}
    finally{$env:CODEX_HOME=$originalCodexHomeForThisCheck}
}
$results.Add((New-StatusResult 'Codex Local' $(if($codexInstalled){'Läuft'}else{'Gestoppt'}) $codexVersionDetail))
$results.Add((New-StatusResult 'RAG-Modul' $(if(Test-Path $ragMarker){'Läuft'}else{'Gestoppt'}) $(if(Test-Path $ragMarker){'Installiert; Import bedarfsgesteuert'}else{'Nicht installiert'})))

# Open-Terminal-Integration: PID + real CommandLine-Identität (niemals eine bloße PID-Existenz
# genügt -- PIDs werden vom Betriebssystem wiederverwendet), gefolgt von einem echten
# /openapi.json-Healthcheck. Meldet niemals den API-Key. Dieselbe Identitätsprüfung wie
# OpenTerminal.psm1's Test-KIOpenTerminalProcessIdentity, hier bewusst inline dupliziert (wie
# bereits beim Codex-Local-Block oben) statt eines Cross-Package-Imports, da das isolierte
# Open-Terminal-Paket selbst nicht neben diesem am TargetRoot bereitgestellten Skript liegt.
# 2.18.2 hotfix, real reproduziert: `uv tool run open-terminal ...` uebergibt an den eigentlichen,
# langlebigen Server-Prozess und beendet sich selbst kurz danach -- die urspruenglich erfasste PID
# (die des `uv.exe`-Launchers) wird dadurch fast sofort veraltet, waehrend der reale Server unter
# einer ANDEREN PID weiterlaeuft, als pip/uv-generierter Windows-Konsolenskript-Launcher, den
# Win32_Process mit Name "python.exe" meldet (der Launcher ist buchstaeblich ein eingebetteter
# Python-Interpreter), obwohl seine CommandLine weiterhin "open-terminal.exe run --host ... --port
# ..." nennt. 'python.exe' gehoert daher jetzt zu den erlaubten Namen, und ein fehlender/veralteter
# PID-Eintrag wird nicht mehr sofort als "Gestoppt" gewertet, sondern faellt auf eine identitaets-
# geprüfte Portbesitzer-Ermittlung zurueck (niemals eine bloße Portpruefung als Gesundheitsnachweis).
function Test-KIStackOpenTerminalIdentityForStatus {
    param([Parameter(Mandatory)][int]$ProcessId,[Parameter(Mandatory)][int]$Port,[Parameter(Mandatory)][string]$WorkspacePath)
    $proc=Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction SilentlyContinue
    if($null-eq$proc){return $false}
    if($proc.Name-notin@('uv.exe','uvx.exe','python.exe')){return $false}
    $commandLine=[string]$proc.CommandLine
    return ($commandLine-match'(?i)open-terminal')-and($commandLine-match[regex]::Escape("--port $Port")-or$commandLine-match[regex]::Escape("--port=$Port"))-and($commandLine-match[regex]::Escape($WorkspacePath))
}
$openTerminalMarker=Join-Path $targetRoot 'modules/open-terminal/installation.json'
$openTerminalPidFile=Join-Path $targetRoot 'state/open-terminal/open-terminal.pid'
$openTerminalWorkspace=Join-Path $targetRoot 'state/open-terminal/workspace'
if(-not(Test-Path -LiteralPath $openTerminalMarker -PathType Leaf)){
    $results.Add((New-StatusResult 'Open Terminal' 'Gestoppt' 'Nicht installiert'))
}else{
    try{
        $otMarker=Get-Content -LiteralPath $openTerminalMarker -Raw|ConvertFrom-Json
        $otHostValue=[string]$otMarker.host;$otPort=[int]$otMarker.port
        $otEndpoint="http://${otHostValue}:${otPort}"
        $otTrackedId=$null
        if(Test-Path -LiteralPath $openTerminalPidFile -PathType Leaf){
            $otRaw=(Get-Content -LiteralPath $openTerminalPidFile -Raw).Trim()
            if($otRaw-match'^\d+$'-and(Test-KIStackOpenTerminalIdentityForStatus -ProcessId ([int]$otRaw) -Port $otPort -WorkspacePath $openTerminalWorkspace)){
                $otTrackedId=[int]$otRaw
            }
        }
        if($null-eq$otTrackedId){
            foreach($otOwner in @(Get-NetTCPConnection -LocalPort $otPort -State Listen -ErrorAction SilentlyContinue|Select-Object -ExpandProperty OwningProcess -Unique)){
                if(Test-KIStackOpenTerminalIdentityForStatus -ProcessId ([int]$otOwner) -Port $otPort -WorkspacePath $openTerminalWorkspace){$otTrackedId=[int]$otOwner;break}
            }
        }
        if($null-eq$otTrackedId){
            $results.Add((New-StatusResult 'Open Terminal' 'Gestoppt' "Endpoint $otEndpoint"))
        }else{
            $otHealthy=$false;$otDetail="PID $otTrackedId"
            try{
                $otResponse=Invoke-WebRequest -Uri "$otEndpoint/openapi.json" -Method Get -TimeoutSec $TimeoutSeconds -UseBasicParsing -ErrorAction Stop
                $otHealthy=($otResponse.StatusCode-ge200-and$otResponse.StatusCode-lt400)
                $otDetail="PID $otTrackedId; HTTP $($otResponse.StatusCode)"
            }catch{$otDetail="PID $otTrackedId; Healthcheck fehlgeschlagen"}
            $results.Add((New-StatusResult 'Open Terminal' $(if($otHealthy){'Läuft'}else{'Fehler'}) $otDetail))
        }
    }catch{
        $results.Add((New-StatusResult 'Open Terminal' 'Fehler' $_.Exception.Message))
    }
}

# MCP-Runtime-Integration: mirrors the Open-Terminal block above exactly (same PID + real
# CommandLine-identity discipline, same inline duplication instead of a cross-package import of
# McpRuntime.psm1's own Test-KIMcpRuntimeProcessIdentity, for the same packaging reason). The
# reachability probe differs deliberately: mcp-runtime speaks native MCP over streamable-http,
# not a plain REST endpoint like Open Terminal's /openapi.json -- a bare GET has no defined
# success status in that protocol, so ANY HTTP response (including a 4xx/5xx from the server
# correctly rejecting a non-MCP GET) counts as "reachable"; only a real connection failure
# (nothing listening) counts as Gestoppt. Never logs the API key.
$mcpRuntimeMarker=Join-Path $targetRoot 'modules/mcp-runtime/installation.json'
$mcpRuntimePidFile=Join-Path $targetRoot 'state/mcp-runtime/mcp-runtime.pid'
if(-not(Test-Path -LiteralPath $mcpRuntimeMarker -PathType Leaf)){
    $results.Add((New-StatusResult 'MCP Runtime' 'Gestoppt' 'Nicht installiert'))
}else{
    try{
        $mcpMarker=Get-Content -LiteralPath $mcpRuntimeMarker -Raw|ConvertFrom-Json
        $mcpHostValue=[string]$mcpMarker.host;$mcpPort=[int]$mcpMarker.port
        $mcpEndpoint="http://${mcpHostValue}:${mcpPort}/mcp"
        $mcpTrackedId=$null
        if(Test-Path -LiteralPath $mcpRuntimePidFile -PathType Leaf){
            $mcpRaw=(Get-Content -LiteralPath $mcpRuntimePidFile -Raw).Trim()
            if($mcpRaw-match'^\d+$'){
                $mcpProc=Get-CimInstance Win32_Process -Filter "ProcessId=$mcpRaw" -ErrorAction SilentlyContinue
                $mcpCommandLine=if($null-ne$mcpProc){[string]$mcpProc.CommandLine}else{''}
                if($null-ne$mcpProc-and$mcpProc.Name-in@('uv.exe','uvx.exe','python.exe')-and$mcpCommandLine-match'(?i)mcp_launcher\.py'-and($mcpCommandLine-match[regex]::Escape("$mcpPort"))){
                    $mcpTrackedId=[int]$mcpRaw
                }
            }
        }
        if($null-eq$mcpTrackedId){
            $results.Add((New-StatusResult 'MCP Runtime' 'Gestoppt' "Endpoint $mcpEndpoint"))
        }else{
            $mcpHealthy=$false;$mcpDetail="PID $mcpTrackedId"
            try{
                $mcpResponse=Invoke-WebRequest -Uri $mcpEndpoint -Method Get -TimeoutSec $TimeoutSeconds -UseBasicParsing -ErrorAction Stop
                $mcpHealthy=$true;$mcpDetail="PID $mcpTrackedId; HTTP $($mcpResponse.StatusCode)"
            }catch{
                if($_.Exception.Response){$mcpHealthy=$true;$mcpDetail="PID $mcpTrackedId; HTTP $([int]$_.Exception.Response.StatusCode) (MCP erwartet keinen einfachen GET)"}
                else{$mcpDetail="PID $mcpTrackedId; Healthcheck fehlgeschlagen"}
            }
            $results.Add((New-StatusResult 'MCP Runtime' $(if($mcpHealthy){'Läuft'}else{'Fehler'}) $mcpDetail))
        }
    }catch{
        $results.Add((New-StatusResult 'MCP Runtime' 'Fehler' $_.Exception.Message))
    }
}

# OpenWebUI-Credential-Bootstrap-Workstream (Section 25): never displays the credential itself --
# Test-KIStackOpenWebUICredential's own status enum is mapped to the simpler, non-secret
# five-value vocabulary this report uses (Missing/Configured/Valid/Invalid/Unchecked).
try{
    Import-Module (Join-Path $targetRoot 'installer/complete/Lifecycle/KIStackOpenWebUICredential.psm1') -Force -DisableNameChecking -ErrorAction Stop
    $credentialStatus=Test-KIStackOpenWebUICredential -TargetRoot $targetRoot -TimeoutSec ([Math]::Min($TimeoutSeconds,5))
    $mapped=switch([string]$credentialStatus.status){
        'NotConfigured'{'Missing'}
        'Valid'{'Valid'}
        'Invalid'{'Invalid'}
        'InsufficientPrivileges'{'Configured'}
        default{'Unchecked'}
    }
    $results.Add((New-StatusResult 'OpenWebUICredential' $mapped $(if([string]$credentialStatus.status-eq'InsufficientPrivileges'){'Konfiguriert, aber keine Admin-Rolle'}elseif([string]$credentialStatus.reason){[string]$credentialStatus.reason}else{[string]$credentialStatus.status})))
}catch{
    $results.Add((New-StatusResult 'OpenWebUICredential' 'Unchecked' 'Statusprüfung konnte nicht ausgeführt werden'))
}

# 2.18.2 hotfix (real, reproduced defect): the Windows-side wsl.exe launcher process that starts
# the keeper can legitimately exit shortly after being started (real, reproduced on a live target:
# a login-shell-based launch died within ~1 second) while Debian itself briefly still reports
# Running -- matching on a still-alive Win32_Process for the launcher therefore both misses a
# real, still-running keeper once its own launcher has exited and stays blind to a keeper that
# never really came up. WSL-Keeper is now reported Running only when Debian is an actually
# running distribution AND a real 'sleep infinity' process is found inside it.
$runningDistros=@((& wsl.exe --list --running --quiet 2>$null)|ForEach-Object{$_.Trim([char]0).Trim()}|Where-Object{$_})
$debianRunning=$runningDistros -contains 'Debian'
$keeperProcessAlive=$false
$keeperDetail='Debian läuft nicht'
if($debianRunning){
    try{
        $pgrepOutput=@(& wsl.exe -d Debian -- pgrep -f 'sleep infinity' 2>$null)
        $keeperProcessAlive=($LASTEXITCODE-eq0)-and(@($pgrepOutput|Where-Object{$_-match'^\d+$'}).Count-gt0)
        $keeperDetail=if($keeperProcessAlive){'sleep infinity aktiv in Debian'}else{'Debian läuft, aber kein sleep-infinity-Prozess gefunden'}
    }catch{$keeperDetail='Statusprüfung des Keeper-Prozesses fehlgeschlagen'}
}
$results.Add((New-StatusResult 'WSL-Keeper' $(if($keeperProcessAlive){'Läuft'}else{'Gestoppt'}) $keeperDetail))

foreach($unit in @('valkey-server','uwsgi','nginx')){
    if(-not$debianRunning){$results.Add((New-StatusResult $unit 'Gestoppt' 'Debian läuft nicht'));continue}
    try{$state=((& wsl.exe -d Debian -- systemctl is-active $unit 2>$null)-join'').Trim();if($state-eq'active'){$results.Add((New-StatusResult $unit 'Läuft' 'active'))}elseif($state-in@('inactive','failed','deactivating','activating')){$results.Add((New-StatusResult $unit $(if($state-eq'failed'){'Fehler'}else{'Gestoppt'}) $state))}else{$results.Add((New-StatusResult $unit 'Fehler' $(if($state){$state}else{'Status unbekannt'})))}}catch{$results.Add((New-StatusResult $unit 'Fehler' $_.Exception.Message))}
}

$running=@($results|Where-Object Status -eq 'Läuft').Count
$errors=@($results|Where-Object Status -eq 'Fehler').Count
$stopped=@($results|Where-Object Status -eq 'Gestoppt').Count
if($errors){$overall='Fehler';$exitCode=2}elseif($running-eq0){$overall='Gestoppt';$exitCode=1}elseif($stopped){$overall='Teilweise gestartet';$exitCode=1}else{$overall='Läuft';$exitCode=0}

if($AsJson){
    # Maschinenlesbare Ausgabe (2.21). Nur lokale, bereits vorhandene Quellen; keine zusätzlichen
    # Health-/Prozess-/Netzwerkprüfungen, keine Secrets. Fehlende oder unlesbare Werte sind $null.
    function Read-StatusJsonFile([string]$Path){if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){return $null};try{Get-Content -LiteralPath $Path -Raw|ConvertFrom-Json}catch{$null}}
    function Read-StatusTextFile([string]$Path){if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){return $null};try{$text=(Get-Content -LiteralPath $Path -Raw).Trim();if($text){$text}else{$null}}catch{$null}}
    function Get-StatusProperty([object]$Object,[string]$Name){if($null-eq$Object){return $null};$property=$Object.PSObject.Properties[$Name];if($null-eq$property){return $null};$property.Value}
    function ConvertTo-StatusTimestamp([object]$Value){if($null-eq$Value){return $null};if($Value-is[DateTime]){return $Value.ToUniversalTime().ToString('o')};[string]$Value}
    function Get-StatusPackageVersion([string]$RelativeRoot){
        # Desktop Control / WinApp: nur Marker + VERSION (dieselben Dateien, die Install-KI* schreibt
        # und COMPONENTS.json als Probe nennt). Version nur, wenn lokal eindeutig.
        $root=Join-Path $targetRoot $RelativeRoot
        $marker=Read-StatusJsonFile (Join-Path $root 'installation.json')
        $stamp=Read-StatusTextFile (Join-Path $root 'VERSION')
        $markerVersion=[string](Get-StatusProperty $marker 'version')
        $version=if($stamp-and$markerVersion-and$stamp-ne$markerVersion){$null}elseif($stamp){$stamp}elseif($markerVersion){$markerVersion}else{$null}
        [ordered]@{installed=(Test-Path -LiteralPath (Join-Path $root 'installation.json') -PathType Leaf);version=$version}
    }
    function Get-StatusDirectoryInfo([string]$RelativePath,[string]$Filter,[switch]$Directories){
        $path=Join-Path $targetRoot $RelativePath
        $info=[ordered]@{path=$path;exists=(Test-Path -LiteralPath $path -PathType Container)}
        if($Filter){
            $entries=@(if(-not$info.exists){}elseif($Directories){Get-ChildItem -LiteralPath $path -Directory -ErrorAction SilentlyContinue}else{Get-ChildItem -LiteralPath $path -File -Filter $Filter -ErrorAction SilentlyContinue})
            $info.count=$entries.Count
            $info.latest=if($entries.Count){[string](@($entries|Sort-Object Name -Descending)[0].Name)}else{$null}
        }
        $info
    }

    $componentVersions=[ordered]@{}
    $contract=Read-StatusJsonFile (Join-Path $targetRoot 'installer/complete/Contracts/COMPONENTS.json')
    $recordedState=Get-StatusProperty (Read-StatusJsonFile (Join-Path $targetRoot 'state/complete-installer/components.json')) 'components'
    foreach($component in @(Get-StatusProperty $contract 'components')){
        $id=[string](Get-StatusProperty $component 'id');if(-not$id){continue}
        $installed=$null
        $probe=Get-StatusProperty $component 'probe'
        if($null-ne$probe-and(Get-StatusProperty $probe 'path')){
            $probePath=Join-Path $targetRoot ([string]$probe.path)
            if([string](Get-StatusProperty $probe 'type')-eq'text'){$installed=Read-StatusTextFile $probePath}
            elseif([string](Get-StatusProperty $probe 'type')-eq'json'){$probeMarker=Read-StatusJsonFile $probePath;foreach($field in @(Get-StatusProperty $probe 'fields')){$value=Get-StatusProperty $probeMarker ([string]$field);if($value){$installed=[string]$value;break}}}
        }
        $recorded=Get-StatusProperty $recordedState $id
        $componentVersions[$id]=[ordered]@{recorded=if($null-ne$recorded){[string]$recorded}else{$null};installed=$installed}
    }
    if($null-ne$recordedState){foreach($property in $recordedState.PSObject.Properties){if(-not$componentVersions.Contains($property.Name)){$componentVersions[$property.Name]=[ordered]@{recorded=[string]$property.Value;installed=$null}}}}

    $lastTransaction=$null
    $newest=$null
    foreach($directory in @(Get-ChildItem -LiteralPath (Join-Path $targetRoot 'state/complete-installer/transactions') -Directory -ErrorAction SilentlyContinue)){
        $transactionPath=Join-Path $directory.FullName 'transaction.json'
        $transaction=Read-StatusJsonFile $transactionPath
        if($null-eq$transaction){continue}
        $created=Get-StatusProperty $transaction 'createdAtUtc'
        $sortKey=try{if($created-is[DateTime]){[DateTimeOffset]$created.ToUniversalTime()}else{[DateTimeOffset]::Parse([string]$created,[Globalization.CultureInfo]::InvariantCulture)}}catch{[DateTimeOffset](Get-Item -LiteralPath $transactionPath).LastWriteTimeUtc}
        if($null-eq$newest-or$sortKey-gt$newest.sortKey-or($sortKey-eq$newest.sortKey-and[string]::CompareOrdinal($directory.Name,$newest.name)-gt0)){$newest=@{sortKey=$sortKey;name=$directory.Name;transaction=$transaction;created=$created}}
    }
    if($null-ne$newest){
        $tx=$newest.transaction
        $transactionId=Get-StatusProperty $tx 'transactionId'
        $lastTransaction=[ordered]@{
            transactionId=if($transactionId){[string]$transactionId}else{[string]$newest.name}
            status=Get-StatusProperty $tx 'status'
            mode=Get-StatusProperty $tx 'mode'
            createdAtUtc=ConvertTo-StatusTimestamp $newest.created
            failedSteps=@(@(Get-StatusProperty $tx 'steps')|Where-Object{$null-ne$_-and[string](Get-StatusProperty $_ 'status')-eq'Failed'}|ForEach-Object{[string](Get-StatusProperty $_ 'id')})
        }
    }

    $report=[ordered]@{
        schemaVersion='1.0'
        generatedAtUtc=[DateTime]::UtcNow.ToString('o')
        targetRoot=$targetRoot
        overall=$overall
        exitCode=$exitCode
        checks=@($results|ForEach-Object{[ordered]@{name=[string]$_.Name;status=[string]$_.Status;detail=if($null-ne$_.Detail){[string]$_.Detail}else{$null}}})
        versions=[ordered]@{completeInstaller=Read-StatusTextFile (Join-Path $targetRoot 'installer/complete/VERSION');components=$componentVersions}
        desktopControl=Get-StatusPackageVersion 'tools/desktop-control'
        winApp=Get-StatusPackageVersion 'tools/winapp'
        lastTransaction=$lastTransaction
        paths=[ordered]@{
            completeInstallerLogs=Get-StatusDirectoryInfo 'logs/complete-installer'
            backupRoot=Get-StatusDirectoryInfo 'backups'
            completeInstallerBackups=Get-StatusDirectoryInfo 'backups/complete-installer' '*' -Directories
            openWebUIDatabaseBackups=Get-StatusDirectoryInfo 'backups/openwebui-database' 'webui-db-backup-*.sqlite3'
        }
    }
    # Nicht-ASCII (Umlaute der bestehenden Statuswerte) als \u-Escapes: unabhängig von der Konsolen-Codepage.
    Write-Output ($report|ConvertTo-Json -Depth 10 -EscapeHandling EscapeNonAscii)
    exit $exitCode
}

Write-Host ''
Write-Host 'KI-Stack Status' -ForegroundColor Cyan
Write-Host ('='*72)
foreach($item in $results){$color=switch($item.Status){'Läuft'{'Green'}'Gestoppt'{'Yellow'}default{'Red'}};Write-Host ('{0,-26} {1,-10} {2}' -f $item.Name,$item.Status,$item.Detail) -ForegroundColor $color}
Write-Host ('-'*72)
Write-Host ("Gesamtstatus: {0}" -f $overall) -ForegroundColor $(if($exitCode-eq0){'Green'}elseif($exitCode-eq1){'Yellow'}else{'Red'})
Write-Host ("Zeitstempel:  {0}" -f ([DateTimeOffset]::Now.ToString('yyyy-MM-dd HH:mm:ss zzz')))
exit $exitCode
