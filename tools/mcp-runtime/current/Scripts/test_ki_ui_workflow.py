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


def _ok_window(operation: str, hwnd: str) -> dict[str, Any]:
    # Real Desktop Control success shape: target.hwnd from its own unique window resolution.
    return {"operation": operation, "success": True, "status": "OK", "target": {"hwnd": hwnd, "title": "Inbox"},
            "result": {"matchCount": 1, "matches": [{"selector": "sel-7", "name": "New mail"}]}}


def _step(step_id: str, operation: str, **request: Any) -> workflow.UiWorkflowStep:
    return workflow.UiWorkflowStep(id=step_id, operation=operation, request=request)


ELEMENT = {"name": "New mail", "controlType": "Button"}
OUTLOOK = {"application": "outlook", "expectedProcessName": "outlook"}


class WindowContextTests(unittest.TestCase):
    """2.20 Phase 2: workflow-local window context (hwnd only), no element/selector caching."""

    def test_resolved_hwnd_is_reused_by_following_steps(self) -> None:
        steps = [_step("find", "find_element", element=ELEMENT, **OUTLOOK),
                 _step("open", "invoke", element=ELEMENT),
                 _step("wait", "wait_for", element={"name": "Subject"})]
        invoker = FakeInvoker([_ok_window("find_element", "123456"), _ok_window("invoke", "123456"), _ok_window("wait_for", "123456")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertTrue(result["success"])
        self.assertEqual(invoker.calls[1][1], {"element": ELEMENT, "hwnd": "123456", **OUTLOOK})
        self.assertEqual(invoker.calls[2][1]["hwnd"], "123456")
        self.assertEqual((result["contextHits"], result["contextRefreshes"]), (2, 0))  # invoke kept the context

    def test_explicit_hwnd_and_other_window_criteria_are_never_overridden(self) -> None:
        steps = [_step("find", "find_element", element=ELEMENT, **OUTLOOK),
                 _step("explicit", "get_value", element=ELEMENT, hwnd="999"),
                 _step("other-window", "find_element", element=ELEMENT, titlePattern="Untitled - Message")]
        invoker = FakeInvoker([_ok_window("find_element", "123456"), _ok_window("get_value", "999"), _ok_window("find_element", "555")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertEqual(invoker.calls[1][1], {"element": ELEMENT, "hwnd": "999"})
        self.assertEqual(invoker.calls[2][1], {"element": ELEMENT, "titlePattern": "Untitled - Message"})
        self.assertEqual(result["contextHits"], 0)

    def test_window_invalidation_drops_context_and_fresh_retry_refreshes_it(self) -> None:
        steps = [_step("find", "find_element", element=ELEMENT, **OUTLOOK),
                 _step("open", "invoke", element=ELEMENT, application="outlook"),
                 _step("wait", "wait_for", element=ELEMENT)]
        gone = {"success": False, "status": "WindowNotFound", "target": {"windowMatchCount": 0}}
        invoker = FakeInvoker([_ok_window("find_element", "123456"), gone, _ok_window("invoke", "777"), _ok_window("wait_for", "777")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertTrue(result["success"])
        self.assertEqual(invoker.calls[1][1]["hwnd"], "123456")
        self.assertEqual(invoker.calls[2][1], {"element": ELEMENT, "application": "outlook"})  # fresh: no cached hwnd
        self.assertEqual(invoker.calls[3][1]["hwnd"], "777")  # refreshed context
        self.assertEqual((result["steps"][1]["attempts"], result["retries"]), (2, 1))
        self.assertEqual((result["contextHits"], result["contextRefreshes"]), (2, 1))

    def test_failed_fresh_retry_ends_workflow_at_two_attempts(self) -> None:
        steps = [_step("find", "find_element", element=ELEMENT, **OUTLOOK),
                 _step("open", "invoke", element=ELEMENT, application="outlook"),
                 _step("never", "focus", element=ELEMENT)]
        gone = {"success": False, "status": "WindowNotFound"}
        invoker = FakeInvoker([_ok_window("find_element", "123456"), gone, dict(gone)])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertEqual(result["failedStep"], "open")
        self.assertEqual(len(invoker.calls), 3)  # no third attempt, "never" not executed
        self.assertEqual(result["steps"][1]["attempts"], 2)
        self.assertEqual(result["steps"][2]["state"], "pending")
        self.assertEqual(result["contextRefreshes"], 0)

    def test_invalidation_without_own_window_criteria_does_not_retry_blindly(self) -> None:
        steps = [_step("find", "find_element", element=ELEMENT, **OUTLOOK), _step("open", "invoke", element=ELEMENT)]
        invoker = FakeInvoker([_ok_window("find_element", "123456"), {"success": False, "status": "WindowContractFailed"}])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertEqual(len(invoker.calls), 2)
        self.assertEqual(result["failedStep"], "open")

    def test_mutating_business_failure_keeps_context_for_normal_retry(self) -> None:
        steps = [_step("find", "find_element", element=ELEMENT, **OUTLOOK), _step("open", "invoke", element=ELEMENT)]
        invoker = FakeInvoker([_ok_window("find_element", "123456"), _fail("invoke"), _ok_window("invoke", "123456")])
        result = workflow.execute_workflow("wf", steps, invoker)
        self.assertTrue(result["success"])
        self.assertEqual(invoker.calls[1][1], invoker.calls[2][1])  # same hwnd, same element identity
        self.assertEqual(invoker.calls[2][1]["hwnd"], "123456")

    def test_no_element_or_selector_from_results_enters_later_requests(self) -> None:
        steps = [_step("find", "find_element", element=ELEMENT, **OUTLOOK), _step("open", "invoke", element=ELEMENT)]
        invoker = FakeInvoker([_ok_window("find_element", "123456"), _ok_window("invoke", "123456")])
        workflow.execute_workflow("wf", steps, invoker)
        second = invoker.calls[1][1]
        self.assertEqual(second["element"], ELEMENT)
        self.assertEqual(set(second), {"element", "hwnd", "application", "expectedProcessName"})
        self.assertNotIn("sel-7", repr(second))

    def test_list_windows_never_creates_context(self) -> None:
        steps = [_step("list", "list_windows", application="outlook"), _step("find", "find_element", element=ELEMENT)]
        listing = {"success": True, "status": "OK", "result": {"windowCount": 1, "windows": [{"hwnd": "123456"}]}}
        invoker = FakeInvoker([listing, _ok_window("find_element", "1")])
        workflow.execute_workflow("wf", steps, invoker)
        self.assertNotIn("hwnd", invoker.calls[1][1])


class WorkflowTelemetryTests(unittest.TestCase):
    """2.20 Phase 3: desktopControlCalls / desktopControlDurationMs, measured around invoke()."""

    def test_calls_counted_including_retries_and_duration_measured(self) -> None:
        steps = _steps(("find", "find_element"), ("open", "invoke"), ("never", "focus"))
        invoker = FakeInvoker([_ok("find_element"), _fail("invoke"), _fail("invoke")])
        with mock.patch.object(workflow.time, "monotonic", side_effect=[float(i) for i in range(100)]):
            result = workflow.execute_workflow("wf", steps, invoker)
        self.assertEqual(result["desktopControlCalls"], 3)  # 1 + first attempt + retry; "never" not called
        self.assertEqual(result["desktopControlCalls"], len(invoker.calls))
        self.assertEqual(result["desktopControlDurationMs"], 3000)  # fake clock: each call spans 1s
        self.assertEqual([s["desktopControlDurationMs"] for s in result["steps"]], [1000, 2000, 0])

    def test_real_clock_telemetry_present_and_existing_fields_kept(self) -> None:
        invoker = FakeInvoker([_ok("list_windows")])
        result = workflow.execute_workflow("wf", _steps(("list", "list_windows")), invoker)
        self.assertGreaterEqual(result["desktopControlDurationMs"], 0)
        for key in ("success", "status", "workflowId", "stepsTotal", "stepsCompleted", "failedStep",
                    "retries", "durationMs", "contextHits", "contextRefreshes", "steps"):
            self.assertIn(key, result)
        self.assertEqual(result["desktopControlCalls"], 1)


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
