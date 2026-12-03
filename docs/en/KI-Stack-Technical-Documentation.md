# KI-Stack 2.20.0 technical documentation

KI-Stack is a transactional Windows local-AI stack. Complete Installer `2.20.0` is the current published GitHub Release.

The validation record must be read by scope rather than as one interchangeable claim: the last complete physical Greenfield installation on an empty Windows target was performed and verified with 2.4.0; Complete Installer 2.10.0 remains the documented whole-stack regression plus real-target reference run; later releases added additional real-target, component, upgrade/reconcile, security, and package-validation evidence without claiming a newer full empty-target Windows Greenfield run.

The current 2.18 architecture includes the MCP Runtime introduced in 2.15 as the primary terminal/host-control path for MCP-enabled profiles, autonomous Local Control on that existing runtime from 2.16, and Open WebUI native persistent Memory plus database backup/restore protection from 2.17. Open Terminal remains installed and supported as an explicit fallback/rollback path. 2.18 adds, on top of that, the centrally managed Windows UI Automation base WinApp `0.6.1` and the controlled semantic UIA layer Desktop Control (now `0.1.1`). 2.19 exposes Desktop Control as ten `ui_*` tools on the same MCP Runtime; 2.20 adds the deterministic `ui_execute_workflow` runner, the MCP Runtime Status/Health split, and provider-agnostic model selection -- without a second agent architecture, policy layer, or runtime.

## Active components

| Component | Version |
|---|---:|
| Foundation / Runtime | 1.0.9 |
| Python / Git | 1.1.5 |
| ComfyUI | 1.2.4 |
| Models / Workflows | 2.0.3 |
| Applications | 1.4.12 |
| Integration | 1.5.12 |
| Cutover Runtime | 1.6.16 |
| Codex Local | 0.2.1 |
| RAG | 0.4.0 |
| MCP Runtime | 0.3.0 |
| Open Terminal | 0.1.1 |
| WinApp | 0.6.1 |
| Desktop Control | 0.1.1 |
| Production Recovery | 1.7.0-r7 |
| Validation Gate | 1.0.3 |
| Target Acceptance | 1.0.10 |
| OpenWebUI Visual Pack | 2.0.5 |
| OpenWebUI Agent Pack | 1.10.0 |
| Complete Installer | 2.20.0 |

ComfyUI's reference and minimum supported version for reproducible Greenfield installs and reconciliation is `v0.34.0`; an existing, supported newer installation is preserved and never auto-downgraded. Open WebUI's `ReferenceVersion` is `0.11.4` and `MinimumSupportedVersion` is `0.11.3` -- any installed version from `0.11.3` up is supported, and an existing, supported newer installation is preserved the same way, never auto-downgraded to the exact reference.

OpenWebUI Agent Pack `1.10.0` manages `ki-stack-it-technik`, `ki-stack-allgemein`, and `ki-stack-research`. MCP-enabled production profiles use MCP Runtime where terminal/host control is permitted. `ki-stack-research` deliberately has no MCP terminal binding and combines dynamically-bound local RAG Knowledge, SearXNG web search, and isolated Pyodide Code Interpreter. Native Open WebUI Memory is enabled for `ki-stack-it-technik` and `ki-stack-allgemein`, disabled for `ki-stack-research`; the Ballistics Pack keeps Memory disabled for `ki-stack-18bravo`. Reconcile preserves permitted live/UI metadata and KI-Stack MCP bindings rather than silently removing them. RAG `0.4.0` provides global and isolated project-scoped Knowledge collections.

Heretic is the installer-provisioned default chat LLM, not a requirement. Nomic is embedding-only. Z-Image uses only `Qwen3-4b-Z-Image-Engineer-V4-Q8_0.gguf`. Visual execution is limited to Z-Image Turbo and WAN2.2 T2V 14B with the high/low LightX2V four-step LoRAs.

### Model selection (provider-agnostic)

- The stack is model-agnostic: the operator chooses provider and chat model. Neither Heretic nor any other specific model (for example a Qwen3.8-27B) is mandatory, and no code path branches on a model family.
- Provider contract: an OpenAI-compatible chat API. The default provider is LM Studio at `http://127.0.0.1:1234/v1`; any local provider is interchangeable as long as it serves the same API contract and Open WebUI offers its models.
- Model selection contract (Agent Pack): `-BaseModelId` runtime parameter, else `baseModelId` in `Config/agent-pack.config.json` (default `null`), else the single offered usable model, else `defaultBaseModelId` (the installer default) if it is offered. Any syntactically valid offered ID is accepted; arena, embedding, and workspace-profile models are never used. Without an unambiguous result the run aborts and lists the offered IDs. All three agent profiles inherit the chosen model.
- Native tool calling (`function_calling = native`) is required for MCP Runtime, Desktop Control, Visual Pack, and the research tools; a model without it can still chat but cannot use those features.
- Changing the model needs no MCP Runtime or Desktop Control rebuild: MCP Runtime contains no model ID. Only the Agent Pack is re-run with the new base model (after allowing the new model on the LM Studio connection in Open WebUI, because the pack restricts that connection to the selected model).
- Module-specific model settings remain module-owned and configurable, for example Codex Local's `chatModel` in `codex-local.config.json`.


## Model acquisition

The central versioned manifest contains revision-pinned sources, filenames, sizes, and SHA-256 values. A valid installed target is reused first, followed by an optional verified cache/preload. Missing files are downloaded automatically into transaction state, with Range resume where supported. Atomic activation occurs only after full size and SHA-256 verification. Network failure remains resumable; incorrect size or hash fails the component.

No model weights are embedded in Git or the Complete Installer ZIP. Preloads are optional and are not an installation prerequisite.


## SearXNG, nginx, and Valkey

SearXNG's local search endpoint runs under `uwsgi` behind an `nginx` reverse proxy at `/searxng`, backed by `valkey-server` for the local rate-limiter/session store. Two independent installation paths exist for this service:

- The Cutover Runtime component can install a dedicated `ki-stack-searxng.service` systemd unit.
- The Integration component can install the generic `uwsgi.service` unit (the Debian package's own `apps-enabled` mechanism).

Both are treated as equally valid signals of an already-serving SearXNG instance. Before either path performs a fresh install, it probes the local backend directly; if a healthy instance already answers, that instance is adopted and no second, port-conflicting installation is started.


## LM Studio and Codex Local

LM Studio is installed through `winget`; its local API server is not started as part of that install. The managed starter `Start-KIStack-LMStudio.cmd` (generated under `C:\KI-Stack\modules\applications`) resolves LM Studio's `lms` CLI — either already on `PATH`/under `%USERPROFILE%\.lmstudio\bin`, or, on a first-ever run, by launching the GUI once and waiting (with a bounded timeout) for `lms` to be published there after LM Studio's own first-run setup — and then starts the local API server, confirming it answers at `http://127.0.0.1:1234/v1/models` before returning.

Codex Local depends on that same endpoint. The Complete Installer invokes the LM Studio starter immediately before configuring the Codex Local profile so the endpoint is live by the time Codex Local needs it; if it is still unreachable after the bounded wait, the step fails with a clear error rather than silently continuing.


## MCP Runtime and Local Control

MCP Runtime (introduced with KI-Stack 2.15, now `0.3.0`) is a self-contained Complete Installer component and the primary terminal/host-control backend for MCP-enabled Open WebUI profiles. It runs locally on `127.0.0.1:8021` through Open WebUI's standard MCP tool-server mechanism and exposes twelve validated tools for command execution, process control, filesystem operations, search, and file display.

KI-Stack 2.16 adds Local Control on top of that same runtime. It deliberately introduces no second Windows-control runtime, no additional port, and no additional credential. Windows, WSL, process, filesystem, service, registry, task, and application control uses the existing MCP surface, especially `run_command`, PowerShell, and the existing KI-Stack lifecycle scripts.

KI-Stack 2.18 additionally integrates MCP Runtime fully into the central Start/Stop lifecycle: the central stack start starts MCP Runtime through its own starter and proves it healthy through the existing MCP health contract before Open WebUI starts; if Start or Health fails, Open WebUI is not started. The central stop stops Open WebUI first, MCP Runtime last -- through the same existing stopper, idempotent when already stopped. MCP Runtime continues to appear in the central Health/Status report (process identity plus endpoint reachability).

KI-Stack 2.20 keeps that single runtime and changes only its lifecycle and tool surface: `Status` checks PID, process identity, and listener without an MCP handshake; `Health` performs a real MCP `initialize` plus `list_tools` and compares the expected tool surface; `Start` starts the process, waits for the listener, and runs exactly one health check (no repeated full-health polling); `Stop` stops only the exact process verified by PID plus identity and needs no health check. Lifecycle results carry `listenerReadyMs`, `healthCheckMs`, `startupDurationMs`, and `durationMs`. The new MCP tool `ui_execute_workflow` runs several existing `ui_*` operations sequentially in one call: at most one retry per step, no backoff, abort on the first failure; a window context resolved in the workflow is reused for later steps (explicit request values always win, no persistent cache, no cached UIA element objects) and is re-resolved once, inside the same retry limit, when it becomes invalid. Results carry `durationMs`, `desktopControlCalls`, `desktopControlDurationMs`, `retries`, `contextHits`, `contextRefreshes`, and per-step dispatcher duration. There is no persistent monitoring infrastructure.


## Desktop Control and WinApp

WinApp `0.6.1` is the centrally managed Windows UI Automation base. Desktop Control `0.1.1` wraps that base as a controlled semantic UIA layer on top of it.

Every Desktop Control request follows the fixed sequence Resolve -> Validate -> Act -> Re-observe -> Verify. The target is resolved unambiguously before any action (exactly one window, exactly one element); policy, interactability, and secret-context checks run before that. A mutating operation counts as successful only when an independent postcondition is confirmed -- a CLI exit code alone is not sufficient.

Raw keyboard/mouse injection, arbitrary or unencapsulated WinApp execution, and unverified backend capabilities are not released.

The Complete Installer integrates WinApp and Desktop Control into reconciliation and payload parity. It introduces no new service, no new port, no new credential, and no new Windows-control service instance. Desktop Control MCP wiring was activated in 2.19 through MCP Runtime's `ui_*` tools; Desktop Control itself is unchanged in 2.20.

## Native Memory

KI-Stack 2.17 uses Open WebUI's native local Memory implementation instead of introducing a KI-Stack-specific memory service or separate vector/database backend.

Profile policy:

- Memory enabled: `ki-stack-it-technik`, `ki-stack-allgemein`
- Memory disabled: `ki-stack-18bravo`, `ki-stack-research`
- `roleplay`: outside the managed Memory policy

Memory is stored in Open WebUI's `webui.db`, is user-scoped, and can be reused across chats and profiles for the same authenticated user. Chat/request activation still depends on `features.memory=true`; Open WebUI 0.11.3 does not expose a persisted server-side default for that request flag.

2.17 also adds online SQLite database backup using `VACUUM INTO`, mandatory integrity validation, and controlled restore tooling with pre-restore safety backup, WAL/SHM handling, and post-restore health verification. A real online production backup was performed. Restore acceptance was performed against a controlled temporary database copy; no production database restore was performed.


## Open Terminal

Open Terminal `0.1.1` remains a self-contained, fully supported Complete Installer component. Since 2.15 it is no longer the default terminal/host-control integration for production MCP-enabled profiles; MCP Runtime is the primary path.

Open Terminal remains available as an explicit fallback and rollback path at `http://127.0.0.1:8000`. It uses the managed Python/uv runtime, its own persistent DPAPI-protected API key, bounded readiness checks, process-identity verification, and the central KI-Stack Start/Stop/Status lifecycle.

Using this fallback through Open WebUI's legacy OpenAPI tool-server path still requires a separate explicit registration. Normal MCP-based KI-Stack operation does not depend on that registration.

## Transactions and OpenWebUI

Installation and upgrade use component planning, scoped backups, journalled state, real-version readback, resume, recovery, and rollback. A component is recorded as completed only after successful deployment and readback. Rollback affects only the active transaction. A first-time WSL2 activation can require a Windows restart; the installer stops with exit code `31`, which is resumable and does not trigger rollback.

Administrative Open WebUI automation uses the centralized KI-Stack credential bootstrap. `Initialize-KIStackOpenWebUICredential.ps1` performs the one-time administrator sign-in, enables API-key support where required, mints and validates a persistent per-user API key, and stores it only DPAPI-encrypted under the KI-Stack state directory. Subsequent installer, Agent Pack, RAG, Knowledge, and Code Interpreter operations resolve that same credential without extracting secrets from Open WebUI's database and without persisting plaintext credentials.

A valid stored credential is reused automatically. Rotation validates the replacement before superseding the previous working credential; revoke removes only the KI-Stack-owned credential. If no usable credential exists, API-dependent work is reported as controlled Pending/Blocked rather than proceeding unauthenticated.

MP4 output remains exactly one persistent file attachment through the native `files` event and `/api/v1/files/{id}/content`.


## Validation scope

Validation evidence is intentionally scoped by what was actually exercised:

- **2.4.0**: last complete, physical Greenfield installation on an empty Windows target, including WSL2/Debian foundation setup, ComfyUI, LM Studio with managed local-server startup, SearXNG, Codex Local, and RAG.
- **2.10.0**: documented whole-stack regression plus real-target run on an existing system. The Complete Installer/Cutover Runtime transaction completed successfully, supported ComfyUI and Open WebUI installations were preserved, and LM Studio remained reachable after the transaction. See `docs/releases/complete-installer-v2.10.0.md`.
- **2.13.0**: deterministic source/package validation plus additional real-target proofs: OpenWebUI credential bootstrap, Codex Local `0.2.1` with isolated `CODEX_HOME` and a real login -> starter -> `codex exec` flow, and a real SearXNG-backed web-search tool-calling proof for `ki-stack-research`.
- **2.14.0**: real Complete Installer execution against an existing target with Open Terminal installed for real, visible elevated-run heartbeat, and a subsequent `SkippedAlreadyCompliant` result; deterministic build and PackageSelfTest were also confirmed.
- **2.15.0**: MCP Foundation validated on the real target, including production-profile MCP bindings, real MCP tool calls, rollback/fallback behavior, credential synchronization, and corrected Cutover Runtime compliance detection.
- **2.16.0**: real-target Local Control validation using the existing MCP Runtime, including filesystem, process, working-directory, Windows-query, application-control, and Ballistics MCP-binding preservation behavior.
- **2.17.0**: real native Memory add/search/delete acceptance, Agent Pack Memory/profile policy validation, real online `webui.db` backup while Open WebUI remained healthy, and controlled restore acceptance against a temporary database copy. Repository regression was 34/34 PASS.
- **2.18.0**: real Desktop Control end-to-end validation for `list_windows`, `inspect_window`, `find_element`, `get_properties`, `get_value`, `wait_for`, `set_value` (including an independent readback), `invoke` (including a fresh tree re-observation), and `focus` (including a focus readback), plus reconcile, repair, idempotency, and payload-parity evidence. No broad MCP integration claim.
- **2.18.1**: hotfix. The Complete Installer own central desktop-control reconcile step previously ran in the same long-lived orchestrator process as every other component; on the real target, the Validate phase immediately following Install failed there even though both actions each passed for real when run individually, each in its own fresh process. Install/Upgrade/Repair and the following Validate now each run in a fresh `pwsh` process; Desktop Control additionally accepts an optional, transaction-scoped backup root, and a Failed step whose own rollback already completed no longer blocks a later run over its own, by then irrelevant, backup path. Verified live against the real affected target (a real `winapp.exe`); no new feature scope, no new Greenfield claim. Also fixes a real, reproduced defect where Open WebUI's own `Path.cwd()`-based fallback for `WEBUI_SECRET_KEY` picked up whatever working directory the outermost starter chain happened to run from (e.g. `C:\Windows\System32` for an elevated shell opened the usual Windows way) and then failed, without admin rights, to persist its key there; the generated Open WebUI starter now sets `WEBUI_SECRET_KEY` itself from a persistent, cryptographically random key stored once under `<TargetRoot>\state\openwebui\.webui_secret_key`, migrating a pre-fix installation's legitimate key at `<TargetRoot>\.webui_secret_key` if present so existing sessions are not invalidated. Applications advances from 1.4.11 to 1.4.12 so an existing target actually receives this generated-starter fix through a normal Upgrade/Repair run instead of being planned as Skip on an unchanged component version.
- **2.18.2**: hotfix. The central `Start-KIStack.cmd`/`Stop-KIStack.cmd` deployed onto every target previously called the old cutover core (`modules\cutover\*-KIStack.cmd`) directly, never reaching `-Mode Start`/`-Mode Stop` (`Invoke-KICompleteLifecycle`) -- MCP Runtime and Open Terminal were therefore never started or stopped by the central starters, and the MCP health gate ahead of Open WebUI never applied there. The deployed lifecycle templates now call `installer\complete\Invoke-KIStackCompleteInstaller.ps1 -Mode Start`/`-Mode Stop`, which still run the same cutover core internally but now correctly wrapped with MCP Runtime and Open Terminal; the existing stale-process/WSL/registry stop cleanup is preserved unchanged. Also fixes a real, reproduced Open Terminal defect where the tracked PID could be the `uv`/`uvx` launcher process rather than the real listener it hands off to (the launcher exits itself, often with exit code 0, once the tool takes over); Status/Stop now verify process identity (name, `CommandLine`, port) against a `Get-NetTCPConnection`-based real-listener fallback whenever the tracked PID is missing, stale, or mismatched, PID-reuse protection is preserved, and a related `Wait-KIOpenTerminalHealthy` defect that mistook the launcher's clean exit-code-0 handoff for a crash is fixed too. Also fixes a real, reproduced ComfyUI stop-race by re-checking process existence immediately before each `Stop-Process` call, treating a process that already exited on its own as successfully stopped rather than an error, while still reporting genuine stop failures. Open Terminal advances from 0.1.0 to 0.1.1 and Cutover Runtime from 1.6.14 to 1.6.15 so an existing target actually receives these two fixes through a normal Upgrade/Repair run instead of being planned as Skip on unchanged component versions -- the same delivery gap previously closed for Applications in 2.18.1. Also fixes a real, reproduced WSL-Keeper defect, verified live against a real Debian WSL instance: launching the keeper via a login shell (`-u root -- bash -lc "exec sleep infinity"`) let its Windows-side wsl.exe launcher die within about a second, tearing Debian back down to Stopped shortly after it had been reported Running. The keeper now launches via `wsl.exe -d Debian --exec /bin/sleep infinity` (no shell, no login session); its liveness is decided solely by a real in-Debian `pgrep -f 'sleep infinity'` check, so a stale or missing Windows launcher PID (kept only as best-effort information) can never report a real, still-running keeper as stopped, and `Get-KIStackStatus.ps1`'s WSL-Keeper detection was fixed the same way. Integration advances from 1.5.11 to 1.5.12 and Cutover Runtime further from 1.6.15 to 1.6.16 so an existing target actually receives this fix -- the identical delivery gap as above, since the fix lives in generated content the reconcile/plan logic only redelivers when the pinned component version itself changes. No new feature scope, no new Greenfield claim.

- **2.19.0**: Desktop Control's UIA operations are now reachable as ten flat, natively-typed MCP tools (`ui_list_windows`, `ui_inspect_window`, `ui_find_element`, `ui_get_properties`, `ui_get_value`, `ui_screenshot`, `ui_wait_for`, `ui_set_value`, `ui_invoke`, `ui_focus`) registered on the SAME MCP Runtime FastMCP instance and port (`server:mcp:ki-stack-mcp-runtime`, `127.0.0.1:8021`) Open Terminal's own tools already run on -- no new MCP server, port, or credential; `scroll`/`send_input`/raw-winapp remain structurally absent, not merely policy-blocked. Each tool is a thin transport straight to Desktop Control's own dispatcher, resolved only at `<TargetRoot>\tools\desktop-control\current\Invoke-KIStackDesktopControl.ps1`, no PATH fallback; a business-level Desktop Control result (`SecretContextBlocked`, `PostconditionNotProven`, ...) passes through unchanged, only a transport failure raises an MCP tool error. This closed the "Desktop Control MCP wiring" open item above. Also fixes a real, previously-undetected delivery gap: mcp-runtime never materialized a persistent package tree on a target the way winapp/desktop-control already do -- its own `Start`/`Stop` scripts hard-coded a path into a transaction-scoped payload staging directory, and neither `Test-KIMcpRuntime` nor `Test-KICompleteMcpRuntimeCompliant` ever compared deployed content against source, so a changed payload at an unchanged component VERSION was silently reported `SkippedAlreadyCompliant` instead of being reconciled. mcp-runtime now deploys a persistent, source-parity-checked package tree at `<TargetRoot>\tools\mcp-runtime\current\` (mirroring winapp's/desktop-control's own shape), accepts an externally-owned `-BackupRoot` (the same 2.18.1 Desktop-Control BackupRoot-respect fix applied here), and the Complete Installer's own `mcp-runtime` step now runs Install/Upgrade/Repair+Validate via a fresh, isolated `pwsh` process, matching desktop-control's own hardening. `Contracts/COMPONENTS.json`'s dependency order is corrected to `python-git -> winapp -> desktop-control -> mcp-runtime` (mcp-runtime now `requires` desktop-control, transitively winapp), since its own `ui_*` tools resolve Desktop Control's dispatcher path unconditionally. mcp-runtime advances from 0.1.0 to 0.2.0 and Desktop Control from 0.1.0 to 0.1.1 so an existing target actually receives these fixes through a normal Upgrade/Repair run instead of being planned as Skip on unchanged component versions. Also fixes a real, reproduced `FastMCPDeprecationWarning`: `mcp_launcher.py`'s `OpenAPIProvider` client construction used a plain `httpx.AsyncClient` (aliased as `httpx2`), which fastmcp `4.0.3` (the version actually resolved by the pinned `open-terminal[mcp]==0.11.34`, reproducibly verified, not merely assumed) flags as deprecated in favor of a real `httpx2.AsyncClient` -- `httpx2` is a genuine, separate package already resolved transitively by the same pin. No new Greenfield claim.
- **2.20.0**: consolidation release (deterministic `ui_execute_workflow`, workflow-local window-context reuse, MCP Runtime Status/Health/Start/Stop split with telemetry, provider-agnostic Agent Pack model selection). Validated by repository regression, targeted MCP Runtime/workflow/lifecycle/Agent Pack tests, and a real local MCP Runtime lifecycle run (Install, Status, Start, Health, Stop, Start again) on a disposable target root, including the real tool surface and a real `ui_execute_workflow` MCP call that fails closed without a deployed Desktop Control. A real Desktop Control workflow against a live window, a live Agent Pack model-selection run, and a full target-system run were not performed in this cycle.

These scopes are cumulative evidence, not interchangeable claims. In particular, no release after 2.4.0 has claimed or performed a new complete empty-target Windows Greenfield acceptance, and no production `webui.db` restore was performed in 2.17.

## Known open items

- **Latency tracing**: there is still no dedicated end-to-end timing breakdown for Open WebUI input -> prompt/tool assembly -> LM Studio request -> first token. The LM Studio runtime-baseline check added in 2.15 is not a replacement for full tracing.
- **Memory request default**: Open WebUI 0.11.3 has no persisted server-side default for `features.memory=true`.
- **Production database restore**: online `webui.db` backup is real-target validated and controlled restore is acceptance-tested, but no production database restore has been performed.
- **Desktop Control MCP wiring**: activated in 2.19.0 (see the release note above) as a flat `ui_*` tool surface on the existing MCP Runtime; a formal decision on whether to gate it behind a dedicated capability/profile, versus every existing `server:mcp:ki-stack-mcp-runtime`-bound profile gaining it structurally, remains open.
- **Bootstrap phase without PowerShell 7**: `Bootstrap-KIStackPowerShell7.ps1`, used only when PowerShell 7 itself is absent, still has no live heartbeat display of its own and writes its structured `.bootstrap.jsonl` diagnostic log instead.
