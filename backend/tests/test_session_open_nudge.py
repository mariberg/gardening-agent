"""
run_session_open re-prompts the agent when it stops before saving the dashboard.

Nova Pro sometimes ends its turn after a planning note, so the save tools are
never called and nothing is written.
"""
from unittest.mock import patch

from src.api import agent_runner as ar

GARDEN = "garden-nudge"


def _tool_use(name):
    return {"role": "assistant", "content": [{"toolUse": {"name": name, "input": {}, "toolUseId": "x"}}]}


class FakeAgent:
    """Appends the tool calls scripted for each call, like a real agent would."""

    def __init__(self, script):
        self.script = list(script)
        self.messages = []
        self.prompts = []

    def __call__(self, prompt):
        self.prompts.append(prompt)
        for name in self.script.pop(0) if self.script else []:
            self.messages.append(_tool_use(name))
        return "ok"


def _run(fake):
    with patch.object(ar, "Agent", return_value=fake), \
         patch.object(ar, "BedrockModel"), \
         patch.object(ar.garden_data, "get_garden_metadata", return_value={"city": "Test"}):
        ar.run_session_open(GARDEN)


def test_no_nudge_when_dashboard_saved_first_time():
    fake = FakeAgent([["get_garden_plants", "save_watering_tasks", "save_dashboard_summary"]])
    _run(fake)
    assert len(fake.prompts) == 1


def test_nudges_until_dashboard_saved():
    fake = FakeAgent([["get_garden_plants"], ["save_watering_tasks"], ["save_dashboard_summary"]])
    _run(fake)
    assert len(fake.prompts) == 3
    assert "save_watering_tasks" in fake.prompts[1]
    assert "save_watering_tasks" not in fake.prompts[2]
    assert "save_dashboard_summary" in fake.prompts[2]


def test_nudges_are_capped():
    fake = FakeAgent([[]] * 10)
    _run(fake)
    assert len(fake.prompts) == 1 + ar.MAX_SESSION_NUDGES
