# KI-Stack Complete Installer v2.20.0

Consolidation release. Base: 2.19.0.

- Status: Release-ready / pending package build and publication. The GitHub Release `v2.20.0` and its package ZIP did not exist yet when this note was written.
- Complete Installer: 2.20.0 (base: 2.19.0)
- Changed component versions: MCP Runtime 0.2.0 -> **0.3.0**, OpenWebUI Agent Pack 1.9.0 -> **1.10.0**.
- Unchanged: Desktop Control 0.1.1 (documentation only), WinApp 0.6.1, root `VERSION` 1.6.3 (separate repository contract); all other component pins as in 2.19.0.
- Repository validation (`scripts/Test-Repository.ps1`): 37/37 passed.

## Summary

2.20.0 adds a deterministic UI workflow runner on the existing MCP Runtime, reuses window context inside a single workflow, simplifies the MCP Runtime lifecycle (Status, Health, Start, Stop), adds per-call telemetry, and makes Agent Pack model selection provider-agnostic. It introduces no second agent architecture, no second runtime, server, port, or credential, and no persistent monitoring infrastructure.

## Deterministic UI workflow runner

- New MCP tool `ui_execute_workflow`, registered on the same MCP Runtime instance (`server:mcp:ki-stack-mcp-runtime`, `127.0.0.1:8021`) as the existing tools.
- It runs several existing `ui_*` operations sequentially and deterministically in one MCP call: at most one retry per step, no backoff, abort on the first failure, compact result.
- Desktop Control alone remains responsible for Resolve -> Validate -> Act -> Re-observe -> Verify. The runner adds no policy layer of its own and passes Desktop Control's business results through unchanged.
- The existing ten `ui_*` tools and the Open Terminal tool surface are unchanged.

## Workflow context reuse

- A window context resolved inside a workflow is reused by later steps of the same call.
- There is no persistent cache and no cached UIA element objects.
- Explicit request values always take precedence over the reused context.
- An invalid context triggers one fresh re-resolve, inside the existing retry limit.

## MCP Runtime lifecycle

| Action | Behaviour |
|---|---|
| `Status` | PID, process identity, listener. No MCP handshake. |
| `Health` | Real MCP `initialize` plus `list_tools` with a tool-surface check (expected `ui_*` tools including `ui_execute_workflow`, Open Terminal baseline tools, no forbidden UI tools). |
| `Start` | Start the process, wait for the listener, then exactly one health check. No repeated full-health polling. |
| `Stop` | PID plus identity check, stop exactly that process. No health check required. |

## Telemetry

Returned per call and never persisted:

- Workflow: `durationMs`, `desktopControlCalls`, `desktopControlDurationMs`, `retries`, `contextHits`, `contextRefreshes`, per-step dispatcher duration.
- Lifecycle: `listenerReadyMs`, `healthCheckMs`, `startupDurationMs`, `durationMs`.

## Provider-agnostic model selection

The KI-Stack core no longer requires a specific chat LLM. The Agent Pack resolves its base model in this order:

1. runtime parameter `-BaseModelId`
2. Config `baseModelId`
3. exactly one offered usable model
4. `defaultBaseModelId`, if it is offered

Any offered model ID is accepted. Arena, embedding, and workspace-profile models are never used as a base model, and there are no model-family special paths. Heretic remains the installer/payload default but is no longer a core requirement. MCP Runtime and Desktop Control contain no model ID and are model-agnostic. Changing the model needs no MCP Runtime or Desktop Control rebuild.

## Checksum fix

Three MCP Runtime `SHA256SUMS.txt` entries (`Scripts/ki_desktop_control_tools.py`, `Scripts/test_ki_desktop_control_tools.py`, `Test-KIStackMcpRuntimeInstall.ps1`) were hashed over LF bytes while those files are CRLF in the working tree, so the package's own fail-closed deploy check rejected an install from that tree. The entries were rehashed; the install then completed.

## Validation

| Check | Result |
|---|---|
| Repository validator (`scripts/Test-Repository.ps1`) | 37/37 PASS |
| Python workflow / `ui_*` tool tests | 46 PASS |
| MCP Runtime lifecycle test | 12 PASS |
| MCP Runtime ValidationGateProfile test | 6 PASS |
| MCP Runtime install test | 12 PASS |
| Agent Pack self-test | 40 PASS |
| Agent Pack HttpFailures | 9/9 PASS |
| Desktop Control test | 26 PASS |
| Relevant Complete Installer contract tests (payload version contract, component version registry, MCP Runtime lifecycle wiring and payload parity, primary installer component parity, update isolation, Update-All, replay, installation contracts, required payloads, pinned reference reconciliation) | PASS |
| Real MCP Runtime `Start` | PASS |
| Real MCP Runtime `Status` | PASS |
| Real MCP Runtime `Health` | PASS |
| Real MCP Runtime `Stop` | PASS |
| Tool surface with `ui_execute_workflow` and the ten `ui_*` tools | PASS |

## Acceptance boundary

No complete KI-Stack was installed on the validation machine (NXK-01). This release does not claim a full target-system or Greenfield end-to-end run.

- MCP Runtime 0.3.0 was installed for real into a temporary target root and exercised there: Install, Status, Start, Health, Stop, and Start again.
- The real MCP transport was tested, including a real `ui_execute_workflow` call. Without a deployed Desktop Control it fails closed with a structured `TransportError`.
- A real Desktop Control window workflow was not performed, because WinApp and Desktop Control were not installed on that machine.
- Model selection was not tested live against LM Studio/Open WebUI; it is validated by the Agent Pack self-test and mock tests.
- Complete Installer tests that require a built package (`Test-KIStackCompleteInstaller.ps1` and the payload-based MCP Runtime integration tests) were not run, because no package was built in this cycle.

## Known issues

1. The Agent Pack mock tests pick ports in `46000–49000`, which can collide with Windows-reserved port ranges (as on NXK-01). Present before 2.20.
2. `Test-KIStackDesktopControlReconcile.ps1` has three existing failures, already present on the 2.19 merge `e9822d9`. Not caused by 2.20.
3. The MCP Runtime health probe still uses the fixed path `C:\KI-Stack\python\...`, independent of `TargetRoot`.
4. `.py` files have no explicit EOL contract in `.gitattributes`, so their SHA-256 values can depend on `core.autocrlf`. Planned for 2.21.
5. `tools/complete-installer/current/BUILD-REPORT.json` is historical and was not updated for 2.20.
