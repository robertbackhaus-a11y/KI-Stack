[CmdletBinding()]
param([string]$TargetRoot=$PSScriptRoot,[switch]$IncludeComfyUIOutput,[ValidateRange(0,10000)][int]$RetentionCount=0)

# KI-Stack 2.21 Phase 2: kaltes, stack-weites Verzeichnis-Backup lokaler Konfiguration (Klasse B)
# und persistenter Nutzerdaten (Klasse D). Vertrag: installer/complete/Contracts/BACKUP-RESTORE.md.
# Kein Restore, kein Stop/Start, keine Secrets (Klasse E), kein Rollback-Ersatz.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if($PSVersionTable.PSEdition -ne 'Core' -or $PSVersionTable.PSVersion.Major -lt 7){throw 'PowerShell 7 ist erforderlich; Windows PowerShell wird nicht unterstützt.'}

# TargetRoot: gleiche Konvention wie Get-KIStackStatus.ps1 (Skriptordner; aus der installierten
# Kopie unter <TargetRoot>\installer\complete\Lifecycle drei Ebenen höher).
if(-not$PSBoundParameters.ContainsKey('TargetRoot')){
    $lifecycleParent=Split-Path -Parent $PSScriptRoot
    if((Split-Path -Leaf $PSScriptRoot)-eq'Lifecycle'-and(Split-Path -Leaf $lifecycleParent)-eq'complete'-and(Split-Path -Leaf (Split-Path -Parent $lifecycleParent))-eq'installer'){
        $TargetRoot=Split-Path -Parent (Split-Path -Parent $lifecycleParent)
    }
}
$root=[IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($TargetRoot))
if(-not(Test-Path -LiteralPath $root -PathType Container)){throw "TargetRoot nicht gefunden: $root"}

# Ausschließlich explizit bekannte Pfade (relativ zu TargetRoot). Kein rekursives Einsammeln von
# *.json/*.yaml. Alles, was hier nicht steht, wird nicht gesichert.
$knownItems=[Collections.Generic.List[object]]::new()
$knownItems.Add([ordered]@{id='rag-sources-config';dataClass='B';path='modules\rag\Config\sources.json';type='file'})
$knownItems.Add([ordered]@{id='comfyui-extra-model-paths';dataClass='B';path='modules\comfyui\extra_model_paths.yaml';type='file'})
$knownItems.Add([ordered]@{id='desktop-control-config';dataClass='B';path='tools\desktop-control\current\Config\desktop-control.config.json';type='file'})
$knownItems.Add([ordered]@{id='desktop-control-policy';dataClass='B';path='tools\desktop-control\current\Config\desktop-control.policy.json';type='file'})
$knownItems.Add([ordered]@{id='openwebui-data';dataClass='D';path='OpenWebUI\data';type='directory';excludeTopLevel=@('cache')})
$knownItems.Add([ordered]@{id='rag-sources';dataClass='D';path='data\rag\sources';type='directory'})
$knownItems.Add([ordered]@{id='rag-state';dataClass='D';path='state\rag\state.json';type='file'})
$knownItems.Add([ordered]@{id='comfyui-user';dataClass='D';path='data\comfyui\user';type='directory'})
if($IncludeComfyUIOutput){$knownItems.Add([ordered]@{id='comfyui-output';dataClass='D';path='data\comfyui\output';type='directory'})}
# Dateinamen, die unabhängig vom Fundort nie gesichert werden (Klasse E).
$secretFileNames=@('.webui_secret_key')

# Vorbedingung: Cold Backup. OpenWebUI darf nicht laufen (gleiches CommandLine-Muster wie
# Stop-KIStack-Applications.ps1 / Restore-KIStackOpenWebUIDatabase.ps1). Kein automatisches Stoppen.
$venvToken=(Join-Path $root 'python\venvs\openwebui').ToLowerInvariant()
$openWebUIProcesses=@(Get-CimInstance Win32_Process -ErrorAction Stop|Where-Object{
    $commandLine=[string]$_.CommandLine
    -not[string]::IsNullOrWhiteSpace($commandLine)-and$commandLine.ToLowerInvariant().Contains($venvToken)-and$commandLine.ToLowerInvariant().Contains('open_webui')
})
if($openWebUIProcesses.Count-gt0){
    throw ("OpenWebUI läuft noch (PID {0}). Das Stack-Backup ist ein Cold Backup: bitte zuerst den Stack (Stop-KIStack.cmd) bzw. OpenWebUI stoppen und das Backup danach erneut starten. Es wurde nichts gesichert und nichts gestoppt." -f (($openWebUIProcesses|ForEach-Object{$_.ProcessId}) -join ', '))
}

$stackBackupRoot=Join-Path $root 'backups\stack'
$createdAt=[DateTime]::UtcNow
$backupName='kistack-backup-'+$createdAt.ToString('yyyyMMddTHHmmssZ')
$finalPath=Join-Path $stackBackupRoot $backupName
$stagingPath=Join-Path $stackBackupRoot ('.'+$backupName+'.partial')
if((Test-Path -LiteralPath $finalPath)-or(Test-Path -LiteralPath $stagingPath)){throw "Stack-Backup existiert bereits (Namenskollision): $finalPath"}

# Versionen: dieselben lokalen Quellen wie Phase 1, über Get-KIStackStatus.ps1 -AsJson (kein
# zweiter Versionssammler, kein BUILD-REPORT.json). Best effort: fehlt etwas, bleibt es null.
$kiStackVersion=$null;$components=[ordered]@{}
try{
    $statusRaw=& ([Environment]::ProcessPath) -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Get-KIStackStatus.ps1') -AsJson -TargetRoot $root -TimeoutSeconds 1 2>$null
    $status=($statusRaw -join "`n")|ConvertFrom-Json -Depth 20
    $kiStackVersion=$status.versions.completeInstaller
    if($null-ne$status.versions.components){$components=$status.versions.components}
}catch{$kiStackVersion=$null;$components=[ordered]@{}}
$global:LASTEXITCODE=0
$openWebUIVersion=$null
$sitePackages=Join-Path $root 'python\venvs\openwebui\Lib\site-packages'
if(Test-Path -LiteralPath $sitePackages -PathType Container){
    $distInfo=@(Get-ChildItem -LiteralPath $sitePackages -Directory -Filter 'open_webui-*.dist-info')
    if($distInfo.Count-eq1-and$distInfo[0].Name-match'^open_webui-(.+)\.dist-info$'){$openWebUIVersion=$Matches[1]}
}

try{
    New-Item -ItemType Directory -Path $stagingPath -Force|Out-Null
    $includedItems=[Collections.Generic.List[object]]::new()
    foreach($item in $knownItems){
        $sourcePath=Join-Path $root $item.path
        if(-not(Test-Path -LiteralPath $sourcePath)){continue}
        $sourceInfo=Get-Item -LiteralPath $sourcePath -Force
        if($sourceInfo.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)){throw "Quellpfad ist ein Reparse Point (Junction/Symlink) und wird nicht verfolgt: $($item.path)"}
        if(($item.type-eq'directory')-ne$sourceInfo.PSIsContainer){throw "Quellpfad hat unerwarteten Typ (erwartet $($item.type)): $($item.path)"}
        $files=[Collections.Generic.List[object]]::new()
        if($item.type-eq'file'){
            $files.Add([pscustomobject]@{Source=$sourceInfo.FullName;Relative=''})
        }else{
            $exclude=if($item.Contains('excludeTopLevel')){@($item.excludeTopLevel)}else{@()}
            $entries=foreach($top in @(Get-ChildItem -LiteralPath $sourcePath -Force|Where-Object{$_.Name-notin$exclude})){
                $top
                if($top.PSIsContainer-and-not$top.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)){Get-ChildItem -LiteralPath $top.FullName -Recurse -Force}
            }
            foreach($entry in @($entries)){
                if($entry.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)){throw "Reparse Point (Junction/Symlink) unter $($item.path) wird nicht verfolgt: $([IO.Path]::GetRelativePath($root,$entry.FullName))"}
                if($entry.PSIsContainer-or$entry.Name-in$secretFileNames){continue}
                $files.Add([pscustomobject]@{Source=$entry.FullName;Relative=[IO.Path]::GetRelativePath($sourcePath,$entry.FullName)})
            }
        }
        $backupRelativePath='data\'+$item.path
        $sizeBytes=[long]0
        foreach($file in $files){
            $destination=if($file.Relative){Join-Path (Join-Path $stagingPath $backupRelativePath) $file.Relative}else{Join-Path $stagingPath $backupRelativePath}
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
            [IO.File]::Copy($file.Source,$destination,$false)
            $sizeBytes+=([IO.FileInfo]::new($destination)).Length
        }
        $manifestEntry=[ordered]@{id=$item.id;dataClass=$item.dataClass;sourceRelativePath=$item.path;backupRelativePath=$backupRelativePath;type=$item.type;required=$false;fileCount=$files.Count;sizeBytes=$sizeBytes}
        if($item.Contains('excludeTopLevel')){$manifestEntry.excludedRelativePaths=@($item.excludeTopLevel)}
        $includedItems.Add($manifestEntry)
    }

    $manifest=[ordered]@{
        schemaVersion='1.0'
        createdAtUtc=$createdAt.ToString('o')
        targetRoot=$root
        machineName=[Environment]::MachineName
        kiStackVersion=$kiStackVersion
        openWebUIVersion=$openWebUIVersion
        containsSecrets=$false
        backupType='cold-directory'
        options=[ordered]@{includeComfyUIOutput=[bool]$IncludeComfyUIOutput}
        components=$components
        items=@($includedItems)
    }
    [IO.File]::WriteAllText((Join-Path $stagingPath 'manifest.json'),($manifest|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))

    # SHA256SUMS.txt: jede Datei im Backup außer sich selbst, relativ zum Backup-Root, ordinal sortiert.
    $relativePaths=[string[]]@(Get-ChildItem -LiteralPath $stagingPath -Recurse -File -Force|ForEach-Object{[IO.Path]::GetRelativePath($stagingPath,$_.FullName)})
    [Array]::Sort($relativePaths,[StringComparer]::Ordinal)
    $sumLines=foreach($relative in $relativePaths){"{0}  {1}" -f (Get-FileHash -LiteralPath (Join-Path $stagingPath $relative) -Algorithm SHA256).Hash.ToLowerInvariant(),$relative}
    [IO.File]::WriteAllText((Join-Path $stagingPath 'SHA256SUMS.txt'),((@($sumLines) -join "`r`n")+"`r`n"),[Text.UTF8Encoding]::new($false))
    $totalBytes=[long]0
    foreach($file in @(Get-ChildItem -LiteralPath $stagingPath -Recurse -File -Force)){$totalBytes+=$file.Length}

    # Erst nach vollständigem Manifest + SHA256SUMS wird das Staging zum gültigen Backup.
    [IO.Directory]::Move($stagingPath,$finalPath)
}catch{
    if(Test-Path -LiteralPath $stagingPath){Remove-Item -LiteralPath $stagingPath -Recurse -Force -ErrorAction SilentlyContinue}
    throw "Stack-Backup fehlgeschlagen, kein Backup erzeugt: $($_.Exception.Message)"
}

# Retention (Default 0 = nichts löschen): nur erfolgreiche Stack-Backups unter backups\stack.
$deleted=[Collections.Generic.List[string]]::new()
if($RetentionCount-gt0){
    $completed=@(Get-ChildItem -LiteralPath $stackBackupRoot -Directory -Force|Where-Object{
        $_.Name-cmatch'^kistack-backup-\d{8}T\d{6}Z$'-and(Test-Path -LiteralPath (Join-Path $_.FullName 'manifest.json') -PathType Leaf)-and(Test-Path -LiteralPath (Join-Path $_.FullName 'SHA256SUMS.txt') -PathType Leaf)
    }|Sort-Object Name -Descending)
    foreach($old in @($completed|Select-Object -Skip $RetentionCount)){
        Remove-Item -LiteralPath $old.FullName -Recurse -Force
        $deleted.Add($old.Name)
    }
}

[pscustomobject][ordered]@{
    passed=$true
    backupPath=$finalPath
    createdAtUtc=$createdAt.ToString('o')
    itemsIncluded=$includedItems.Count
    filesHashed=$relativePaths.Count
    sizeBytes=$totalBytes
    containsSecrets=$false
    retention=[pscustomobject]@{requested=$RetentionCount;deleted=@($deleted)}
}
