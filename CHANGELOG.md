# Changelog

## 2.20.0

- Added: `ui_execute_workflow`, a deterministic local workflow runner on the existing MCP Runtime instance. It runs several existing `ui_*` operations sequentially in one MCP call (at most one retry per step, no backoff, abort on the first failure, compact result); every step still goes through Desktop Control's own Resolve -> Validate -> Act -> Re-observe -> Verify. No second agent architecture, policy layer, server, port, or credential.
- Added: workflow-local window-context reuse inside one `ui_execute_workflow` call. Explicit request values always win; no persistent cache and no cached UIA element objects; an invalid window context gets one fresh re-resolve inside the existing retry limit.
- Added: MCP Runtime `Health` action (real MCP `initialize` + `list_tools` with expected tool-surface check) and per-call telemetry: workflow `durationMs`, `desktopControlCalls`, `desktopControlDurationMs`, `retries`, `contextHits`, `contextRefreshes`, per-step dispatcher duration; lifecycle `listenerReadyMs`, `healthCheckMs`, `startupDurationMs`, `durationMs`. Nothing is persisted; no monitoring infrastructure.
- Changed: MCP Runtime `Status` no longer performs an MCP handshake (PID, process identity, listener only); `Start` waits for the listener and runs exactly one health check instead of repeated full-health polling; `Stop` stops only the process verified by PID plus identity and needs no health check.
- Changed: provider-agnostic model selection in the Agent Pack. Order: `-BaseModelId`, then Config `baseModelId`, then the single offered usable model, then `defaultBaseModelId` if offered. Any offered model ID is accepted; arena, embedding, and workspace-profile models are never used; no model-family special paths. Heretic remains the installer/payload default but is no longer a core requirement. MCP Runtime and Desktop Control contain no model ID.
- Preserved: single MCP Runtime (`127.0.0.1:8021`), Desktop Control policy and postcondition verification, fail-closed process identity, DPAPI-protected credential, and the existing ten `ui_*` tools plus the Open Terminal tool surface.
- Fixes three MCP Runtime `SHA256SUMS.txt` entries that were hashed over LF bytes while the package files are CRLF in the working tree; the package's own fail-closed deploy check rejected an Install from such a tree.
- Bumps MCP Runtime from 0.2.0 to 0.3.0 and the OpenWebUI Agent Pack from 1.9.0 to 1.10.0 (productive feature changes). Complete Installer advances from 2.19.0 to 2.20.0. Desktop Control stays at 0.1.1 (documentation only), WinApp at 0.6.1.
- Validation: repository regression plus targeted MCP Runtime, workflow, lifecycle, and Agent Pack tests; a real local MCP Runtime lifecycle run (Install, Status, Start, Health, Stop, Start again) on a disposable target root, including the real tool surface (`ui_execute_workflow` plus the ten `ui_*` tools) and a real `ui_execute_workflow` MCP call. A real Desktop Control workflow against a live window and a live Agent Pack model-selection run were not performed in this cycle.
## 2.19.0

- Exposes Desktop Control's UIA operations as ten flat, natively-typed MCP tools (`ui_list_windows`, `ui_inspect_window`, `ui_find_element`, `ui_get_properties`, `ui_get_value`, `ui_screenshot`, `ui_wait_for`, `ui_set_value`, `ui_invoke`, `ui_focus`), registered as native FastMCP tools on the SAME MCP Runtime instance and port (`server:mcp:ki-stack-mcp-runtime`, `127.0.0.1:8021`) Open Terminal's own tools already run on -- no new MCP server, port, or credential. `scroll`/`scroll_into_view`/`send_input`/`send_keys`/raw-`winapp` remain structurally absent, not merely policy-blocked.
- Each `ui_*` tool is a thin transport straight to Desktop Control's own `Invoke-KIStackDesktopControl.ps1`, resolved only at `<TargetRoot>\tools\desktop-control\current\...` with no PATH fallback; every policy decision (Resolve -> Validate -> Act -> Re-observe -> Verify, the secret-context guard, the Target Contract) stays inside Desktop Control unchanged. A business-level result (`SecretContextBlocked`, `PostconditionNotProven`, `ResolverError`, ...) passes through unmodified; only a transport failure (dispatcher missing, invalid JSON) raises a structured MCP tool error.
- Fixes a real, previously undetected delivery gap: mcp-runtime never materialized a persistent, source-parity-checked package tree on a target the way winapp/desktop-control already do. Its generated `Start`/`Stop` scripts hard-coded a path into a transaction-scoped payload staging directory (`state\complete-installer\transactions\<TransactionId>\payload\McpRuntime\...`), and neither `Test-KIMcpRuntime` nor `Test-KICompleteMcpRuntimeCompliant` ever compared deployed content against source -- so a changed payload at an unchanged component VERSION was silently reported `SkippedAlreadyCompliant` instead of being reconciled.
- mcp-runtime now deploys a persistent package tree at `<TargetRoot>\tools\mcp-runtime\current\` (`Get-KIMcpRuntimeInstallPaths`/`Test-KIMcpRuntimeDeployed`/`Test-KIMcpRuntimeSourceParity` in `McpRuntime.psm1`, mirroring `DesktopControl.psm1`'s own functions); `Install-KIMcpRuntime` accepts an externally-owned `-BackupRoot` (the same 2.18.1 Desktop-Control BackupRoot-respect fix applied here); generated starter/stopper scripts reference the persistent package root, never the transaction staging path.
- `Test-KICompleteMcpRuntimeCompliant` gains an `-InstallerPackageRoot` parameter and a new `Test-KICompleteMcpRuntimePayloadParity` function (mirroring `Test-KICompleteDesktopControlPayloadParity`), wired into both `New-KICompletePlan` and the resume-recheck block; the Complete Installer's own `mcp-runtime` step now passes its own `TransactionBackupRoot` slice and runs Install/Upgrade/Repair+Validate via a fresh, isolated `pwsh` process, matching desktop-control's own hardening.
- Corrects `Contracts/COMPONENTS.json`'s dependency order to `python-git -> winapp -> desktop-control -> mcp-runtime` (mcp-runtime now `requires` desktop-control, transitively winapp): its own `ui_*` tools resolve Desktop Control's dispatcher path unconditionally, so a target that provisioned mcp-runtime before Desktop Control would have had that path missing at every `ui_*` call.
- Fixes a real, reproduced `FastMCPDeprecationWarning`: `mcp_launcher.py`'s `OpenAPIProvider` client construction used a plain `httpx.AsyncClient` (aliased as `httpx2`), which fastmcp `4.0.3` (the version actually resolved by the pinned `open-terminal[mcp]==0.11.34`, reproducibly verified) flags as deprecated in favor of a real `httpx2.AsyncClient` -- `httpx2` is a genuine, separate package already resolved transitively by the same pin; no new dependency, no architecture change.
- Bumps mcp-runtime from 0.1.0 to 0.2.0 and Desktop Control from 0.1.0 to 0.1.1 so an existing target actually receives these fixes through a normal Upgrade/Repair run instead of being planned as Skip on unchanged component versions. Complete Installer advances from 2.18.2 to 2.19.0. WinApp stays at 0.6.1.
- Adds dedicated regression coverage: `Test-KIStackMcpRuntimeInstall.ps1` (fresh install deploys the persistent tree; same-version/same-payload Skip; same-version/changed-payload reconciles -- the actual bug fix; missing/extra deployed file reconciles; state never treated as payload; external `-BackupRoot` respected; rollback restores the persistent tree; a failed fresh install leaves no orphaned tree; source/config VERSION mismatch fails closed; Uninstall removes the persistent tree) and `Test-KIStackMcpRuntimePayloadParity.ps1` (the real `Test-KICompleteMcpRuntimePayloadParity`, never a copy, against real `Payload/McpRuntime/*.zip` archives: identical payload/deploy compliant, a changed productive file / a missing deployed file / an extra deployed file / a VERSION mismatch each non-compliant, including the full version-gate contract). `test_ki_desktop_control_tools.py` covers the `ui_*` tool layer itself (26 tests) against the real resolved `open-terminal[mcp]==0.11.34` environment.

## 2.18.2

- Fixes a real, reproduced defect where the central `Start-KIStack.cmd`/`Stop-KIStack.cmd` deployed onto every target called the old cutover core (`modules\cutover\*-KIStack.cmd`) directly instead of `Invoke-KIStackCompleteInstaller.ps1 -Mode Start`/`-Mode Stop`; as a result MCP Runtime and Open Terminal were never started or stopped by the central starters, and the MCP health gate ahead of Open WebUI never applied there.
- Points the deployed `Lifecycle/Start-KIStack.cmd` and `Lifecycle/Stop-KIStack.cmd` templates at `installer/complete/Invoke-KIStackCompleteInstaller.ps1 -Mode Start`/`-Mode Stop`, which still run the same cutover core internally (via `Invoke-KICompleteLifecycle`) but now correctly start MCP Runtime before Open WebUI and stop it after, and start/stop Open Terminal alongside it.
- Preserves the existing `Stop-KIStack-Managed.ps1` stale-process/WSL/registry cleanup, which still runs after the central stop, unchanged.
- Fixes a real, reproduced Open Terminal defect where the tracked PID could be the `uv`/`uvx` launcher process instead of the real, long-lived listener process it hands off to (the launcher exits itself, often with exit code 0, once the tool takes over). Status and Stop now verify process identity (name -- including the embedded-Python launcher case -- plus `CommandLine` and port) against a `Get-NetTCPConnection`-based real-listener fallback whenever the tracked PID is missing, stale, or identity-mismatched; existing PID-reuse protection is preserved. Also fixes a related defect in `Wait-KIOpenTerminalHealthy`, which previously treated the launcher's own clean exit-code-0 handoff identically to a crash and failed the start too early.
- Fixes a real, reproduced ComfyUI stop-race: the generated `Stop-KIStack-ComfyUI.ps1` content now re-checks immediately before each `Stop-Process` call whether the process still exists, and treats one that has already exited on its own between enumeration and the stop call as successfully stopped rather than as an error; a genuinely unstoppable, still-running process is still reported as a real failure.
- Bumps Open Terminal from 0.1.0 to 0.1.1 and Cutover Runtime from 1.6.14 to 1.6.15 so an existing target already at those versions actually receives the two fixes above through a normal Complete Installer Upgrade/Repair run, instead of being planned as Skip on unchanged component versions -- the same changed-generated-content-with-unchanged-component-version delivery gap previously found and closed for Applications (1.4.11 to 1.4.12, below).
- Fixes a real, reproduced WSL-Keeper defect, verified live against a real Debian WSL instance: launching the keeper via a login shell (`-u root -- bash -lc "exec sleep infinity"`) let its Windows-side `wsl.exe` launcher die within about a second of starting, tearing Debian back down to Stopped shortly after `Get-KIStackStatus.ps1` had reported it Running. The keeper now launches via `wsl.exe -d Debian --exec /bin/sleep infinity` (no shell, no login session, confirmed durably stable over repeated real checks); its liveness is decided solely by a real in-Debian `pgrep -f 'sleep infinity'` check plus a `wsl --list --running` check that Debian is actually up, so a stale, missing, or reused Windows launcher PID (kept only as best-effort information, never gating the decision) can never report a real, still-running keeper as stopped. `Start-KIStack-SearXNG.ps1` now waits for real keeper confirmation before starting Linux services; `Stop-KIStack-SearXNG.ps1` kills the real in-Debian process directly and no longer risks reviving Debian via its own post-stop diagnostics; `Get-KIStackStatus.ps1`'s WSL-Keeper detection and its valkey/uwsgi/nginx checks were fixed the same way.
- Bumps Integration from 1.5.11 to 1.5.12 and Cutover Runtime further from 1.6.15 to 1.6.16 so an existing target already at those versions actually receives the WSL-Keeper fix above through a normal Upgrade/Repair run, instead of being planned as Skip on unchanged component versions -- the same delivery gap as above, confirmed empirically: a real-fixture plan against the unbumped versions showed `compliant=true`/`plannedMode=Skip` for both Integration and Cutover Runtime before this bump.
- Complete Installer advances from 2.18.1 to 2.18.2. Desktop Control stays at 0.1.0; WinApp stays at 0.6.1.
- Adds dedicated regression coverage proving the deployed central starters resolve to the correct `-Mode Start`/`-Mode Stop` invocation (including a real cmd-execution check with a space in the target path) and that the stale-process cleanup still runs after it; adds separate coverage for the Open Terminal PID/status fallback (stale PID with a valid or wrong listener, wrong process name, wrong port, wrong `CommandLine`, no listener, and launcher-vs-real-listener PID handoff), the ComfyUI stop-race, a live WSL-Keeper lifecycle regression suite (keeper start, stale PID with a real running keeper, a PID naming an unrelated real process, Debian stopped, and a clean stop) run against a real Debian WSL instance when available, and a realistic Open Terminal/Cutover Runtime and Integration/Cutover Runtime Upgrade-then-Skip delivery-plan contract against real on-disk fixtures.

## 2.18.1

- Fixes a real, reproduced 2.18.0 defect where Complete Installer step 18/18 ("KI-Stack Desktop Control") failed with "Desktop-Control-Validierung fehlgeschlagen." even though the same Install/Validate payload succeeded when run standalone.
- Runs Desktop Control Install/Upgrade/Repair and the immediately following Validate in a fresh `pwsh` process from Complete Installer, isolated from the shared orchestrator process; the JSON result contract, error handling, and exit-code behavior are unchanged, and no other component's execution path is touched.
- Adds an optional, transaction-scoped `BackupRoot` to `Install-KIDesktopControl` and `Invoke-KIStackDesktopControl.ps1`; Complete Installer now passes its own transaction backup root through, so Desktop Control backups created via Complete Installer live under that transaction instead of Desktop Control's standalone backup path. Standalone usage without `-BackupRoot` is unchanged.
- Fixes `Assert-KICompletePathAwareTransaction` so a Failed step whose `rollbackStatus` is already `Completed` no longer blocks a later Complete Installer run over its own, already-compensated backup path. Every other status keeps the existing strict BackupPath check unchanged; no other path-safety check is loosened.
- Fixes a real, reproduced defect where Open WebUI's own bundled entrypoint falls back to `Path.cwd() / '.webui_secret_key'` whenever `WEBUI_SECRET_KEY` is not already set, and none of the KI-Stack starter chain ever changed directory -- so the working directory was whatever the outermost caller happened to use (e.g. `C:\Windows\System32` for an elevated shell opened the usual Windows way), where Open WebUI then failed, without admin rights, to persist its key. The generated Open WebUI starter now sets `WEBUI_SECRET_KEY` itself from a persistent, cryptographically random key generated once and stored under `<TargetRoot>\state\openwebui\.webui_secret_key`; a pre-fix installation's legitimate key at `<TargetRoot>\.webui_secret_key` is migrated/reused if present, so existing sessions and JWTs are not invalidated, and the key is never logged.
- Bumps the Applications component from 1.4.11 to 1.4.12 so an existing target already at 1.4.11 actually receives the Open WebUI secret-key fix above through a normal Upgrade/Repair run, instead of being planned as Skip on an unchanged component version -- the generated starter content had changed but the pinned component version had not.
- Complete Installer advances from 2.18.0 to 2.18.1. Desktop Control stays at 0.1.0; WinApp stays at 0.6.1.
- Live-verified against the real affected target's actual WinApp binaries in disposable scratch directories; adds dedicated, dependency-free regression coverage for the isolated execution path, the BackupRoot contract, and the rollback-completed skip logic; adds separate regression coverage for the persistent secret-key path (System32 start, first start, repeat start, existing-key reuse, legacy-key migration) and for the Applications 1.4.11-to-1.4.12 Skip-to-Upgrade-to-Skip delivery-plan contract.

## 2.18.0

- Adds KI-Stack Desktop Control 0.1.0 as the controlled Windows UI Automation layer, using the central WinApp 0.6.1 component and semantic winapp ui operations.
- Every Desktop Control request follows Resolve -> Validate -> Act -> Re-observe -> Verify; mutating operations succeed only when an independent postcondition is proven.
- Adds explicit window, element, interactability, secret-context, audit, and evidence policies. Raw keyboard/mouse injection, arbitrary WinApp execution, and unverified backend capabilities remain blocked.
- Integrates WinApp and Desktop Control into Complete Installer reconciliation and payload-parity handling without introducing a new runtime, port, credential, or service.
- Desktop Control MCP wiring remains intentionally deferred; 2.18 ships the wrapper, policy, installer integration, and validation boundary first.
- Fixes the central Start-KIStack/Stop-KIStack lifecycle so MCP Runtime -- the primary terminal/host-control backend for MCP-enabled Open WebUI profiles since 2.15 -- starts and is proven healthy before Open WebUI, and stops after it; reuses MCP Runtime's own existing starter, stopper, and health contract, introducing no new runtime, port, credential, or service.
- Complete Installer advances from 2.17.0 to 2.18.0. The documented full empty-target Windows Greenfield reference remains 2.4.0; 2.18 does not claim a newer full Greenfield run.

## 2.17.0

- Adds native persistent Memory support by reusing Open WebUI's existing local Memory implementation; no second memory service, database, MCP runtime, port, or cloud dependency is introduced.
- Enables native Memory for `ki-stack-it-technik` and `ki-stack-allgemein`; keeps it disabled for `ki-stack-18bravo` and `ki-stack-research`.
- Documents the Open WebUI Memory gating and ownership contract; Memory remains user-scoped, cross-chat and cross-profile for the same authenticated user.
- Preserves Agent Pack Knowledge bindings, MCP bindings, Local Control behavior, and the Ballistics Pack's explicit-save semantics.
- Adds safe online Open WebUI SQLite backup through `VACUUM INTO`, with integrity verification and no raw live-database copy fallback.
- Adds controlled restore tooling with pre-restore safety backup, WAL/SHM handling, integrity validation, and post-restore health verification.
- Validated with repository regression 34/34 PASS, real Memory add/search/delete acceptance, real online database backup, and controlled restore testing against a temporary database copy.
- No production database restore was performed.

## 2.16.0

- Adds autonomous Local Control on top of the existing MCP Runtime without introducing a second runtime, new MCP tools, ports, credentials, or Windows-control service.
- Uses the existing `run_command` MCP surface, PowerShell, and KI-Stack lifecycle scripts for Windows, WSL, process, filesystem, service, registry, task, and application control.
- Adds Local Control operating principles to MCP-enabled profiles and removes unnecessary blanket confirmation for ordinary repair and system-change workflows.
- Validates structured PowerShell output through `ConvertTo-Json`.
- Fixes Ballistics Pack reconciliation so the MCP binding survives repeated reconcile runs.
- Repository regression 34/34 PASS; real-target Local Control and MCP-binding idempotency validated.

## 2.15.0

- Introduces native MCP as the default terminal and host-control path for terminal-capable Open WebUI profiles.
- Adds the isolated `mcp-runtime` 0.1.0 Complete Installer component, bound locally on `127.0.0.1:8021`.
- Registers the runtime through Open WebUI's standard MCP tool-server path and exposes twelve filesystem, process, command, and search tools.
- Migrates `ki-stack-it-technik`, `ki-stack-18bravo`, `roleplay`, and `ki-stack-allgemein` to MCP while keeping Open Terminal installed and supported as a rollback/fallback path.
- Fixes Agent Pack reconciliation so external MCP tool bindings are preserved.
- Adds Open Terminal registration-credential synchronization for stale credential cases.
- Adds a read-only LM Studio runtime-baseline check for Max Concurrent Predictions.
- Fixes Cutover Runtime compliance detection to prefer the real live marker over a frozen historical acceptance snapshot.
- Includes local credential-hygiene remediation and validated rollback paths.

## 2.14.0

- Adds Open Terminal 0.1.0 as a real, target-validated Complete Installer component.
- Integrates Open Terminal into the central Start/Stop/Status lifecycle and provides isolated install, upgrade, repair, backup, rollback, version, credential, and readiness handling.
- Uses a persistent DPAPI-protected local API key and a local OpenAPI endpoint on `127.0.0.1:8000`.
- Raises the Open WebUI reference/minimum supported version to `0.11.3` and the ComfyUI reference/minimum supported version to `v0.34.0`.
- Fixes live heartbeat streaming during UAC-elevated installer runs.
- Filters PowerShell transcript scaffolding from the live view and prevents duplicate final-result output.
- Fixes the transaction `centralStarters` field so it is always serialized as a real JSON array.
- Repository validation 33/33 PASS; PackageSelfTest 28/28 PASS; deterministic double-build and real-target Complete Installer validation completed.

## 2.13.0

- Adds automatic Release Attestation for published Complete Installer assets.
- Adds Component Isolation and an internal Component Version Registry.
- Updates Codex Local to 0.2.1 with a fully isolated `CODEX_HOME`, never reusing the shared `%USERPROFILE%\.codex`.
- Adds a secure Open WebUI credential bootstrap with one-time administrator authentication, persistent API-key support, DPAPI-backed local storage, rotation, revoke, and central credential resolution.
- Adds a real LM Studio plus Codex Local login-to-starter-to-`codex exec` end-to-end validation.
- Adds a real SearXNG-backed web-search validation for `ki-stack-research`.
- Verifies ZIP SHA256, sidecar SHA256, and SPDX SBOM root-package SHA256 as one release contract.
- Repository tests 37/37 PASS; PackageSelfTest 28/28 PASS; deterministic byte-identical double-build confirmed.

## 2.12.0

- Adds RAG document/query prefix handling for Nomic embeddings.
- Adds `source_file` and `chunk_index` metadata plus idempotent SHA256-based re-import handling.
- Adds project-scoped RAG separation and repeatable unattended import.
- Ensures the RAG embedding starter modification survives later Integration reconciliation.
- Adds the `KI-Stack Research` profile with local RAG/Knowledge, SearXNG web search, isolated Code Interpreter, dynamic Knowledge binding, and explicit terminal/extension-tool restrictions.
- Hardens Agent Pack reconciliation so unmanaged Open WebUI metadata and UI-side configuration are preserved.
- Raises the Open WebUI Greenfield reference to 0.11.1 while preserving supported newer versions.
- Confirms ComfyUI v0.34.0 as supported and preservable while retaining v0.28.0 as the Greenfield reference at that release.
- Adds deterministic Complete Installer build and explicit SBOM/release regression coverage.
- Repository tests 35/35 PASS; RAG, Agent Pack, PackageSelfTest, deterministic-build, SHA256, and SPDX-2.3 validation completed.
## 2.10.1

- Complete Installer maintenance release.
- Restored automatic SPDX 2.3 SBOM generation.
- SBOM generator is compatible with the current models/workflows manifest schema.
- No runtime component version changes.
- No product runtime logic changes.

## 2.10.0

- Adds `Update-KIStack-All.cmd`/`.ps1`, a new central update-checking and safe-update entry point for every KI-Stack-managed component.
- Separates `InstalledVersion` (real, installed state), `PinnedVersion` (currently pinned/shipped version), and `AvailableVersion` (real, read-only upstream detection) instead of a single version value; `upstreamStatus` is purely informational and never installs anything unattended -- only a genuine `InstalledVersion`/`PinnedVersion` mismatch is ever auto-executed.
- Fixes a Knowledge-rollback readback-validation gap that could silently report success despite leftover Knowledge bindings.
- ComfyUI: introduces a reference/supported-version contract (`ReferenceVersion v0.28.0`, `MinimumSupportedVersion v0.28.0`, no maximum) -- an existing, supported, newer installation (e.g. `v0.34.0`) is preserved and never automatically downgraded; a live git-based support probe replaces trusting the self-reported installation marker alone.
- ComfyUI: closes a real-target incident where a stale/incorrectly-sourced compliance probe could authorize the git-free reference-payload package to overlay `v0.28.0` content onto an existing, newer, supported checkout; adds a defense-in-depth re-check immediately before any mutating Install/Upgrade/Repair, independent of the planning-time fix.
- Complete Installer: hardens failed-transaction recovery (`Resolve-KICompleteFailedTransactionState`) so a resolved, rolled-back prior transaction no longer permanently blocks a new run once the target is confirmed consistent and compliant again; and fixes the planner so `pinned-runtime-reference`/`recovery-reference` components (Cutover Runtime, Foundation/Runtime, Python/Git, Production Recovery) correctly trigger a real Upgrade/Reconciliation pass instead of a vacuous Skip when their pin changes -- already-compliant components remain a plain Skip.
- LM Studio: the generated `Start-KIStack-LMStudio.cmd` steady-state starter now removes the competing `electron.app.LM Studio` Windows autostart entry both before and after the server start (`lms server start` itself was found to re-create it), using the same narrowly-scoped, throw-on-ambiguous contract as before -- never a blanket registry deletion, and the server remains reachable on `127.0.0.1:1234`.
- Open WebUI: introduces the same reference/supported-version contract (`ReferenceVersion 0.11.0`, `MinimumSupportedVersion 0.11.0`) -- an existing, supported, newer installation (`0.11.1`, real-target-validated) is preserved and never automatically downgraded via pip.
- Cutover Runtime bumped 1.6.10 -> 1.6.13 across the fixes above (1.6.11: LM-Studio pre-start guard; 1.6.12: LM-Studio post-start guard, first ComfyUI overlay-protection layer; 1.6.13: ComfyUI defense in depth, Open WebUI contract). Applications component 1.4.11.
- Real-target validated end to end: Complete Installer transaction `KI-COMPLETE-20260829-183643` completed; ComfyUI `v0.34.0` clean and preserved; Open WebUI `0.11.1` preserved; LM Studio reachable with the competing Run-key absent after start. See `docs/releases/complete-installer-v2.10.0.md`.

## 2.3.2

- Completes the Greenfield model contract for the embedding-only LM Studio artifact `nomic-embed-text-v1.5.Q4_K_M.gguf`.
- Reuses a valid installed Nomic file by exact size and SHA-256; otherwise the existing cache, resume, verified download, and atomic activation path applies.
- Updates Models / Workflows to 2.0.3 and keeps every other component version unchanged.
- No complete physical Greenfield installation was performed; unchanged functional validation is inherited.

## 2.3.1

- Documentation-only Stable patch over the functionally identical, TargetValidated 2.3.0 release.
- Corrects German and English installation, upgrade, lifecycle, SHA-256, model-download, cache/preload, resume, recovery, and rollback guidance.
- Corrects active component versions and removes FLUX, Krea, Pony, WAN-5B/I2V, and legacy Image Pack guidance from current documentation.
- Records that the Greenfield contract was verified with source/package checks and local fixtures, while a complete physical Greenfield installation on an empty target was not performed.
- Functional code, scripts, modules, workflows, tools, prompts, model/download contracts, and component versions remain unchanged.

## 2.3.0-rc2

- Integrated the Complete Installer, visual model/workflow payload and OpenWebUI
  Visual Pack into canonical repository source directories.
- Replaced the package-self-archiving RC1 flow with a deterministic
  source-to-release builder.
- Restricted chat selection to Heretic and the embedding role to Nomic.
- Restricted visual payload contracts to Z-Image Turbo and WAN2.2 T2V 14B with
  both LightX2V four-step LoRAs.
- Preserved the OpenWebUI persistent MP4 download attachment contract.
- Classified 2.3.0-rc1 as non-reproducible because its released package state
  had not been integrated into the canonical build sources.

## OpenWebUI Image Pack 1.10.0

- Preserves the existing FLUX2 `generate_image` method and the 1.9.2 trusted-local-origin security guard.
- Adds `generate_pony_image` with the pinned Pony SDXL workflow contract and the same persistent OpenWebUI chat attachment path.
- Adds FLUX2 and Pony regression coverage, synchronized package metadata, documentation, repository validation and SHA256 contracts.
- Records the prior practical target test of the Pony workflow and chat output without claiming a complete 1.10.0 target-system validation.

## Models / Workflows 1.4.6, Complete Installer 2.2.6 and Image Pack 1.9.2

- Adds deterministic SPDX-2.3 JSON SBOM assets for release ZIPs. They identify the ZIP by SHA256, list included components and third-party dependencies, and declare all eight model files as external, not contained dependencies with publisher, size, SHA256 and license status.
- Adds a manually dispatched GitHub attestation workflow that downloads the final published ZIP, validates its sidecar and produces both provenance and SPDX SBOM attestations for those exact bytes.
- Replaces the global Bandit B310 exclusion with a narrowly scoped ComfyUI adapter guard: only the configured local HTTP(S) origin is allowed and request paths must be relative. Image Pack 1.9.2 is the resulting security patch.

## Models / Workflows 1.4.5 and Complete Installer 2.2.5

- Pins every GitHub Action to a full commit SHA and adds required Gitleaks delta scanning, PSScriptAnalyzer, Bandit, CodeQL and model-source-contract workflows.
- Adds a one-time manually dispatched, redacted Gitleaks full-history baseline; routine checks inspect only the PR or push delta.
- Separates the seven manual external model information pages from installable payload sources. Their publisher, exact file name, size and SHA256 remain the trust anchors; the installer never downloads them. Pony remains the sole automatic external payload through Civitai model version `290640` with size and SHA256 verification.

## Models / Workflows 1.4.3 and Complete Installer 2.2.3

- Pins every GitHub Action to a full commit SHA and adds required Gitleaks delta scanning, PSScriptAnalyzer, Bandit, CodeQL and model-source-contract workflows.
- Adds a one-time manually dispatched, redacted Gitleaks full-history baseline; routine checks inspect only the PR or push delta.
- Separates the seven manual external model information pages from installable payload sources. Their publisher, exact file name, size and SHA256 remain the trust anchors; the installer never downloads them. Pony remains the sole automatic external payload through Civitai model version `290640` with size and SHA256 verification.

## Models / Workflows 1.4.2 and Complete Installer 2.2.2

- Adds the public `Start-KIStack-Model-Import.cmd` and `Import-KIStackExternalModels.ps1` entry points for one transactional import of all eight external models.
- Uses `ExternalModels` beside the extracted package by default and accepts an explicit `-SourcePath`; files are validated before a `.partial` copy is atomically moved into place.
- Returns `WaitingForUserAction` with exact filename, size, SHA256 and source path when manual models are absent, while preserving transaction resume and scoped rollback.
- Requires all eight models and all managed workflows before writing or accepting the Models / Workflows marker. Pony V6 XL retains fixed Civitai model version `290640`; no Git, commit or latest source is used.

## Models / Workflows 1.4.1 and Complete Installer 2.2.1

- Replaces personal positive defaults in the FLUX2, KREA, Pony SDXL and WAN 2.2 UI workflows with neutral landscape prompts without changing graph structure, negative prompts, models or technical parameters.
- Keeps the released FLUX2 OpenWebUI API workflow unchanged because it contains no personal default prompt.
- Marks the seven Hugging Face contracts as manual external dependencies instead of using Git commit hashes as installation sources; fixed Civitai model version `290640` remains the only automatic source among the eight optional models.
- Adds `ae.safetensors` to `externalManualDependencies`; model sizes and SHA256 contracts remain unchanged.

## Models / Workflows 1.4.0 and Complete Installer 2.2.0

- Adds the target-system-validated canonical KREA, Pony SDXL and WAN 2.2 workflows while preserving the approved FLUX2 UI and API workflows byte-for-byte.
- Pins eight external model contracts by immutable HTTPS source, file name, byte size, SHA256, license/redistribution status and relative target path.
- Reuses matching existing model files and acquires only missing external files; no model is embedded in Git or package ZIPs.
- Records 47,356,936,991 bytes of external model dependencies and explicitly keeps the Complete Installer non-offline and Git-free.
- Keeps superseded workflow duplicates, broken backups, archives and the OpenWebUI generation mapping outside the canonical workflow set.

## Persistent OpenWebUI images — Image Pack 1.9.1 and Complete Installer 2.1.3

- Registers generated PNG files through OpenWebUI's supported file store and attaches them to the assistant message with `chat:message:files`.
- Keeps the image visible and downloadable after chat reload without `/mnt/uploads`, absolute Windows paths or direct ComfyUI URLs.
- Updates only the embedded Image Pack in Complete Installer 2.1.3; Models / Workflows 1.3.8 and ComfyUI 1.2.2 remain unchanged.

## OpenWebUI Ballistics Pack 1.0.0 and Complete Installer 2.1.0

- Adds the exclusively bound OpenWebUI 0.10.2 profile `ki-stack-18bravo` (`18Bravo`) and tool `ki_stack_ballistics_calculator` for lawful sporting, hunting and engineering calculations.
- Pins `pyballistic` 2.2.0 by exact wheel name, byte size and SHA256 and uses only its pure-Python RK4 engine for G1/G7.
- Adds validated input/output/CSV/profile contracts, synthetic fixtures, explicit-save local profiles, backup and rollback without secrets or personal paths.
- Adds Ballistics Pack 1.0.0 as an optional, supported Complete Installer 2.1.0 component while preserving every 2.0.0 component and user data.

## System Cleanup Audit 1.0.0

- Adds a read-only inventory for plausible KI-Stack locations, relevant WSL distributions, tasks, firewall rules, environment variables, processes and ports.
- Protects the production root, repository, user data, models, workflows, current runtime and foreign Git worktrees through conservative classification.
- Produces a sanitized audit and SHA256-bound pending cleanup plan; Execute remains disabled until a separate explicit approval and irreversible deletion is not implemented.
- Validates classification, quarantine and rollback behavior only in isolated fixtures; no real file was moved or deleted.

## Git-free component payloads and Complete Installer 2.0.0

- Promotes ComfyUI 1.2.2 and Integration 1.5.9 with immutable file, size and SHA256 contracts and no Git dependency at package runtime.
- Migrates the healthy existing target by verified content without reinstalling models, workflows, user data or the working SearXNG runtime.
- Adds Complete Installer 2.0.0 with audit, install/reconcile, repair, validation, rollback, resume and centralized lifecycle entry points.
- Fresh installation is contract- and fixture-validated; physical validation is limited to the existing installation.

## OpenWebUI built-in Code Interpreter — Agent Pack 1.8.3

- Enables OpenWebUI's built-in Pyodide Code Interpreter with Native Function Calling for Allgemein and KI & IT-Technik; 18Bravo remains disabled.
- Keeps `knowledge=[]` and the existing single-purpose Image and Ballistics tool bindings; `execute_code` is not registered as a workspace tool.
- Complete Installer 2.1.2 applies the target-validated configuration transactionally with a private rollback backup.
- Complete Installer 2.1.2 now separates its pause-free read-only status core from the interactive desktop status starter, which remains visible until a key is pressed and reports the real exit code.
- Agent Pack and Complete Installer starters now enforce PowerShell 7 end-to-end, reject Windows PowerShell 5.1 before API work, and preserve exit codes without exposing SecureString API credentials.

## OpenWebUI direct image generation — Agent Pack 1.8.2 and Image Pack 1.9.0

- Adds exactly one managed OpenWebUI tool, `ki-stack-generate-image`, backed by the existing FLUX2 Klein 9B ComfyUI workflow.
- Supports prompt, `1:1`, `16:9` and `9:16` output plus an optional seed without downloading models or enabling optional KREA/Pony profiles.
- Updates both managed Agent Pack profiles to preserve only the registered KI-Stack Image Pack tool binding and remain unbound when the extension is absent.
- Provides deterministic package builders, SelfTest, DryRun, targeted backup, rollback and target validation sources.
- Target-system validation passed with real 512 x 512 and 768 x 432 PNG renders, non-image routing, invalid-ratio rejection, rollback, final reinstall and API readback.

## SearXNG runtime repair — Integration 1.5.8, Recovery r7, Target Acceptance 1.0.10, Agent Pack 1.8.1

- Repairs cold starts by using the installed Debian standard chain `valkey-server`, `uwsgi` and `nginx`; no nonexistent product-specific systemd unit is assumed.
- Replaces blind keeper PID trust with CIM identity checks and the stable `wsl.exe --exec sleep infinity` invocation.
- Prevents a parallel SearXNG installation when a standard configuration exists, and requires HTML plus nonempty JSON-search evidence.
- Validates cold start, stale-PID recovery, idempotent restart, partial uWSGI repair, controlled stop/start and all four production endpoints.
- Promotes Production Recovery `1.7.0-r7` to `TargetSystemAccepted` through Target Acceptance `1.0.10` against the final recovery artifact.
- Validates OpenWebUI Agent Pack `1.8.1` with Integration 1.5.8, duplicate-free profile readback, a technical chat and a real SearXNG-backed web-search chat.
- Supersedes the SearXNG runtime-evidence claims of r6/Target Acceptance 1.0.9 and Agent Pack 1.8.0 without deleting their historical release records.

## OpenWebUI Agent Pack 1.8.0 — stable and target-system validated

- Adds canonical definitions for exactly `KI & IT-Technik` and `Allgemein` with stable technical IDs.
- Uses the supported OpenWebUI 0.10.2 model create, update, readback and delete APIs with runtime-only Bearer authentication.
- Provides SelfTest, DryRun, idempotent install, affected-object backup, validation and rollback.
- Keeps model binding configurable and leaves knowledge bases, tools, skills, functions and other user content unchanged.
- Documents global SearXNG configuration as the web-search runtime dependency because 0.10.2 has no model-profile web-search field.
- Confirms idempotent Execute, affected-object backup and rollback, API readback, isolated resource scope and real chats including SearXNG-backed web search.

## Production Target Acceptance 1.0.9 — target-system validated

- Promoted Production Recovery `1.7.0-r6` to `TargetSystemAccepted` using the final deterministic recovery artifact.
- Reused the existing acceptance logic with the r6 artifact contract and Target Acceptance package `1.0.9`.
- Replaced personal LM Studio paths with portable runtime resolution and hardened controlled ComfyUI stop against process-exit races.
- Confirmed idempotence, drift repair with backup, controlled stop/start and SearXNG, Open WebUI 0.10.2, LM Studio and ComfyUI endpoints.
- Retained Production Recovery `1.7.0-r5` as the published and accepted predecessor.

## Production Target Acceptance 1.0.8 — target-system validated

- Recorded `TARGET_SYSTEM_ACCEPTANCE_PASSED` from the sanitized target-system report.
- Published complete reusable source trees for Validation Gate 1.0.2, Target Acceptance 1.0.8 and Production Recovery 1.7.0-r5.
- Kept Recovery, Target Acceptance and Runtime Core ZIP binaries as release assets referenced by SHA-256 artifact contracts.
- Repaired two operational-overlay drift files and validated the remaining 30 files unchanged.
- Completed controlled stop/start and endpoint acceptance for SearXNG, Open WebUI, LM Studio and ComfyUI.
- Kept the accepted runtime version at Cutover 1.6.3; Production Recovery 1.7.0-r5 is not a runtime-version increment.

## Integration 1.5.7 — stable

- Promotes the unchanged integration implementation using Production Target Acceptance 1.0.8 as the target-system evidence.
- Keeps result/exitcode visible until one key is pressed.
- Restricts lifecycle checks to the exact `:Finish` label block.
- Prevents helper-function `exit /b 0` returns from causing false failures.

## Integration 1.5.6-rc1 — acknowledged result and release publisher repair

- Restores keypress-to-close behavior for successful and failed CMD runs.
- Replaces stale hard-coded release assets with the current bundle manifest.
- Validates every release asset before GitHub CLI invocation.

## Integration 1.5.5-rc1 — regression-hardened release candidate

- Fixes NUL-character removal from WSL distribution output.
- Adds a mandatory historical regression gate before every action.
- Preserves target-only GitHub snapshot architecture.

## Integration 1.5.4-rc1 — regression-hardened release candidate

- Fixes NUL-character removal from WSL distribution output.
- Adds a mandatory historical regression gate before every action.
- Preserves target-only GitHub snapshot architecture.

## Integration 1.5.3-rc1 — regression-hardened release candidate

- Fixes NUL-character removal from WSL distribution output.
- Adds a mandatory historical regression gate before every action.
- Preserves target-only GitHub snapshot architecture.

## Integration 1.5.2-rc1 — release candidate

- Returns an explicit four-endpoint Dry-Run contract.
- Validates SearXNG, Open WebUI, LM Studio and ComfyUI as named endpoints.
- Corrects Integration early-start emergency-log identity.
- Restores the explicit StrictMode-safe embedded GitHub wrapper exit code.

## Integration v1.5.1-rc1

- Correct Integration starter package validation and inherited launcher identities.

# KI-Stack Changelog

## Integration v1.5.1-rc1

- Enables WSL2/Debian and SearXNG as the seventh transacted Execute module.
- Adopts healthy existing SearXNG JSON endpoints and installs a pinned official fallback only when needed.
- Adds Open WebUI SearXNG environment integration, WSL keeper, health checks, and non-destructive rollback.

## Applications v1.4.10 — stable

- Promotes the unchanged LM Studio and Open WebUI 0.10.2 implementation using Production Target Acceptance 1.0.8 as the target-system evidence.
- Makes Git author publisher-contract checks StrictMode-safe by using non-expandable source literals.
- Prevents validator-side evaluation of `$GitAuthorName`, `$GitAuthorEmail`, and `$workPath`.
- Keeps repository-local Git identity validation and target-only snapshot publication.

## Applications v1.4.9-rc1

- Sets repository-local Git author name and email in the temporary clone.
- Validates both identity values before commit and annotated tag creation.
- Leaves global Git configuration unchanged.
- Resumes from all recognized previous tree stages.

## Applications v1.4.8-rc1

- Removes historical snapshot files from GitHub update bundles.
- Recognizes previous repository stages by Git tree hash only.
- Bundles and validates only the current target snapshot and current release assets.
- Propagates bundle validation failures through PowerShell and CMD exit codes.


- Fixes version validation and GitHub wrapper exit-code handling.

## Applications 1.4.6-rc1 — release candidate

- Fixes immutable historical snapshot handling in the GitHub update bundle.

## Applications 1.4.5-rc1 — release candidate

- Restores persistent CMD diagnostics by returning from the bootstrap with `exit /b`.
- Adds a complete start-chain regression across all three entry starters.

## Applications 1.4.5-rc1 — release candidate

- Repairs mixed 1.4.1/1.4.2 active version metadata.
- Aligns SelfTest contracts with the actual Python resolver implementation.
- Adds a stale active-version regression gate.

## Applications 1.4.3-rc1 — release candidate

- Repairs mixed 1.4.1/1.4.2 active version metadata.
- Aligns SelfTest contracts with the actual Python resolver implementation.
- Adds a stale active-version regression gate.

## Applications 1.4.2-rc1 — release candidate

- Fixes incomplete Applications Dry-Run transaction fixture.
- Corrects stale reference version assertions.
- Aligns Python resolution regression with the actual implementation.
- Repairs the embedded GitHub updater version/root mismatch.

## Applications 1.4.1-rc1 — release candidate

- Fixes optional Windows uninstall-registry properties under PowerShell StrictMode.
- Resolves and validates Python 3.11/3.12 explicitly.
- Prints the exact failed module and error for kernel exit code 30.
- Adds transaction-local Applications diagnostics.

## Applications 1.4.0-rc1 — release candidate

- Adds non-destructive LM Studio installation and validation.
- Pins Open WebUI to 0.10.2 in an isolated venv.
- Adds local start/stop scripts and transaction-aware rollback.
- Embeds GitHub update v0.3.0.

## Models / Workflows 1.3.7 — stable

- Promotes the target-system accepted FLUX2 model and workflow set to the required release profile.
- Classifies KREA and Pony as optional add-on profiles whose absent models do not block release validation.
- Corrects GitHub bundle snapshot classification.
- Keeps known failed historical snapshots as resume-only states.
- Embeds GitHub update v0.2.7.
- Runtime logic remains functionally unchanged from v1.3.6.

# Changelog



## Models / Workflows 1.3.6-rc1 — release candidate

- Replaces protected `$input` stream assignment with `$responseStream`.
- Updates the model-manifest regression contract to schema 1.1.
- Embeds GitHub update v0.2.6.

## Models / Workflows 1.3.5-rc1 — release candidate

- Removes UTF-8 BOM from every CMD starter and enforces CRLF.
- Fixes the invalid trailing comma in the starter required-path array.
- Runs native PowerShell parsing before importing the starter module.
- Adds end-to-end path checks for simple, double-nested and space-containing package paths.
- Includes the matching GitHub update directly in the delivered execute package.



## Models / Workflows 1.3.4-rc1 — release candidate

- Removes the external Preflight ZIP dependency by embedding a continuation input.
- Keeps explicit Preflight paths as an override.
- Includes the matching GitHub repository update in the delivered package.
- Retains native PowerShell AST, rollback, source-integrity and historical regression gates.


## Models / Workflows 1.3.3-rc1 — release candidate

- Corrects the Integration Dry-Run expectation from five modules to four integration endpoints.
- Derives expected endpoint count from the actual integration contract.
- Adds a permanent regression for the four endpoints SearXNG, Open WebUI, LM Studio and ComfyUI.
- Retains all historical starter, StrictMode, AST, rollback and source-integrity checks.

## ComfyUI 1.2.1 — stable

- Target-system validation completed successfully.
- Corrected the self-test source-literal interpolation regression.
- Retains pinned ComfyUI v0.28.0, CUDA 13.0 and RTX 5090 validation.
- Supersedes the v1.2.0 release candidate.

## ComfyUI 1.2.0-rc1 — release candidate

- Added complete ComfyUI module.
- Pinned the configured ComfyUI repository reference.
- Added isolated virtual environment and managed runtime starters.
- Added NVIDIA CUDA/PyTorch and device validation.
- Added centralized model, input, output and user paths.
- Added ComfyUI-specific rollback handling and regression checks.

## PythonGit 1.1.5 — stable

- Target-system validated Python/Git reference package.
- Full regression matrix through v1.1.5.

## Foundation / Runtime 1.0.9 — stable reference

- Frozen predecessor reference.

## 1.6.1

- Added final cutover, health and acceptance reporting.

## 1.6.2

- Fixed final validation and Cutover diagnostic regression contracts.

## 1.6.3

- Fixed GitHub repository validator manifest schema compatibility under StrictMode.
# Complete Installer 2.1.2 operations preparation

- Prepares a manual-start-only operating contract without changing Applications, Agent Pack, Image Pack, Ballistics Pack, Models / Workflows or ComfyUI content.
- Removes only positively identified KI-Stack autostarts, disables Debian `valkey-server`, `uwsgi` and `nginx` boot enablement while preserving central manual start, and creates managed Start, Stop and Status desktop shortcuts.
- Adds transaction-bound backup, readback and operations rollback. Final status is `TargetValidated` after the controlled cold-reboot acceptance.
- Removes the former OpenWebUI knowledge experiment as a dependency: all three managed profiles use `knowledge=[]`; no KI-Stack collection, imported file or RAG binding remains.

# Models / Workflows 1.3.8 and Complete Installer 2.1.1

- Replaces the incomplete synthetic FLUX2 UI graph with the ComfyUI-saved, target-system-accepted `KI-Stack-FLUX2-Text-to-Image-v1.3.8.json` workflow.
- Fixes `No link found in parent graph for id [11] slot [0] clip`; the complete graph has 6 nodes, 5 links, one sampling path, PreviewImage and SaveImage and passed manual user acceptance.
- Keeps the OpenWebUI API workflow byte-identical and documents the FP8 diffusion model, FP8-mixed Qwen encoder, FLUX2 VAE, Euler sampler, Flux2Scheduler and Guidance 1 contract.
- Defers KREA, Pony and ControlNet without placeholder workflows or automatic optional-model downloads.
- Complete Installer 2.1.1 upgrades only Models / Workflows 1.3.7 to 1.3.8 and preserves every other component and user-owned path.
