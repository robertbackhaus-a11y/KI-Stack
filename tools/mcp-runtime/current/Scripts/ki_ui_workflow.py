"""KI-Stack deterministic UI workflow runner -- native FastMCP tool, KI-Stack 2.20 Phase 1 + 2.

Adds exactly one tool, `ui_execute_workflow`, to the SAME FastMCP instance that already carries
the ten `ui_*` tools (no second MCP server, port, credential, provider or runtime process). It
runs a short, fixed list of already-existing Desktop Control operations sequentially inside one
MCP tool call, so an LLM does not need one round-trip per step.

This is NOT an agent and NOT a second policy layer. The runner only does

    Step -> check `success` -> retry if allowed -> next step

Every step goes through the unchanged transport
`ki_desktop_control_tools.run_desktop_control_operation`, i.e. the same
`Invoke-KIStackDesktopControl.ps1` dispatcher call a single `ui_*` tool makes. Policy, secret
guard, target contract, audit and postcondition verification stay entirely inside Desktop Control.

Workflow-local window context (2.20 Phase 2) -- not a cache:
- Source: only `target.hwnd` of a SUCCESSFUL window-bound step (every operation except
  list_windows). Desktop Control sets it from its own fresh, unique (matchCount == 1),
  window-contract-checked resolution. Nothing else from any result is kept: no element, no
  selector, no UIA/WinApp object, no title.
- Context = that hwnd plus the caller-supplied window criteria of the step that produced it
  (application, titlePattern, expectedProcessName). It lives only inside one execute_workflow call.
- Reuse: a later step WITHOUT its own hwnd, whose own application/titlePattern/
  expectedProcessName are absent or equal to the context's, gets hwnd (and missing application /
  expectedProcessName, never titlePattern) added. A caller value always wins; a step that names
  different window criteria is not enriched. Desktop Control still re-resolves the window and the
  element and re-checks both contracts on every step.
- Invalidation: an enriched step failing with WindowNotFound, WindowAmbiguous or
  WindowContractFailed (the window-level statuses of Invoke-KIDesktopControlOperation) drops the
  context. If the caller's own step carries application or titlePattern, the step's existing retry
  (if any is left) is used for exactly one fresh attempt with the caller's original request;
  success re-establishes the context (`contextRefreshes`). Otherwise the normal failure path applies.
  Successful mutating steps (invoke/set_value/focus) never drop the context.

Rules:
- Only the ten semantic operations below are allowed (explicit, fail-closed); a workflow containing
  any other operation is rejected before ANY step runs.
- A step succeeds only if the dispatcher result has `success: true`. A `success: false` step is
  retried at most `maxRetriesPerStep` times (default 1, hard limit 1 -> at most two attempts), with
  no backoff. If it still fails, the workflow stops: later steps are not executed, `failedStep` is
  set, results of earlier steps are kept.
- A transport failure (`ToolError` from the dispatcher transport) is not retried: the workflow
  stops immediately and reports the partial progress instead of discarding it.
- The response is compact: per step only id/operation/state/attempts/duration, a short failure
  excerpt, and the dispatcher's `result` only where the step asked for it (`returnResult`).
  Audit and evidence remain Desktop Control's job.
"""

from __future__ import annotations

import time
from typing import Annotated, Any, Callable, Literal, get_args

from fastmcp import FastMCP
from fastmcp.exceptions import ToolError
from pydantic import BaseModel, ConfigDict, Field

import ki_desktop_control_tools as transport
from ki_desktop_control_tools import UiElementIdentity

WorkflowOperation = Literal[
    "list_windows",
    "inspect_window",
    "find_element",
    "get_properties",
    "get_value",
    "screenshot",
    "wait_for",
    "set_value",
    "invoke",
    "focus",
]

# Explicit allow-list (same literal as the schema enum). Anything else -- scroll, scroll_into_view,
# send_input, send_keys, global_hotkey, coordinate clicks, drag, touch, pen, raw winapp -- is rejected.
ALLOWED_WORKFLOW_OPERATIONS: frozenset[str] = frozenset(get_args(WorkflowOperation))

DEFAULT_MAX_RETRIES_PER_STEP = 1
MAX_RETRIES_PER_STEP_LIMIT = 1
MAX_WORKFLOW_STEPS = 50
_FAILURE_TEXT_LIMIT = 300

# Window-level failure statuses of DesktopControl.psm1's Invoke-KIDesktopControlOperation
# (window resolution matchCount 0 / >1, and the Window Target Contract). Only these invalidate a
# workflow-local window context.
WINDOW_INVALIDATING_STATUSES: frozenset[str] = frozenset({"WindowNotFound", "WindowAmbiguous", "WindowContractFailed"})
_WINDOW_CRITERIA = ("application", "titlePattern", "expectedProcessName")
_INJECTED_CRITERIA = ("application", "expectedProcessName")  # titlePattern is not stable (titles change)
_RESOLVE_CRITERIA = ("application", "titlePattern")  # what Desktop Control can re-resolve a window from

Invoker = Callable[[str, dict[str, Any]], dict[str, Any]]


class UiWorkflowStepRequest(BaseModel):
    """Desktop Control RequestJson for one step -- the same fields the single ui_* tools accept."""

    model_config = ConfigDict(extra="forbid")

    application: str | None = None
    hwnd: str | None = None
    titlePattern: str | None = None
    expectedProcessName: str | None = None
    element: UiElementIdentity | None = None
    value: str | None = None
    timeoutMs: int | None = None
    expectTreeChange: str | None = None


class UiWorkflowStep(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=100)
    operation: WorkflowOperation
    request: UiWorkflowStepRequest = Field(default_factory=UiWorkflowStepRequest)
    maxRetries: int | None = Field(
        default=None,
        ge=0,
        le=MAX_RETRIES_PER_STEP_LIMIT,
        description="Per-step override of maxRetriesPerStep (0 = no retry, e.g. for a non-idempotent invoke).",
    )
    returnResult: bool = Field(
        default=False,
        description="Include the dispatcher's `result` object for this step (e.g. a get_value read).",
    )


def _short(value: Any) -> str | None:
    if value is None:
        return None
    text = value if isinstance(value, str) else str(value)
    return text[:_FAILURE_TEXT_LIMIT]


def _elapsed_ms(started: float) -> int:
    return int(round((time.monotonic() - started) * 1000))


def _enrich_from_context(request: dict[str, Any], context: dict[str, str] | None) -> tuple[dict[str, Any], bool]:
    """Adds the context hwnd to a request that has none and does not name other window criteria."""
    if context is None or "hwnd" in request:
        return request, False
    if any(key in request and request[key] != context.get(key) for key in _WINDOW_CRITERIA):
        return request, False
    enriched = dict(request)
    enriched["hwnd"] = context["hwnd"]
    for key in _INJECTED_CRITERIA:
        if key not in enriched and key in context:
            enriched[key] = context[key]
    return enriched, True


def _context_from_result(operation: str, request: dict[str, Any], result: dict[str, Any]) -> dict[str, str] | None:
    """Window context from a successful window-bound result: Desktop Control's own target.hwnd only."""
    if operation == "list_windows":
        return None
    target = result.get("target")
    hwnd = target.get("hwnd") if isinstance(target, dict) else None
    if not isinstance(hwnd, str) or not hwnd:
        return None
    context = {key: request[key] for key in _WINDOW_CRITERIA if isinstance(request.get(key), str)}
    context["hwnd"] = hwnd
    return context


def execute_workflow(
    workflow_id: str,
    steps: list[UiWorkflowStep],
    invoke: Invoker,
    max_retries_per_step: int = DEFAULT_MAX_RETRIES_PER_STEP,
) -> dict[str, Any]:
    """Runs the steps sequentially through `invoke(operation, request)` and returns a compact result."""
    # Fail closed before anything runs: explicit allow-list, unique ids, bounded retries/steps.
    if not steps:
        raise ToolError("Workflow enthaelt keine Steps.")
    if len(steps) > MAX_WORKFLOW_STEPS:
        raise ToolError(f"Workflow hat {len(steps)} Steps, erlaubt sind maximal {MAX_WORKFLOW_STEPS}.")
    if not 0 <= max_retries_per_step <= MAX_RETRIES_PER_STEP_LIMIT:
        raise ToolError(f"maxRetriesPerStep muss zwischen 0 und {MAX_RETRIES_PER_STEP_LIMIT} liegen.")
    rejected = [f"{step.id}:{step.operation}" for step in steps if step.operation not in ALLOWED_WORKFLOW_OPERATIONS]
    if rejected:
        raise ToolError(
            "Workflow abgelehnt, nicht erlaubte Operation(en): " + ", ".join(rejected)
            + ". Erlaubt: " + ", ".join(sorted(ALLOWED_WORKFLOW_OPERATIONS)) + "."
        )
    step_ids = [step.id for step in steps]
    duplicates = sorted({step_id for step_id in step_ids if step_ids.count(step_id) > 1})
    if duplicates:
        raise ToolError("Workflow abgelehnt, doppelte Step-ids: " + ", ".join(duplicates) + ".")

    workflow_started = time.monotonic()
    step_results: list[dict[str, Any]] = [
        {"id": step.id, "operation": step.operation, "state": "pending", "success": False, "attempts": 0, "durationMs": 0, "desktopControlDurationMs": 0}
        for step in steps
    ]
    failed_step: str | None = None
    retries = 0
    context: dict[str, str] | None = None  # workflow-local window context, never outlives this call
    context_hits = 0
    context_refreshes = 0
    # 2.20 Phase 3 per-workflow telemetry: real dispatcher calls (incl. retries and transport
    # failures) and wall-clock time measured around each invoke(), i.e. run_desktop_control_operation.
    desktop_control_calls = 0
    desktop_control_seconds = 0.0

    for step, entry in zip(steps, step_results):
        entry["state"] = "running"
        original_request = step.request.model_dump(exclude_none=True)
        request, from_context = _enrich_from_context(original_request, context)
        if from_context:
            context_hits += 1
        fresh_retry = False
        allowed_attempts = 1 + (max_retries_per_step if step.maxRetries is None else step.maxRetries)
        step_started = time.monotonic()
        result: dict[str, Any] | None = None
        transport_error: str | None = None

        step_dc_seconds = 0.0
        for attempt in range(1, allowed_attempts + 1):
            entry["attempts"] = attempt
            desktop_control_calls += 1
            call_started = time.monotonic()
            try:
                result = invoke(step.operation, request)
            except ToolError as exc:
                transport_error = _short(exc)
                break
            finally:
                step_dc_seconds += time.monotonic() - call_started
            if isinstance(result, dict) and result.get("success") is True:
                break
            if from_context and isinstance(result, dict) and result.get("status") in WINDOW_INVALIDATING_STATUSES:
                # The injected hwnd is no longer a valid target: drop the context. The (single)
                # remaining retry, if any, is a fresh attempt with the caller's own request --
                # only if that request can re-resolve a window by itself.
                context = None
                from_context = False
                if not any(key in original_request for key in _RESOLVE_CRITERIA):
                    break
                request = original_request
                fresh_retry = True

        entry["durationMs"] = _elapsed_ms(step_started)
        entry["desktopControlDurationMs"] = int(round(step_dc_seconds * 1000))
        desktop_control_seconds += step_dc_seconds
        retries += entry["attempts"] - 1

        if transport_error is None and isinstance(result, dict) and result.get("success") is True:
            entry["state"] = "succeeded"
            entry["success"] = True
            entry["status"] = result.get("status")
            if step.returnResult:
                entry["result"] = result.get("result")
            new_context = _context_from_result(step.operation, request, result)
            if new_context is not None:
                context = new_context
                if fresh_retry:
                    context_refreshes += 1
            continue

        entry["state"] = "failed"
        if transport_error is not None:
            entry["failure"] = {"status": "TransportError", "message": transport_error}
        else:
            last = result if isinstance(result, dict) else {}
            failure = {
                "status": last.get("status"),
                "blockedReason": _short(last.get("blockedReason")),
            }
            entry["failure"] = {key: value for key, value in failure.items() if value is not None}
        failed_step = step.id
        break

    completed = sum(1 for entry in step_results if entry["state"] == "succeeded")
    return {
        "success": failed_step is None,
        "status": "Completed" if failed_step is None else "Failed",
        "workflowId": workflow_id,
        "stepsTotal": len(steps),
        "stepsCompleted": completed,
        "failedStep": failed_step,
        "retries": retries,
        "contextHits": context_hits,
        "contextRefreshes": context_refreshes,
        "desktopControlCalls": desktop_control_calls,
        "desktopControlDurationMs": int(round(desktop_control_seconds * 1000)),
        "durationMs": _elapsed_ms(workflow_started),
        "steps": step_results,
    }


def register_workflow_tool(mcp: FastMCP, target_root: str) -> None:
    """Registers `ui_execute_workflow` on the given (already-running) FastMCP instance."""

    def _invoke(operation: str, request: dict[str, Any]) -> dict[str, Any]:
        # Looked up at call time so it is exactly the same transport the ten ui_* tools use.
        return transport.run_desktop_control_operation(operation, request, target_root)

    @mcp.tool
    def ui_execute_workflow(
        workflowId: Annotated[str, Field(min_length=1, max_length=200)],
        steps: Annotated[list[UiWorkflowStep], Field(min_length=1, max_length=MAX_WORKFLOW_STEPS)],
        maxRetriesPerStep: Annotated[int, Field(ge=0, le=MAX_RETRIES_PER_STEP_LIMIT)] = DEFAULT_MAX_RETRIES_PER_STEP,
    ) -> dict[str, Any]:
        """Run several existing ui_* operations sequentially in one call (deterministic, local, no agent).

        Each step is one Desktop Control operation (list_windows, inspect_window, find_element,
        get_properties, get_value, screenshot, wait_for, set_value, invoke, focus) with the same
        request fields as the matching ui_* tool; Desktop Control policy applies to every step.
        A failed step (success:false) is retried at most once; if it still fails the workflow stops
        and later steps are not executed. Returns a compact per-step summary.
        Within one call, a step without its own hwnd reuses the window hwnd that an earlier step
        resolved (same or no window criteria); explicit request values always win.
        """
        return execute_workflow(workflowId, steps, _invoke, maxRetriesPerStep)
