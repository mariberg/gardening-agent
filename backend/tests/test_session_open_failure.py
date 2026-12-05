"""
run_session_open failure handling (Req 11.7, design P3).

The session-open task is fire-and-forget. If the agent fails, the runner must
log the failure, not re-raise, unbind the garden, and leave the existing
dashboard summary and watering tasks alone. Only the agent's own save tools
write data, so a failed run must not touch DynamoDB at all.
"""

import logging
from unittest.mock import patch

import pytest

from src.api import agent_runner as ar
from src.api import router
from src.api.dal import garden_data, watering_schedule

GARDEN = "demo-garden-1"
SECRET_PROMPT_TEXT = "assess the garden in"


@pytest.fixture
def unbound():
    """Start each test with no garden bound, as in a fresh invocation."""
    token = ar._authorized_garden_id.set(None)
    yield
    ar._authorized_garden_id.reset(token)


@pytest.fixture
def tables():
    """Replace both DynamoDB tables. A failed run must not touch either one."""
    with patch.object(garden_data, "_get_table") as garden_table, \
         patch.object(watering_schedule, "_get_table") as watering_table, \
         patch.object(garden_data, "get_garden_metadata", return_value={"city": "London"}), \
         patch.object(garden_data, "put_dashboard_summary") as put_dashboard, \
         patch.object(watering_schedule, "put_tasks") as put_tasks:
        yield {
            "garden_table": garden_table,
            "watering_table": watering_table,
            "put_dashboard_summary": put_dashboard,
            "put_tasks": put_tasks,
        }


def assert_no_writes(tables):
    tables["put_dashboard_summary"].assert_not_called()
    tables["put_tasks"].assert_not_called()
    # No put/update/delete/batch call of any kind reached either table.
    tables["garden_table"].assert_not_called()
    tables["watering_table"].assert_not_called()


def _invoke_fails(*_args, **_kwargs):
    raise RuntimeError("Bedrock is down")


class TestRunSessionOpenFailure:
    def test_agent_invocation_failure_is_logged_not_raised(self, tables, unbound, caplog):
        with patch.object(ar, "Agent") as MockAgent, caplog.at_level(logging.ERROR, logger=ar.__name__):
            MockAgent.return_value.side_effect = _invoke_fails
            assert ar.run_session_open(GARDEN) is None

        errors = [r for r in caplog.records if r.levelno >= logging.ERROR]
        assert len(errors) == 1
        message = errors[0].getMessage()
        assert GARDEN in message
        assert "RuntimeError" in message and "Bedrock is down" in message
        # Garden and error only: no prompt text and no traceback attached.
        assert SECRET_PROMPT_TEXT not in message
        assert errors[0].exc_info is None

        assert_no_writes(tables)
        assert ar._current_garden_id() is None

    def test_agent_construction_failure_is_logged_not_raised(self, tables, unbound, caplog):
        with patch.object(ar, "BedrockModel", side_effect=ValueError("bad model config")), \
             caplog.at_level(logging.ERROR, logger=ar.__name__):
            ar.run_session_open(GARDEN)

        assert any("ValueError" in r.getMessage() for r in caplog.records if r.levelno >= logging.ERROR)
        assert_no_writes(tables)
        assert ar._current_garden_id() is None

    def test_garden_is_bound_during_run_and_reset_after_success(self, tables, unbound):
        seen = {}

        def record_binding(*_args, **_kwargs):
            seen["garden"] = ar._current_garden_id()
            return "ok"

        with patch.object(ar, "Agent") as MockAgent:
            MockAgent.return_value.side_effect = record_binding
            ar.run_session_open(GARDEN)

        assert seen["garden"] == GARDEN
        assert ar._current_garden_id() is None


class TestRouterSessionOpen:
    def test_handle_async_task_does_not_raise_when_agent_fails(self, tables, unbound):
        with patch.object(ar, "Agent") as MockAgent:
            MockAgent.return_value.side_effect = _invoke_fails
            result = router.handle_async_task({"action": "session_open", "garden_id": GARDEN})

        assert result == {"status": "ok"}
        assert_no_writes(tables)
        assert ar._current_garden_id() is None
