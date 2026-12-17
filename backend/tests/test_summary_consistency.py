"""
Keeping the dashboard summary and the chat consistent, and keeping the summary short.

Covers:
  * a `watered` log written through POST /plants/{id}/action-logs or the agent's
    create_action_log tool does what bulk watering does (completes today's task,
    moves the plant's watering dates), so every view agrees the plant is watered
  * every garden write asks for a fresh summary (`request_summary_refresh`), and
    GET /dashboard/summary reports `refreshing` until one is saved
  * the DAL: `mark_garden_changed`, and `put_dashboard_summary` never replacing a
    summary from a later run
  * the summary rules: no location in the text, a length cap, no city in the
    run's prompt, and one shared definition of "due" in all three prompts
"""
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from unittest.mock import MagicMock, patch

import pytest
from botocore.exceptions import ClientError

from src.api import agent_runner as ar
from src.api.dal import garden_data, species as species_dal, watering_schedule
from src.api.services import garden_service

# The real function, captured at import time: conftest replaces it with a mock
# for every test (see the autouse `summary_refresh` fixture).
REAL_REQUEST_SUMMARY_REFRESH = garden_service.request_summary_refresh

GARDEN = "g-1"
TODAY = "2026-06-01"
NOW = "2026-06-01T09:00:00+00:00"
PLANT = {"instance_id": "rose-01", "nickname": "Rosie", "species_id": "plant#rose"}
ROSE = {"common_name": "Rose", "watering_frequency_days": Decimal("3")}


def condition_failure():
    return ClientError(
        {"Error": {"Code": "ConditionalCheckFailedException", "Message": "no"}}, "PutItem")


# ---------------------------------------------------------------------------
# garden_service: one path for watering, and every write refreshes the summary
# ---------------------------------------------------------------------------

@pytest.fixture
def svc():
    """Fake DAL with one plant (rose-01) that has a watering task today."""
    plant = dict(PLANT)
    with patch.object(garden_data, "get_plant",
                      side_effect=lambda g, i: dict(plant) if (g, i) == (GARDEN, "rose-01") else None), \
         patch.object(garden_data, "put_log") as put_log, \
         patch.object(garden_data, "put_plant") as put_plant, \
         patch.object(garden_data, "update_plant_fields") as update_plant, \
         patch.object(species_dal, "get_species", return_value=ROSE), \
         patch.object(watering_schedule, "list_due", return_value=[
             {"scheduled_date_instance_id": f"{TODAY}#rose-01", "completed": False}]), \
         patch.object(watering_schedule, "mark_completed") as mark_completed, \
         patch.object(garden_service, "_now_iso", return_value=NOW), \
         patch.object(garden_service, "_today", return_value=TODAY):
        yield {"plant": plant, "put_log": put_log, "put_plant": put_plant,
               "update_plant_fields": update_plant, "mark_completed": mark_completed}


class TestWateredLogDoesWhatBulkWateringDoes:
    def test_completes_todays_task_and_moves_the_plants_dates(self, svc):
        garden_service.create_action_log(
            GARDEN, "rose-01", "watered", occurred_at=NOW, user_id="u-1")

        svc["mark_completed"].assert_called_once_with(
            GARDEN, f"{TODAY}#rose-01", completed_by="u-1", completed_at=NOW)
        svc["update_plant_fields"].assert_called_once_with(
            GARDEN, "rose-01",
            {"last_watered_at": NOW, "next_watering_date": "2026-06-04"})

    def test_works_without_a_task_or_a_species_frequency(self, svc):
        with patch.object(watering_schedule, "list_due", return_value=[]), \
             patch.object(species_dal, "get_species", return_value={"common_name": "Rose"}):
            garden_service.create_action_log(GARDEN, "rose-01", "watered", occurred_at=NOW)
        svc["mark_completed"].assert_not_called()
        svc["update_plant_fields"].assert_called_once_with(
            GARDEN, "rose-01", {"last_watered_at": NOW})

    @pytest.mark.parametrize("action", ["pruned", "fertilised", "issue_found", "other"])
    def test_other_actions_leave_the_watering_dates_alone(self, svc, action):
        garden_service.create_action_log(GARDEN, "rose-01", action, severity=None)
        svc["update_plant_fields"].assert_not_called()
        svc["mark_completed"].assert_not_called()

    def test_a_draft_watering_changes_nothing_on_the_plant(self, svc):
        garden_service.create_action_log(GARDEN, "rose-01", "watered", is_draft=True)
        svc["update_plant_fields"].assert_not_called()
        svc["mark_completed"].assert_not_called()

    def test_a_backdated_watering_does_not_move_the_dates_back(self, svc):
        svc["plant"]["last_watered_at"] = "2026-06-01T08:00:00+00:00"
        garden_service.create_action_log(
            GARDEN, "rose-01", "watered", occurred_at="2026-05-20T08:00:00+00:00")
        svc["put_log"].assert_called_once()  # the log is still recorded
        svc["update_plant_fields"].assert_not_called()

    def test_a_watering_after_the_last_one_does_move_the_dates(self, svc):
        svc["plant"]["last_watered_at"] = "2026-05-28T08:00:00Z"
        garden_service.create_action_log(GARDEN, "rose-01", "watered", occurred_at=NOW)
        svc["update_plant_fields"].assert_called_once()

    def test_the_agents_create_action_log_tool_gets_the_same_effects(self, svc):
        token = ar._authorized_garden_id.set(GARDEN)
        try:
            result = ar.create_action_log("rose-01", "watered")
        finally:
            ar._authorized_garden_id.reset(token)
        assert result.startswith("Action log saved")
        svc["update_plant_fields"].assert_called_once()
        assert "last_watered_at" in svc["update_plant_fields"].call_args.args[2]


class TestWritesRequestASummaryRefresh:
    def test_creating_a_plant(self, svc, summary_refresh):
        with patch.object(species_dal, "get_species", return_value=ROSE):
            garden_service.create_plant(GARDEN, "plant#rose", "Rosie")
        summary_refresh.assert_called_once_with(GARDEN)

    @pytest.mark.parametrize("action", ["watered", "issue_found", "pruned"])
    def test_creating_any_action_log(self, svc, summary_refresh, action):
        garden_service.create_action_log(GARDEN, "rose-01", action)
        summary_refresh.assert_called_once_with(GARDEN)

    def test_bulk_watering_asks_once_for_all_the_plants(self, svc, summary_refresh):
        garden_service.bulk_log_watering(GARDEN, ["rose-01"], occurred_at=NOW)
        summary_refresh.assert_called_once_with(GARDEN)

    def test_a_rejected_write_does_not_ask(self, svc, summary_refresh):
        with pytest.raises(Exception):
            garden_service.create_action_log(GARDEN, "no-such-plant", "watered")
        with pytest.raises(Exception):
            garden_service.bulk_log_watering(GARDEN, ["no-such-plant"])
        summary_refresh.assert_not_called()


class TestRequestSummaryRefresh:
    def test_marks_the_garden_changed_then_starts_the_summary_agent(self):
        order = []
        with patch.object(garden_data, "mark_garden_changed",
                          side_effect=lambda g: order.append(("mark", g))) as mark, \
             patch("src.api.async_trigger.trigger_async",
                   side_effect=lambda payload, rid: order.append(("trigger", payload))) as trigger:
            REAL_REQUEST_SUMMARY_REFRESH(GARDEN)
        mark.assert_called_once_with(GARDEN)
        trigger.assert_called_once()
        # Marked first, so a poll right after the write already sees "refreshing".
        assert order == [("mark", GARDEN),
                         ("trigger", {"action": "session_open", "garden_id": GARDEN})]

    @pytest.mark.parametrize("failing", ["mark", "trigger"])
    def test_never_raises(self, failing):
        boom = RuntimeError("down")
        with patch.object(garden_data, "mark_garden_changed",
                          side_effect=boom if failing == "mark" else None), \
             patch("src.api.async_trigger.trigger_async",
                   side_effect=boom if failing == "trigger" else None):
            assert REAL_REQUEST_SUMMARY_REFRESH(GARDEN) is None


# ---------------------------------------------------------------------------
# GET /dashboard/summary: the `refreshing` flag
# ---------------------------------------------------------------------------

def _stamp(delta: timedelta) -> str:
    return (datetime.now(timezone.utc) + delta).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


class TestDashboardRefreshingFlag:
    URL = "/api/v1/dashboard/summary"

    def _get(self, dal, api, changed_at, generated_at):
        dal.garden_data.get_dashboard_summary.return_value = {
            "ai_summary_text": "Rosie is due.", "weather_chips": [], "generated_at": generated_at}
        dal.garden_data.get_garden_metadata.return_value = (
            {"data_changed_at": changed_at} if changed_at else {})
        status, body = api("GET", self.URL)
        assert status == 200
        return body

    def test_true_while_the_garden_changed_after_the_summary_was_generated(self, dal, api):
        body = self._get(dal, api, _stamp(timedelta(seconds=-5)), _stamp(timedelta(minutes=-3)))
        assert body["refreshing"] is True
        assert body["ai_summary_text"] == "Rosie is due."  # the old summary is still served

    def test_false_once_a_summary_from_a_later_run_exists(self, dal, api):
        body = self._get(dal, api, _stamp(timedelta(minutes=-2)), _stamp(timedelta(minutes=-1)))
        assert body["refreshing"] is False

    def test_false_when_nothing_changed(self, dal, api):
        assert self._get(dal, api, None, _stamp(timedelta(minutes=-1)))["refreshing"] is False

    def test_gives_up_after_ten_minutes(self, dal, api):
        body = self._get(dal, api, _stamp(timedelta(minutes=-11)), _stamp(timedelta(minutes=-30)))
        assert body["refreshing"] is False

    def test_old_summary_formats_still_compare(self, dal, api):
        generated = (datetime.now(timezone.utc) - timedelta(minutes=3)).isoformat()  # +00:00 form
        assert self._get(dal, api, _stamp(timedelta(seconds=-5)), generated)["refreshing"] is True

    def test_no_cached_summary_is_not_refreshing(self, dal, api):
        dal.garden_data.get_dashboard_summary.return_value = None
        status, body = api("GET", self.URL)
        assert (status, body["refreshing"], body["ai_summary_text"]) == (200, False, None)


# ---------------------------------------------------------------------------
# DAL
# ---------------------------------------------------------------------------

@pytest.fixture
def table():
    t = MagicMock()
    with patch.object(garden_data, "_get_table", return_value=t):
        yield t


class TestMarkGardenChanged:
    def test_sets_data_changed_at_on_the_garden_record_only_if_it_exists(self, table):
        garden_data.mark_garden_changed(GARDEN)
        kwargs = table.update_item.call_args.kwargs
        assert kwargs["Key"] == {"garden_id": GARDEN, "sort_key": "GARDEN"}
        assert kwargs["ConditionExpression"] == "attribute_exists(garden_id)"
        assert kwargs["ExpressionAttributeNames"] == {"#changed": "data_changed_at"}
        assert kwargs["ExpressionAttributeValues"][":now"].endswith("Z")

    def test_a_missing_garden_record_is_ignored_not_created(self, table):
        table.update_item.side_effect = condition_failure()
        assert garden_data.mark_garden_changed(GARDEN) is None

    def test_other_errors_propagate(self, table):
        table.update_item.side_effect = ClientError(
            {"Error": {"Code": "ProvisionedThroughputExceededException", "Message": "x"}}, "UpdateItem")
        with pytest.raises(ClientError):
            garden_data.mark_garden_changed(GARDEN)

    def test_timestamps_are_fixed_width_so_they_sort_as_strings(self):
        first = garden_data.now_precise_iso()
        second = garden_data.now_precise_iso()
        assert len(first) == len(second) == len("2026-06-01T09:00:00.123456Z")
        assert first <= second


class TestPutDashboardSummaryIsConditional:
    ITEM = {"ai_summary_text": "x", "weather_chips": [], "generated_at": "2026-06-01T09:00:00.000000Z"}

    def test_writes_unless_a_later_summary_is_stored(self, table):
        assert garden_data.put_dashboard_summary(GARDEN, self.ITEM) is True
        kwargs = table.put_item.call_args.kwargs
        assert kwargs["Item"]["sort_key"] == "DASHBOARD"
        assert "generated_at <= :generated_at" in kwargs["ConditionExpression"]
        assert kwargs["ExpressionAttributeValues"] == {":generated_at": self.ITEM["generated_at"]}

    def test_returns_false_and_keeps_the_stored_summary_if_it_is_newer(self, table):
        table.put_item.side_effect = condition_failure()
        assert garden_data.put_dashboard_summary(GARDEN, self.ITEM) is False

    def test_other_errors_propagate(self, table):
        table.put_item.side_effect = ClientError(
            {"Error": {"Code": "InternalServerError", "Message": "x"}}, "PutItem")
        with pytest.raises(ClientError):
            garden_data.put_dashboard_summary(GARDEN, self.ITEM)

    def test_an_item_without_generated_at_is_written_unconditionally(self, table):
        garden_data.put_dashboard_summary(GARDEN, {"ai_summary_text": "x"})
        assert "ConditionExpression" not in table.put_item.call_args.kwargs


# ---------------------------------------------------------------------------
# The summary agent: rules enforced in the save tool, and the prompts
# ---------------------------------------------------------------------------

CITY = "London, England, United Kingdom"


@pytest.fixture
def summary_env():
    with patch.object(ar.garden_data, "get_garden_metadata", return_value={"city": CITY}), \
         patch.object(ar.garden_data, "put_dashboard_summary", return_value=True) as put:
        token = ar._authorized_garden_id.set(GARDEN)
        try:
            yield put
        finally:
            ar._authorized_garden_id.reset(token)


class TestSummaryTextRules:
    @pytest.mark.parametrize("text", [
        "The garden in London, UK is thriving.",
        "Everything in your london garden is fine.",
        "Nothing to do in England today.",
        "Rain across the United Kingdom, skip watering.",
    ])
    def test_a_summary_naming_the_location_is_refused(self, summary_env, text):
        result = ar.save_dashboard_summary(text, [])
        assert result.startswith("Error") and "location" in result
        summary_env.assert_not_called()

    def test_other_words_that_merely_contain_a_place_name_are_fine(self, summary_env):
        ar.save_dashboard_summary("Londonderry mint needs water today.", [])
        summary_env.assert_called_once()

    def test_a_summary_over_the_limit_is_refused_with_the_limit_in_the_message(self, summary_env):
        result = ar.save_dashboard_summary("Rosie needs water. " * 30, [])
        assert result.startswith("Error") and str(ar.SUMMARY_MAX_CHARS) in result
        summary_env.assert_not_called()

    @pytest.mark.parametrize("text", ["", "   ", None, 5])
    def test_blank_or_non_text_is_refused(self, summary_env, text):
        assert ar.save_dashboard_summary(text, []).startswith("Error")
        summary_env.assert_not_called()

    def test_a_short_summary_with_no_location_is_saved(self, summary_env):
        result = ar.save_dashboard_summary(
            "Rosie and Big Red are due for watering today. Rain tomorrow, so a light drink is enough.", [])
        assert not result.startswith("Error")
        summary_env.assert_called_once()

    def test_a_garden_without_a_stored_city_has_no_location_to_check(self, summary_env):
        with patch.object(ar.garden_data, "get_garden_metadata", return_value={}):
            assert not ar.save_dashboard_summary("Nothing needs doing.", []).startswith("Error")


class TestSummaryTimestamp:
    def test_is_stamped_with_when_the_run_started(self, summary_env):
        token = ar._summary_started_at.set("2026-06-01T09:00:00.000001Z")
        try:
            ar.save_dashboard_summary("Nothing needs doing.", [])
        finally:
            ar._summary_started_at.reset(token)
        assert summary_env.call_args.args[1]["generated_at"] == "2026-06-01T09:00:00.000001Z"

    def test_falls_back_to_now_outside_a_run(self, summary_env):
        ar.save_dashboard_summary("Nothing needs doing.", [])
        assert summary_env.call_args.args[1]["generated_at"].endswith("Z")

    def test_a_newer_stored_summary_is_kept_and_the_agent_is_told_it_is_done(self, summary_env):
        summary_env.return_value = False
        result = ar.save_dashboard_summary("Nothing needs doing.", [])
        assert "newer" in result and not result.startswith("Error")


def _tool_use(name):
    return {"role": "assistant", "content": [{"toolUse": {"name": name, "input": {}, "toolUseId": "x"}}]}


class ScriptedAgent:
    """Runs a scripted action on each call, and records the prompts it was given."""

    def __init__(self, actions):
        self.actions = list(actions)
        self.messages = []
        self.prompts = []

    def __call__(self, prompt):
        self.prompts.append(prompt)
        if self.actions:
            self.actions.pop(0)(self)
        return "ok"


def _calls_save(text):
    def act(agent):
        agent.messages.append(_tool_use("save_dashboard_summary"))
        ar.save_dashboard_summary(text, [])
    return act


class TestRunSessionOpen:
    def _run(self, agent):
        with patch.object(ar, "Agent", return_value=agent), patch.object(ar, "BedrockModel"), \
             patch.object(ar.garden_data, "get_garden_metadata", return_value={"city": CITY}), \
             patch.object(ar.garden_data, "put_dashboard_summary", return_value=True) as put:
            ar.run_session_open(GARDEN)
        return put

    def test_the_prompt_does_not_contain_the_city_but_has_todays_date(self):
        agent = ScriptedAgent([_calls_save("Nothing needs doing.")])
        self._run(agent)
        prompt = agent.prompts[0]
        assert "London" not in prompt and "England" not in prompt
        assert f"Today's date is {datetime.now(timezone.utc).date().isoformat()}" in prompt

    def test_a_refused_summary_is_not_mistaken_for_a_saved_one(self):
        agent = ScriptedAgent([
            _calls_save("The garden in London is thriving."),   # refused
            _calls_save("Nothing needs doing."),                # fixed after the nudge
        ])
        put = self._run(agent)
        assert len(agent.prompts) == 2
        assert "refused" in agent.prompts[1] and "save_dashboard_summary" in agent.prompts[1]
        assert put.call_count == 1
        assert put.call_args.args[1]["ai_summary_text"] == "Nothing needs doing."

    def test_the_summary_is_stamped_with_the_start_of_the_run(self):
        seen = {}

        def act(agent):
            seen["started"] = ar._summary_started_at.get()
            _calls_save("Nothing needs doing.")(agent)

        put = self._run(ScriptedAgent([act]))
        assert seen["started"] and put.call_args.args[1]["generated_at"] == seen["started"]
        assert ar._summary_started_at.get() is None   # unbound again afterwards
        assert ar._session_state.get() is None


class TestPrompts:
    def test_one_definition_of_due_is_shared_by_all_three_prompts(self):
        for prompt in (ar.SYSTEM_PROMPT, ar.LOG_CHAT_SYSTEM_PROMPT, ar.GARDEN_CHAT_SYSTEM_PROMPT):
            assert ar.WATERING_DUE_RULES in prompt

    def test_watered_today_wins_over_the_dates(self):
        assert "Watered today" in ar.WATERING_DUE_RULES and "NOT due" in ar.WATERING_DUE_RULES

    def test_the_summary_prompt_forbids_the_location_and_sets_a_length(self):
        assert "NEVER mention the garden's location" in ar.SYSTEM_PROMPT
        assert "at most 40 words" in ar.SYSTEM_PROMPT
        assert "Bad:" in ar.SYSTEM_PROMPT and "Good:" in ar.SYSTEM_PROMPT
        # The JSON example still renders with single braces.
        assert '{"instance_id": ..., "watering_notes": ...}' in ar.SYSTEM_PROMPT

    def test_the_log_chat_prompt_now_says_what_day_it_is(self):
        prompt = ar.build_log_chat_prompt({"log": {}, "plant": None, "species": None},
                                          today=datetime(2026, 6, 1).date())
        assert "Today's date is 2026-06-01" in prompt
