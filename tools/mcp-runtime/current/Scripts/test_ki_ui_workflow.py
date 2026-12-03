"""Unit tests for ki_ui_workflow.py (KI-Stack MCP Runtime, 2.20 Phase 1).

No GUI, no real dispatcher, no real winapp: the Desktop Control transport is faked. Covers only
the new workflow contract: multi-step success, retry success, retry exhausted (stop, later step
not executed), disallowed operation rejected before execution, transport error aborts, and the
FastMCP tool surface (ui_execute_workflow present, the ten ui_* tools unchanged).

Run from this Scripts/ directory with the runtime's own packageSpec (see
test_ki_desktop_control_tools.py):

    uv run --with "open-terminal[mcp]==0.11.34" python -m unittest test_ki_ui_workflow.py -v
"""

from __future__ import annotations

import asyncio
import unittest
from typing import Any
from unittest import mock

from fastmcp import FastMCP
from fastmcp.exceptions import ToolError

import ki_desktop_control_tools as uitools
import ki_ui_workflow as workflow

FAKE_TARGET_ROOT = r"C:\FakeKIStack"
TEN_UI_TOOLS = {
    "ui_list_windows", "ui_inspect_window", "ui_find_element", "ui_get_properties", "ui_get_value",
    "ui_screenshot", "ui_wait_for", "ui_set_value", "ui_invoke", "ui_focus",
}


class FakeInvoker:
    """Returns queued dispatcher results per step operation, records every call."""

    def __init__(self, results: list[Any]) -> None:
        self._results = list(results)
        self.calls: list[tuple[str, dict[str, Any]]] = []

    def __call__(self, operation: str, request: dict[str, Any]) -> dict[str, Any]:
        self.calls.append((operation, request))
        outcome = self._results.pop(0)
        if isinstance(outcome, Exception):
            raise outcome
        return outcome


def _ok(operation: str, **extra: Any) -> dict[str, Any]:
    return {"operation": operation, "success": True, "status": "OK", **extra}


def _fail(operation: str, status: str = "PostconditionNotProven") -> dict[str, Any]:
    return {"operation": operation, "success": False, "status": status, "blockedReason": "not proven", "evidence": {"big": "x" * 5000}}


def _steps(*specs: tuple[str, str]) -> list[workflow.UiWorkflowStep]:
    return [
        workflow.UiWorkflowStep(id=step_id, operation=op, request={"hwnd": "12345", "element": {"name": "New mail", "controlType": "Button"}})
        for step_id, op in specs
    ]


class ExecuteWorkflowTests(unittest.TestCase):
    def test_multiple_steps_all_succeed(self) -> None:
        steps = _steps(("find", "find_element"), ("open", "invoke"), ("wait", "wait_for"))
        invoker = FakeInvoker([_ok("find_element"), _ok("invoke"), _ok("wait_for")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertTrue(result["success"])
        self.assertEqual(result["status"], "Completed")
        self.assertEqual((result["stepsTotal"], result["stepsCompleted"], result["retries"]), (3, 3, 0))
        self.assertIsNone(result["failedStep"])
        self.assertEqual([c[0] for c in invoker.calls], ["find_element", "invoke", "wait_for"])
        self.assertEqual(invoker.calls[0][1], {"hwnd": "12345", "element": {"name": "New mail", "controlType": "Button"}})
        self.assertEqual([s["state"] for s in result["steps"]], ["succeeded"] * 3)
        self.assertNotIn("result", result["steps"][0])

    def test_step_fails_once_then_retry_succeeds(self) -> None:
        steps = _steps(("open", "invoke"), ("wait", "wait_for"))
        invoker = FakeInvoker([_fail("invoke"), _ok("invoke"), _ok("wait_for")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertTrue(result["success"])
        self.assertEqual(result["retries"], 1)
        self.assertEqual(result["steps"][0]["attempts"], 2)
        self.assertEqual(len(invoker.calls), 3)

    def test_step_fails_after_retry_stops_workflow(self) -> None:
        steps = _steps(("find", "find_element"), ("open", "invoke"), ("type", "set_value"))
        invoker = FakeInvoker([_ok("find_element"), _fail("invoke"), _fail("invoke")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertFalse(result["success"])
        self.assertEqual(result["status"], "Failed")
        self.assertEqual(result["failedStep"], "open")
        self.assertEqual(result["stepsCompleted"], 1)
        self.assertEqual([c[0] for c in invoker.calls], ["find_element", "invoke", "invoke"])  # set_value never ran
        self.assertEqual([s["state"] for s in result["steps"]], ["succeeded", "failed", "pending"])
        self.assertEqual(result["steps"][1]["attempts"], 2)
        self.assertEqual(result["steps"][1]["failure"], {"status": "PostconditionNotProven", "blockedReason": "not proven"})

    def test_per_step_no_retry_override(self) -> None:
        steps = [workflow.UiWorkflowStep(id="send", operation="invoke", maxRetries=0)]
        invoker = FakeInvoker([_fail("invoke")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertEqual(len(invoker.calls), 1)
        self.assertEqual(result["failedStep"], "send")

    def test_transport_error_aborts_without_retry(self) -> None:
        steps = _steps(("find", "find_element"), ("open", "invoke"))
        invoker = FakeInvoker([ToolError("Dispatcher nicht gefunden"), _ok("invoke")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertEqual(len(invoker.calls), 1)
        self.assertEqual(result["failedStep"], "find")
        self.assertEqual(result["steps"][0]["failure"]["status"], "TransportError")

    def test_disallowed_operation_rejected_before_any_execution(self) -> None:
        steps = _steps(("find", "find_element"))
        steps.append(workflow.UiWorkflowStep.model_construct(id="keys", operation="send_keys", request=workflow.UiWorkflowStepRequest()))
        invoker = FakeInvoker([])
        with self.assertRaises(ToolError):
            workflow.execute_workflow("wf", steps, invoker)
        self.assertEqual(invoker.calls, [])

    def test_allowed_operations_match_existing_ui_operations(self) -> None:
        self.assertEqual(workflow.ALLOWED_WORKFLOW_OPERATIONS, frozenset(uitools.UI_TOOL_TO_OPERATION.values()))


class WorkflowToolSurfaceTests(unittest.TestCase):
    def setUp(self) -> None:
        self.mcp = FastMCP(name="test-server")
        uitools.register_ui_tools(self.mcp, FAKE_TARGET_ROOT)
        workflow.register_workflow_tool(self.mcp, FAKE_TARGET_ROOT)
        self.tools = {t.name: t for t in asyncio.run(self.mcp.list_tools())}

    def test_execute_workflow_registered_next_to_unchanged_ten_tools(self) -> None:
        self.assertEqual(set(self.tools), TEN_UI_TOOLS | {"ui_execute_workflow"})

    def test_tool_run_uses_existing_transport(self) -> None:
        with mock.patch.object(uitools, "run_desktop_control_operation", return_value=_ok("get_value", result={"value": "abc"})) as mock_run:
            result = asyncio.run(self.tools["ui_execute_workflow"].run({
                "workflowId": "read",
                "steps": [{"id": "v", "operation": "get_value", "request": {"hwnd": "1"}, "returnResult": True}],
            }))
        self.assertEqual(mock_run.call_args.args, ("get_value", {"hwnd": "1"}, FAKE_TARGET_ROOT))
        self.assertTrue(result.structured_content["success"])
        self.assertEqual(result.structured_content["steps"][0]["result"], {"value": "abc"})

    def test_tool_rejects_disallowed_operation_in_schema(self) -> None:
        with mock.patch.object(uitools, "run_desktop_control_operation") as mock_run:
            with self.assertRaises(Exception):
                asyncio.run(self.tools["ui_execute_workflow"].run({
                    "workflowId": "bad",
                    "steps": [{"id": "ok", "operation": "list_windows"}, {"id": "raw", "operation": "send_keys"}],
                }))
        mock_run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
