[CmdletBinding()]
param([string]$PackageRoot = $PSScriptRoot)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Self-contained lifecycle contract suite for McpRuntime.psm1 (2.20 Phase 3): Status without MCP
# handshake, Start = listener wait + exactly ONE health check, Stop without health dependency and
# never against an identity-mismatched PID. NO real uv/Python/MCP server, NO network listener:
# process identity, listener probe, health check and Start-/Stop-Process are replaced by fakes in
# the module's own scope. The only real processes are short-lived pwsh children standing in for
# the uv launcher (and they are what Start may stop on failure -- never this test's own process).

$module = Import-Module (Join-Path $PackageRoot 'McpRuntime.psm1') -Force -PassThru
$fail = [Collections.Generic.List[string]]::new()
$checks = [ordered]@{}
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('KIMcpLifecycle-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$children = [Collections.Generic.List[object]]::new()

$config = [pscustomobject]@{
    host = '127.0.0.1'; port = 8021; apiKeyBytes = 32; packageSpec = 'open-terminal[mcp]==0.0.0-fake'
    health = [pscustomobject]@{ timeoutSeconds = 2; intervalSeconds = 1; requestTimeoutSeconds = 1 }
}

& $module {
    $script:fake = $null
    function script:Reset-KIMcpFake {
        $script:fake = [pscustomobject]@{
            events = [Collections.Generic.List[string]]::new()
            alive = [Collections.Generic.List[int]]::new()
            validIds = [Collections.Generic.List[int]]::new()
            listenerPid = $null; listenerAfterPolls = 0; listenerPolls = 0
            healthResult = $null; healthThrows = $false; stopThrows = $false
            launcher = $null; startProcessCalls = 0
        }
    }
    function script:Get-NetTCPConnection {
        [CmdletBinding()] param([string]$State, [string]$LocalAddress, [int]$LocalPort)
        $script:fake.listenerPolls++
        if ($null -eq $script:fake.listenerPid -or $script:fake.listenerPolls -le $script:fake.listenerAfterPolls) { $script:fake.events.Add('listener-poll'); return $null }
        $script:fake.events.Add('listener-ready')
        [pscustomobject]@{ State = $State; LocalAddress = $LocalAddress; LocalPort = $LocalPort; OwningProcess = $script:fake.listenerPid }
    }
    function script:Test-KIMcpRuntimeProcessIdentity {
        [CmdletBinding()] param([int]$ProcessId, [int]$Port, [string]$WorkspacePath, [string[]]$AllowedNames)
        $script:fake.validIds.Contains($ProcessId)
    }
    function script:Get-Process {
        [CmdletBinding()] param([int]$Id)
        if ($script:fake.alive.Contains($Id)) { [pscustomobject]@{ Id = $Id } } else { $null }
    }
    function script:Stop-Process {
        [CmdletBinding()] param([int]$Id, [switch]$Force)
        $script:fake.events.Add("stop:$Id")
        if ($script:fake.stopThrows) { throw "Zugriff verweigert ($Id)" }
        [void]$script:fake.alive.Remove($Id)
    }
    function script:Test-KIMcpRuntimeHealthy {
        [CmdletBinding()] param([object]$Config, [object]$ApiKey, [int]$RequestTimeoutSeconds, [string]$OpenWebUIPythonExe)
        $script:fake.events.Add('health')
        if ($script:fake.healthThrows) { throw 'Health darf hier nicht aufgerufen werden.' }
        $script:fake.healthResult
    }
    function script:Assert-KIMcpRuntimeApiKey {
        [CmdletBinding()] param([string]$TargetRoot, [int]$Bytes)
        [pscustomobject]@{ created = $false; credential = [pscustomobject]@{ apiKey = (ConvertTo-SecureString 'fake-key' -AsPlainText -Force) } }
    }
    function script:Get-KIMcpRuntimeCredential {
        [CmdletBinding()] param([string]$TargetRoot)
        [pscustomobject]@{ decryptionFailed = $false; apiKey = (ConvertTo-SecureString 'fake-key' -AsPlainText -Force) }
    }
    function script:Assert-KIMcpRuntimeManagedUv { [CmdletBinding()] param([string]$TargetRoot) [pscustomobject]@{ command = 'uv.exe'; argumentsPrefix = @() } }
    function script:Start-Process {
        [CmdletBinding()] param([string]$FilePath, [object[]]$ArgumentList, [string]$WindowStyle, [switch]$PassThru)
        $script:fake.startProcessCalls++
        $script:fake.events.Add('start-process')
        $script:fake.launcher
    }
}

function Invoke-KIMcpFakeReset { & $module { Reset-KIMcpFake } }
function Get-KIMcpFake { & $module { $script:fake } }
function New-KIMcpFakeLauncher {
    # A real, harmless pwsh child standing in for the uv launcher process ([Diagnostics.Process]).
    param([switch]$Exited)
    $command = if ($Exited) { 'exit 3' } else { 'Start-Sleep -Seconds 60' }
    $p = Microsoft.PowerShell.Management\Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList @('-NoLogo', '-NoProfile', '-Command', $command) -WindowStyle Hidden -PassThru
    $children.Add($p)
    if ($Exited) { $p.WaitForExit() }
    $p
}
function Set-KIMcpPidFile { param([string]$Root, [int]$Id) $paths = Get-KIMcpRuntimePaths -TargetRoot $Root; New-Item -ItemType Directory -Path $paths.stateRoot -Force | Out-Null; Set-Content -LiteralPath $paths.pidFile -Value ([string]$Id) -Encoding ascii; $paths.pidFile }
function Add-KIMcpCheck { param([string]$Name, [System.Collections.IDictionary]$Values) $checks[$Name] = $Values; if ($Values.Values -contains $false) { $fail.Add("$Name failed: " + ($Values | ConvertTo-Json -Compress -Depth 5)) } }
$healthyProbe = [pscustomobject]@{ reachable = $true; healthy = $true; uri = 'http://127.0.0.1:8021/mcp'; toolCount = 27; durationMs = 5 }
$unhealthyProbe = [pscustomobject]@{ reachable = $true; healthy = $false; uri = 'http://127.0.0.1:8021/mcp'; toolCount = 3; durationMs = 5; missingUiTools = @('ui_execute_workflow'); presentForbiddenUiTools = @(); missingOpenTerminalTools = @() }

try {
    # 1-2. Status: running process + listener, no MCP handshake
    $t = Join-Path $scratch 'status-ok'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.alive.Add(1001); $f.validIds.Add(1001); $f.listenerPid = 1001; $f.healthThrows = $true
    Set-KIMcpPidFile -Root $t -Id 1001 | Out-Null
    $s = Get-KIMcpRuntimeStatus -TargetRoot $t -ConfigOverride $config
    Add-KIMcpCheck 'statusRunningWithoutHealthCall' ([ordered]@{
        running = ($s.state -eq 'Running'); identity = [bool]$s.processIdentityValid; listener = [bool]$s.listenerPresent
        healthyNull = ($null -eq $s.healthy); healthCheckNotPerformed = ($s.healthCheck -eq 'NotPerformed'); noHealthCall = (-not $f.events.Contains('health'))
    })

    # 3. Status: listener missing
    $f.listenerPid = $null; $f.events.Clear()
    $s = Get-KIMcpRuntimeStatus -TargetRoot $t -ConfigOverride $config
    Add-KIMcpCheck 'statusDetectsMissingListener' ([ordered]@{ failedState = ($s.state -eq 'Failed'); listenerAbsent = (-not $s.listenerPresent); noHealthCall = (-not $f.events.Contains('health')) })

    # 4-5. Start: waits for listener, then exactly ONE health check; persists the verified listener PID
    $t = Join-Path $scratch 'start-ok'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.launcher = New-KIMcpFakeLauncher; $f.listenerPid = 2002; $f.listenerAfterPolls = 3; $f.validIds.Add(2002); $f.healthResult = $healthyProbe
    $r = Start-KIMcpRuntime -TargetRoot $t -ConfigOverride $config -PackageRoot $PackageRoot
    $events = @($f.events)
    $paths = Get-KIMcpRuntimePaths -TargetRoot $t
    Add-KIMcpCheck 'startWaitsForListenerThenSingleHealth' ([ordered]@{
        passed = [bool]$r.passed; started = ($r.status -eq 'Started')
        polledBeforeReady = (@($events | Where-Object { $_ -eq 'listener-poll' }).Count -ge 3)
        healthAfterListener = ([array]::IndexOf($events, 'health') -gt [array]::IndexOf($events, 'listener-ready'))
        exactlyOneHealth = (@($events | Where-Object { $_ -eq 'health' }).Count -eq 1)
        pidFileIsListenerOwner = ((Get-Content -LiteralPath $paths.pidFile -Raw).Trim() -eq '2002')
        telemetry = ($null -ne $r.listenerReadyMs -and $null -ne $r.healthCheckMs -and [int]$r.startupDurationMs -ge 0)
    })

    # 6. Start: health failure fails closed, cleans up only verified processes, still ONE health call
    $t = Join-Path $scratch 'start-unhealthy'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.launcher = New-KIMcpFakeLauncher; $f.listenerPid = 2003; $f.validIds.Add(2003); $f.healthResult = $unhealthyProbe
    $r = Start-KIMcpRuntime -TargetRoot $t -ConfigOverride $config -PackageRoot $PackageRoot
    $events = @($f.events)
    Add-KIMcpCheck 'startFailsOnHealthFailure' ([ordered]@{
        notPassed = (-not $r.passed); failed = ($r.status -eq 'Failed'); stageHealth = ($r.stage -eq 'Health')
        exactlyOneHealth = (@($events | Where-Object { $_ -eq 'health' }).Count -eq 1)
        stoppedLauncherAndVerifiedListener = ($events -contains "stop:$($f.launcher.Id)" -and $events -contains 'stop:2003')
        pidFileRemoved = (-not (Test-Path -LiteralPath (Get-KIMcpRuntimePaths -TargetRoot $t).pidFile))
    })

    # Start: listener never appears / process dies during startup -> no health call at all
    $t = Join-Path $scratch 'start-nolistener'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.launcher = New-KIMcpFakeLauncher; $f.healthThrows = $true
    $r = Start-KIMcpRuntime -TargetRoot $t -ConfigOverride $config -PackageRoot $PackageRoot
    Add-KIMcpCheck 'startListenerTimeoutWithoutHealth' ([ordered]@{ notPassed = (-not $r.passed); stageListener = ($r.stage -eq 'Listener'); noHealthCall = (-not $f.events.Contains('health')) })
    $t = Join-Path $scratch 'start-died'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.launcher = New-KIMcpFakeLauncher -Exited; $f.healthThrows = $true
    $r = Start-KIMcpRuntime -TargetRoot $t -ConfigOverride $config -PackageRoot $PackageRoot
    Add-KIMcpCheck 'startProcessDiedDuringStartup' ([ordered]@{ notPassed = (-not $r.passed); stageListener = ($r.stage -eq 'Listener'); reasonMentionsExit = ([string]$r.reason -match 'Exitcode 3'); noHealthCall = (-not $f.events.Contains('health')) })

    # Start: already running (verified PID) -> one health, no second launch
    $t = Join-Path $scratch 'start-already'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.alive.Add(2005); $f.validIds.Add(2005); $f.healthResult = $healthyProbe
    Set-KIMcpPidFile -Root $t -Id 2005 | Out-Null
    $r = Start-KIMcpRuntime -TargetRoot $t -ConfigOverride $config -PackageRoot $PackageRoot
    Add-KIMcpCheck 'startAlreadyRunning' ([ordered]@{ alreadyRunning = ($r.status -eq 'AlreadyRunning'); noLaunch = ($f.startProcessCalls -eq 0); oneHealth = (@($f.events | Where-Object { $_ -eq 'health' }).Count -eq 1) })

    # 7. Stop works although health would be broken
    $t = Join-Path $scratch 'stop-ok'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.alive.Add(3003); $f.validIds.Add(3003); $f.healthThrows = $true
    $pidFile = Set-KIMcpPidFile -Root $t -Id 3003
    $r = Stop-KIMcpRuntime -TargetRoot $t -ConfigOverride $config
    Add-KIMcpCheck 'stopWithoutHealthDependency' ([ordered]@{ passed = [bool]$r.passed; stopped = ($r.status -eq 'Stopped'); stoppedExactPid = $f.events.Contains('stop:3003'); noHealthCall = (-not $f.events.Contains('health')); pidFileRemoved = (-not (Test-Path -LiteralPath $pidFile)); duration = ([int]$r.durationMs -ge 0) })

    # 8. Stop never kills on identity mismatch and does not claim success
    $t = Join-Path $scratch 'stop-mismatch'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.alive.Add(4004)
    $pidFile = Set-KIMcpPidFile -Root $t -Id 4004
    $r = Stop-KIMcpRuntime -TargetRoot $t -ConfigOverride $config
    Add-KIMcpCheck 'stopNeverKillsIdentityMismatch' ([ordered]@{ notPassed = (-not $r.passed); identityMismatch = ($r.status -eq 'IdentityMismatch'); noStopProcess = (-not ($f.events | Where-Object { $_ -like 'stop:*' })); pidFileKept = (Test-Path -LiteralPath $pidFile) })

    # Stop: already gone / no state / Stop-Process failure
    $t = Join-Path $scratch 'stop-gone'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $pidFile = Set-KIMcpPidFile -Root $t -Id 5005
    $r = Stop-KIMcpRuntime -TargetRoot $t -ConfigOverride $config
    $r2 = Stop-KIMcpRuntime -TargetRoot (Join-Path $scratch 'stop-nostate') -ConfigOverride $config
    Add-KIMcpCheck 'stopAlreadyStopped' ([ordered]@{ gone = ($r.status -eq 'AlreadyStopped' -and [bool]$r.passed); stalePidRemoved = (-not (Test-Path -LiteralPath $pidFile)); noState = ($r2.status -eq 'AlreadyStopped' -and [bool]$r2.passed) })
    $t = Join-Path $scratch 'stop-fails'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.alive.Add(6006); $f.validIds.Add(6006); $f.stopThrows = $true
    $pidFile = Set-KIMcpPidFile -Root $t -Id 6006
    $r = Stop-KIMcpRuntime -TargetRoot $t -ConfigOverride $config
    Add-KIMcpCheck 'stopFailureReported' ([ordered]@{ notPassed = (-not $r.passed); stopFailed = ($r.status -eq 'StopFailed'); pidFileKept = (Test-Path -LiteralPath $pidFile) })

    # 9. The explicit Health path still runs the real health function (exactly once)
    $t = Join-Path $scratch 'health'; Invoke-KIMcpFakeReset; $f = Get-KIMcpFake
    $f.alive.Add(7007); $f.validIds.Add(7007); $f.listenerPid = 7007; $f.healthResult = $healthyProbe
    Set-KIMcpPidFile -Root $t -Id 7007 | Out-Null
    $h = Get-KIMcpRuntimeStatus -TargetRoot $t -ConfigOverride $config -IncludeHealth
    $gateSource = Get-Content -LiteralPath (Join-Path $PackageRoot 'Test-KIStackMcpRuntime.ps1') -Raw
    Add-KIMcpCheck 'healthPathUsesRealHealthCheck' ([ordered]@{
        passed = [bool]$h.passed; healthy = ($h.healthy -eq $true); reachable = ($h.healthCheck -eq 'Reachable')
        oneHealth = (@($f.events | Where-Object { $_ -eq 'health' }).Count -eq 1)
        validationGateStillCallsHealth = $gateSource.Contains('Test-KIMcpRuntimeHealthy')
    })

    $passed = $fail.Count -eq 0
    [pscustomobject]@{ passed = $passed; checks = $checks; failures = @($fail) } | ConvertTo-Json -Depth 8
    if (-not $passed) { throw 'MCP-Runtime-Lifecycle-Regression fehlgeschlagen.' }
} finally {
    foreach ($child in $children) { try { if (-not $child.HasExited) { $child.Kill() } } catch {} }
    Remove-Module McpRuntime -Force -ErrorAction SilentlyContinue
    try { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue } catch {}
}
