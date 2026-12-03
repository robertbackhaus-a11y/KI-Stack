"""KI-Stack deterministic UI workflow runner -- native FastMCP tool, KI-Stack 2.20 Phase 1.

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
Nothing is cached between steps: every step resolves its window/element fresh (2.20 Phase 1
deliberately introduces no window/element cache).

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
        {"id": step.id, "operation": step.operation, "state": "pending", "success": False, "attempts": 0, "durationMs": 0}
        for step in steps
    ]
    failed_step: str | None = None
    retries = 0

    for step, entry in zip(steps, step_results):
        entry["state"] = "running"
        request = step.request.model_dump(exclude_none=True)
        allowed_attempts = 1 + (max_retries_per_step if step.maxRetries is None else step.maxRetries)
        step_started = time.monotonic()
        result: dict[str, Any] | None = None
        transport_error: str | None = None

        for attempt in range(1, allowed_attempts + 1):
            entry["attempts"] = attempt
            try:
                result = invoke(step.operation, request)
            except ToolError as exc:
                transport_error = _short(exc)
                break
            if isinstance(result, dict) and result.get("success") is True:
                break

        entry["durationMs"] = _elapsed_ms(step_started)
        retries += entry["attempts"] - 1

        if transport_error is None and isinstance(result, dict) and result.get("success") is True:
            entry["state"] = "succeeded"
            entry["success"] = True
            entry["status"] = result.get("status")
            if step.returnResult:
                entry["result"] = result.get("result")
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
        """
        return execute_workflow(workflowId, steps, _invoke, maxRetriesPerStep)
