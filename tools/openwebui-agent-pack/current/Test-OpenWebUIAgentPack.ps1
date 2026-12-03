[CmdletBinding()]
param([string]$PackageRoot = $PSScriptRoot)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if($PSVersionTable.PSEdition -ne 'Core' -or $PSVersionTable.PSVersion.Major -lt 7){throw 'PowerShell 7 ist erforderlich; Windows PowerShell wird nicht unterstützt.'}
$failures = [Collections.Generic.List[string]]::new()
$required = @(
    'VERSION','Config/agent-pack.config.json','Definitions/ki-stack-it-technik.json','Definitions/ki-stack-allgemein.json','Definitions/ki-stack-research.json',
    'OpenWebUIAgentPack.psm1','Invoke-OpenWebUIAgentPack.ps1','Test-OpenWebUIAgentPackTarget.ps1','New-OpenWebUIAgentPackArchive.ps1','Start-OpenWebUI-Agent-Pack-SelfTest.cmd',
    'Start-OpenWebUI-Agent-Pack-DryRun.cmd','Start-OpenWebUI-Agent-Pack-Execute.cmd','Test-AgentPackHttpFailures.ps1','README.md','MANIFEST.json','SHA256SUMS.txt'
)
foreach ($relative in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $PackageRoot $relative) -PathType Leaf)) { $failures.Add("Fehlt: $relative") }
}
$version = (Get-Content -LiteralPath (Join-Path $PackageRoot 'VERSION') -Raw).Trim()
$config = Get-Content -LiteralPath (Join-Path $PackageRoot 'Config\agent-pack.config.json') -Raw | ConvertFrom-Json -Depth 20
$manifest = Get-Content -LiteralPath (Join-Path $PackageRoot 'MANIFEST.json') -Raw | ConvertFrom-Json -Depth 20
if ($version -ne '1.10.0' -or $config.version -ne $version -or $manifest.version -ne $version) { $failures.Add('Versionskonsistenz') }
$definitions = @(Get-ChildItem -LiteralPath (Join-Path $PackageRoot 'Definitions') -File -Filter '*.json' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json -Depth 30 })
Import-Module (Join-Path $PackageRoot 'OpenWebUIAgentPack.psm1') -Force -DisableNameChecking
if (($definitions.id | Sort-Object) -join '|' -ne 'ki-stack-allgemein|ki-stack-it-technik|ki-stack-research') { $failures.Add('Technische IDs') }
foreach ($definition in $definitions) {
    if ($definition.schemaVersion -ne '1.0' -or [string]::IsNullOrWhiteSpace($definition.displayName) -or [string]::IsNullOrWhiteSpace($definition.systemPrompt)) { $failures.Add("Definitionsschema: $($definition.id)") }
    if ($definition.functionCalling -ne 'native') { $failures.Add("Function Calling: $($definition.id)") }
    if ($definition.codeInterpreter -ne $true) { $failures.Add("Code Interpreter: $($definition.id)") }
    # The static definition file itself never carries a real binding (knowledge/toolIds/
    # skillIds/functionIds all stay empty for every profile, including ki-stack-research
    # -- its RAG knowledge and dynamic extensionTools opt-out are separate, explicit
    # fields resolved at install time, not values baked into this file).
    if (@($definition.knowledge).Count -or @($definition.toolIds).Count -or @($definition.skillIds).Count -or @($definition.functionIds).Count) { $failures.Add("Unerwünschte Bindung: $($definition.id)") }
}
$research = $definitions | Where-Object id -eq 'ki-stack-research'
if ($null -eq $research) {
    $failures.Add('ki-stack-research fehlt')
} else {
    if ([string]$research.knowledgeSource -ne 'rag-global') { $failures.Add('ki-stack-research: knowledgeSource') }
    if ([bool]$research.extensionTools -ne $false) { $failures.Add('ki-stack-research: extensionTools muss deaktiviert sein') }
    $deniedBuiltinTools = @('time','user_input','files','chats','subagents','memory','image_generation','notes')
    foreach ($category in $deniedBuiltinTools) {
        if ([bool]$research.builtinTools.$category -ne $false) { $failures.Add("ki-stack-research: builtinTools.$category muss verboten sein") }
    }
    $allowedBuiltinTools = @('knowledge','web_search','code_interpreter')
    foreach ($category in $allowedBuiltinTools) {
        if ([bool]$research.builtinTools.$category -ne $true) { $failures.Add("ki-stack-research: builtinTools.$category muss erlaubt sein") }
    }
    # 'terminal' gates OpenWebUI's terminal-server tool bridge (utils/middleware.py) --
    # the closest real capability to "beliebige Shell gegen Host" this schema exposes.
    # It defaults to true when absent (get_model_capability(name, default=True)), so it
    # must be explicitly denied here even though no terminal_server.connections admin
    # config exists anywhere in this KI-Stack deployment today (defense in depth, not
    # reliance on an external precondition staying absent).
    if ([bool]$research.capabilities.image_generation -ne $false -or [bool]$research.capabilities.memory -ne $false -or [bool]$research.capabilities.terminal -ne $false) { $failures.Add('ki-stack-research: capabilities-Deny-Liste') }
}
# 2.17 Phase 1: native-memory gates. it-technik/allgemein must package-declare
# capabilities.builtin_tools:true (fixes the real Phase-0 misconfiguration --
# capabilities.memory:true alone is silently overridden by builtin_tools:false),
# capabilities.memory:true, and builtinTools.memory:true so all three are reasserted on
# every reconcile rather than depending on an undeclared, drift-prone default.
foreach ($id in @('ki-stack-it-technik','ki-stack-allgemein')) {
    $definition = $definitions | Where-Object id -eq $id
    if ($null -eq $definition) { $failures.Add("${id} fehlt"); continue }
    if ([bool]$definition.capabilities.builtin_tools -ne $true) { $failures.Add("${id}: capabilities.builtin_tools muss true sein") }
    if ([bool]$definition.capabilities.memory -ne $true) { $failures.Add("${id}: capabilities.memory muss true sein") }
    if ([bool]$definition.builtinTools.memory -ne $true) { $failures.Add("${id}: builtinTools.memory muss true sein") }
}

# Offline, form-generation-level proof (no live target needed -- New-AgentPackModelForm
# only reads local Definitions/*.json): the MCP binding survives alongside the new
# memory-related capabilities, and generating the form twice in a row (simulating a
# repeated reconcile) is fully deterministic -- no duplicate toolIds, no drift between
# the two calls.
foreach ($id in @('ki-stack-it-technik','ki-stack-allgemein')) {
    $definition = $definitions | Where-Object id -eq $id
    $forms = @(1,2 | ForEach-Object { New-AgentPackModelForm -Definition $definition -BaseModelId 'fixture-base-model' })
    $toolIds0 = @($forms[0].meta.toolIds)
    if ($toolIds0 -notcontains 'server:mcp:ki-stack-mcp-runtime') { $failures.Add("${id}: server:mcp:ki-stack-mcp-runtime fehlt im generierten Formular") }
    if ($toolIds0.Count -ne (@($toolIds0 | Select-Object -Unique).Count)) { $failures.Add("${id}: doppelter Tool-Eintrag im generierten Formular") }
    $bothPasses = ($forms[0] | ConvertTo-Json -Depth 30 -Compress) -eq ($forms[1] | ConvertTo-Json -Depth 30 -Compress)
    if (-not $bothPasses) { $failures.Add("${id}: wiederholte Formularerzeugung ist nicht deterministisch") }
    if ([bool]$forms[0].meta.capabilities.memory -ne $true -or [bool]$forms[0].meta.capabilities.builtin_tools -ne $true) { $failures.Add("${id}: generiertes Formular traegt die Memory-Gates nicht") }
}

$text = Get-ChildItem -LiteralPath $PackageRoot -Recurse -File | Where-Object { $_.Extension -in '.ps1','.psm1','.cmd','.json','.md','.txt' } | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }
if (($text -join "`n") -match '(?i)sk-[a-z0-9]{20,}|C:\\Users\\[A-Za-z0-9._-]+') { $failures.Add('Secret oder persönlicher Pfad') }
$moduleText = Get-Content -LiteralPath (Join-Path $PackageRoot 'OpenWebUIAgentPack.psm1') -Raw
foreach ($contract in @('/api/v1/models','/api/v1/models/create','/api/v1/models/model/update','/api/v1/models/model/delete','/openai/config','/openai/config/update','model_ids','function_calling','/api/v1/knowledge/')) {
    if (-not $moduleText.Contains($contract)) { $failures.Add("API-Vertrag: $contract") }
}
foreach ($contract in @('ki_stack_generate_image','ki_stack_generate_video','2.0.5')) {
    if (-not $moduleText.Contains($contract)) { $failures.Add("Visual-Tool-Vertrag: $contract") }
}
# The module hardcodes agentPackVersion as a literal in New-AgentPackModelForm (it must be
# a plain literal there, not a runtime file read, so a generated form is reproducible from
# the module alone) -- this self-test is what actually catches VERSION/module drift, since
# nothing else would notice if a future bump only touched one of the two.
if (-not $moduleText.Contains("agentPackVersion = '$version'")) { $failures.Add('agentPackVersion-Literal stimmt nicht mit VERSION überein') }
# Modellauswahl (2.20 Phase 4): modellagnostisch, Betreiberwahl, Installer-Default nur als
# Fallback bei mehrdeutigem Angebot. Rein offline gegen Resolve-AgentPackBaseModel.
function New-SelfTestModel([string]$Id,[string]$OwnedBy='openai',[string]$BaseOf='') {
    $model = [pscustomobject]@{ id=$Id; object='model'; owned_by=$OwnedBy }
    if ($BaseOf) { $model | Add-Member -NotePropertyName info -NotePropertyValue ([pscustomobject]@{ base_model_id=$BaseOf }) }
    return $model
}
function Test-SelfTestThrows([scriptblock]$Block) { try { & $Block | Out-Null; return $false } catch { return $true } }
$defaultId = [string]$config.defaultBaseModelId
$noise = @((New-SelfTestModel 'arena-model' 'arena'),(New-SelfTestModel 'text-embedding-nomic-embed-text-v1.5'),(New-SelfTestModel 'ki-stack-allgemein' 'openai' 'some-base'))
foreach ($anyId in @('llama-3.3-70b-instruct','mistralai/mistral-small-3.2','vendor/model@q4_k_m','gpt-oss-20b')) {
    $offered = @($noise) + @((New-SelfTestModel $anyId),(New-SelfTestModel 'other-chat-model'))
    if ([string](Resolve-AgentPackBaseModel -OfferedModels $offered -BaseModelId $anyId).id -cne $anyId) { $failures.Add("Modellwahl: explizite ID $anyId") }
    if ([string](Resolve-AgentPackBaseModel -OfferedModels (@($noise) + @(New-SelfTestModel $anyId)) -BaseModelId '').id -cne $anyId) { $failures.Add("Modellwahl: einziges Angebot $anyId") }
}
$ambiguous = @($noise) + @((New-SelfTestModel 'model-a'),(New-SelfTestModel 'model-b'))
if (-not (Test-SelfTestThrows { Resolve-AgentPackBaseModel -OfferedModels $ambiguous -BaseModelId '' })) { $failures.Add('Modellwahl: mehrdeutig ohne ID muss abbrechen') }
if (-not (Test-SelfTestThrows { Resolve-AgentPackBaseModel -OfferedModels $ambiguous -BaseModelId '' -DefaultBaseModelId 'not-offered' })) { $failures.Add('Modellwahl: nicht angebotener Default muss abbrechen') }
if (-not (Test-SelfTestThrows { Resolve-AgentPackBaseModel -OfferedModels $noise -BaseModelId '' })) { $failures.Add('Modellwahl: kein verwendbares Modell muss abbrechen') }
if (-not (Test-SelfTestThrows { Resolve-AgentPackBaseModel -OfferedModels $ambiguous -BaseModelId 'not-offered' })) { $failures.Add('Modellwahl: nicht angebotene explizite ID muss abbrechen') }
foreach ($excluded in @('arena-model','text-embedding-nomic-embed-text-v1.5','ki-stack-allgemein')) {
    if (-not (Test-SelfTestThrows { Resolve-AgentPackBaseModel -OfferedModels $ambiguous -BaseModelId $excluded })) { $failures.Add("Modellwahl: $excluded darf kein Basismodell sein") }
}
if ([string](Resolve-AgentPackBaseModel -OfferedModels (@($ambiguous) + @(New-SelfTestModel $defaultId)) -BaseModelId '' -DefaultBaseModelId $defaultId).id -cne $defaultId) { $failures.Add('Modellwahl: Installer-Default-Fallback') }
if ([string](Resolve-AgentPackBaseModel -OfferedModels (@($ambiguous) + @(New-SelfTestModel $defaultId)) -BaseModelId 'model-b' -DefaultBaseModelId $defaultId).id -cne 'model-b') { $failures.Add('Modellwahl: Betreiberwahl muss Default schlagen') }
if ([string]::IsNullOrWhiteSpace($defaultId) -or $null -ne $config.baseModelId) { $failures.Add('Modellwahl: Config baseModelId=null/defaultBaseModelId erwartet') }
$selection = Get-AgentPackModelSelectionConfig -PackageRoot $PackageRoot
if ($selection.baseModelId -ne '' -or $selection.defaultBaseModelId -cne $defaultId) { $failures.Add('Modellwahl: Config-Auswertung') }
$selectionRoot = Join-Path ([IO.Path]::GetTempPath()) ('agentpack-modelsel-' + [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path (Join-Path $selectionRoot 'Config') -Force | Out-Null
    '{"baseModelId":"operator/any-model"}' | Set-Content -LiteralPath (Join-Path $selectionRoot 'Config/agent-pack.config.json') -Encoding utf8NoBOM
    $operatorSelection = Get-AgentPackModelSelectionConfig -PackageRoot $selectionRoot
    if ($operatorSelection.baseModelId -cne 'operator/any-model' -or $operatorSelection.defaultBaseModelId -ne '') { $failures.Add('Modellwahl: Config baseModelId als Betreiberwahl') }
} finally { Remove-Item -LiteralPath $selectionRoot -Recurse -Force -ErrorAction SilentlyContinue }
# Keine konkrete Modell-ID und kein Modellfamilien-Sonderpfad im produktiven Modulcode.
if ($moduleText -match '(?i)qwen|heretic|llama|mistral|gemma|deepseek') { $failures.Add('Modellfamilien-Literal im Modul') }
$report = [ordered]@{ version=$version; action='SelfTest'; passed=($failures.Count -eq 0); checks=40; failures=@($failures) }
$report | ConvertTo-Json -Depth 10
if ($failures.Count) { throw ('Agent-Pack-SelfTest fehlgeschlagen: ' + ($failures -join '; ')) }
