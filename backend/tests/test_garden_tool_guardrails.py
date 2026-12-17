"""
Guardrail tests for the deployed agent tools in src/api/agent_runner.py.

The Lambda runs src.api.router.lambda_handler, whose async tasks call the
runners in agent_runner.py. These tests import that module directly, so a
regression in the code that actually runs will fail here. Garden data uses G's
keys (garden_id / sort_key) and species IDs use the plant#<name> format.

The design being locked in: the model never chooses which garden it acts on.
run_chat / run_session_open bind the garden to a ContextVar before the agent
starts, and every garden-scoped tool reads it from there. No tool takes a
garden_id or user_id parameter, so the model has no field to put one in.

Areas covered:
1. Tool schemas      - no garden_id/user_id on any tool; params are pinned.
2. Context binding   - the runners bind the garden, unbind it afterwards (even on
                       failure), and register only scoped tools.
3. No context        - every tool refuses to touch the DB without a bound garden.
4. Plant ownership   - writes to plants outside the bound garden are rejected.
5. Scoped reads      - reads only ever query the bound garden. Weather comes from
                       a fixed URL and the garden's stored coordinates, never
                       from a model-supplied URL or location.
6. Input validation  - bad values are rejected (never silently dropped) and
                       the model gets the reason back.
7. Shared write path - the agent tools and the REST routes both write through
                       garden_service, and produce identical DynamoDB items.
8. ID injection      - a model-supplied garden_id/user_id is rejected outright.

The validation rules themselves are tested once, in test_garden_service.py.
"""

import inspect
import json
import urllib.error
import urllib.parse
from decimal import Decimal
from unittest.mock import MagicMock, patch

import pytest

# conftest.py stubs strands and sets sys.path before these imports.
from src.api import agent_runner as ar
from src.api import router
from src.api.enums import ActionType, Severity
from src.api.services import garden_service

# The garden-wide run_chat runner (and S's CHAT_SESSION helpers it calls) was
# not ported: garden-wide /agent/chat is out of scope. Task 8.2 replaces it with
# run_log_chat_turn, and task 8.4 adds the equivalent binding/reset tests.
SKIP_GARDEN_WIDE_CHAT = pytest.mark.skip(reason="replaced by run_log_chat_turn in task 8.2")

AUTHORIZED_GARDEN = "demo-garden-1"
OTHER_GARDEN = "demo-garden-4"

# Plants that exist in the fake table, keyed by (garden_id, instance_id).
# orchid-07 is real, but it belongs to someone else's garden.
FAKE_PLANTS = {
    (AUTHORIZED_GARDEN, "rose-01"): {"instance_id": "rose-01", "nickname": "Big Rose"},
    (OTHER_GARDEN, "orchid-07"): {"instance_id": "orchid-07", "nickname": "Not Yours"},
}

# Every tool that reads or writes garden data. Each must get its garden from
# the authorized context, never from a parameter.
GARDEN_TOOLS = [
    ar.get_weather,
    ar.get_garden_plants,
    ar.get_recent_plant_logs,
    ar.save_dashboard_summary,
    ar.create_action_log,
    ar.add_plant,
    ar.list_species,
    ar.save_watering_tasks,
    ar.get_watering_due,
]

# The full parameter list of each tool is pinned. Adding any parameter fails a
# test, so a garden_id can't be slipped back in without someone noticing.
EXPECTED_PARAMS = {
    "get_weather": set(),
    "get_garden_plants": set(),
    "get_recent_plant_logs": {"instance_id"},
    "save_dashboard_summary": {"summary_text", "weather_chips", "plant_highlights"},
    "create_action_log": {"instance_id", "action_type", "notes", "title", "severity"},
    "add_plant": {"species_id", "nickname", "emoji", "garden_location"},
    "list_species": set(),
    "save_watering_tasks": {"tasks"},
    "get_watering_due": set(),
    "get_plant_species": {"species_id"},
}

# Every tool the model can be given. get_plant_species reads the shared species
# catalogue (not garden data), so it isn't in GARDEN_TOOLS, but its schema is
# still pinned: an identity field must not appear on *any* registered tool.
ALL_AGENT_TOOLS = GARDEN_TOOLS + [ar.get_plant_species]

# Names that would let the model choose or widen whose data it touches.
FORBIDDEN_PARAMS = {"garden_id", "user_id", "owner_id", "authorized_garden", "override"}

# Valid arguments for each tool, used to show the only thing wrong in the
# injection tests is the extra ID.
VALID_ARGS = {
    "get_weather": {},
    "get_garden_plants": {},
    "get_recent_plant_logs": {"instance_id": "rose-01"},
    "save_dashboard_summary": {"summary_text": "All good.", "weather_chips": [{"label": "18°C today"}]},
    "create_action_log": {"instance_id": "rose-01", "action_type": "watered"},
    "add_plant": {"species_id": "plant#rose", "nickname": "Rose"},
    "list_species": {},
    "save_watering_tasks": {"tasks": [{"instance_id": "rose-01", "watering_notes": "Water at the base."}]},
    "get_watering_due": {},
}


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

@pytest.fixture(autouse=True)
def authorized_garden():
    """Bind AUTHORIZED_GARDEN for each test, then restore the previous value."""
    token = ar._authorized_garden_id.set(AUTHORIZED_GARDEN)
    yield
    ar._authorized_garden_id.reset(token)


@pytest.fixture
def no_garden_context():
    """Simulate a fresh invocation with no garden bound."""
    token = ar._authorized_garden_id.set(None)
    yield
    ar._authorized_garden_id.reset(token)


FAKE_GARDENS = {
    AUTHORIZED_GARDEN: {"city": "London", "latitude": Decimal("51.5074"), "longitude": Decimal("-0.1278")},
    OTHER_GARDEN: {"city": "Oslo", "latitude": Decimal("59.9139"), "longitude": Decimal("10.7522")},
}

FAKE_SPECIES = [
    {"plant_id": "plant#rose", "common_name": "Rose"},
    {"plant_id": "plant#cherry_tomato", "common_name": "Cherry Tomato"},
]

FAKE_WEATHER_RESPONSE = {
    "latitude": 51.5, "longitude": -0.12, "generationtime_ms": 0.1, "elevation": 11.0,
    "current_units": {"temperature_2m": "°C"},
    "current": {"time": "2026-11-21T10:00", "temperature_2m": 7.4},
    "daily_units": {"temperature_2m_max": "°C"},
    "daily": {"time": ["2026-11-21"], "temperature_2m_max": [9.1]},
}


@pytest.fixture
def dal():
    """Replace every DAL call and the weather API with mocks. Nothing touches AWS or the network."""
    with patch.object(ar.garden_data, "get_plant",
                      side_effect=lambda g, i: FAKE_PLANTS.get((g, i))) as get_plant, \
         patch.object(ar.garden_data, "get_garden_metadata",
                      side_effect=lambda g: FAKE_GARDENS.get(g)) as get_metadata, \
         patch.object(ar, "_fetch_json", return_value=FAKE_WEATHER_RESPONSE) as fetch_json, \
         patch.object(ar.garden_data, "put_plant") as put_plant, \
         patch.object(ar.garden_data, "put_log") as put_log, \
         patch.object(ar.garden_data, "update_plant_fields") as update_plant_fields, \
         patch.object(ar.garden_data, "list_plants", return_value=[]) as list_plants, \
         patch.object(ar.garden_data, "list_logs_for_plant", return_value=[]) as list_logs, \
         patch.object(ar.garden_data, "put_dashboard_summary") as put_dashboard, \
         patch.object(garden_service.watering_schedule, "put_tasks") as put_tasks, \
         patch.object(ar.watering_schedule, "list_due", return_value=[]) as list_due, \
         patch.object(ar.species_dal, "list_species", return_value=FAKE_SPECIES) as list_species, \
         patch.object(ar.species_dal, "get_species",
                      side_effect=lambda s: {"common_name": "Rose"} if s == "plant#rose" else None) as get_species:
        yield {
            "get_plant": get_plant,
            "get_garden_metadata": get_metadata,
            "fetch_json": fetch_json,
            "put_plant": put_plant,
            "put_log": put_log,
            "update_plant_fields": update_plant_fields,
            "list_plants": list_plants,
            "list_logs_for_plant": list_logs,
            "put_dashboard_summary": put_dashboard,
            "get_species": get_species,
            "put_tasks": put_tasks,
            "list_species": list_species,
            "list_due": list_due,
        }


def assert_nothing_written(dal):
    dal["put_plant"].assert_not_called()
    dal["put_log"].assert_not_called()
    dal["put_dashboard_summary"].assert_not_called()
    dal["put_tasks"].assert_not_called()


def is_error(result) -> bool:
    """Tools return an 'Error...' string, an error dict, or a list with an error dict."""
    if isinstance(result, str):
        return result.startswith("Error") or result.startswith("Invalid")
    if isinstance(result, dict):
        return "error" in result
    if isinstance(result, list):
        return bool(result) and "error" in result[0]
    return False


# ---------------------------------------------------------------------------
# 1. Tool schemas
# ---------------------------------------------------------------------------

class TestToolSchemas:
    """The tool signature is the schema the model sees. Lock it down."""

    @pytest.mark.parametrize("tool", ALL_AGENT_TOOLS, ids=lambda t: t.__name__)
    def test_no_forbidden_params(self, tool):
        params = set(inspect.signature(tool).parameters)
        assert not params & FORBIDDEN_PARAMS, (
            f"{tool.__name__} exposes {params & FORBIDDEN_PARAMS} to the model. "
            "The garden must come from the authorized context, not a parameter."
        )

    @pytest.mark.parametrize("tool", ALL_AGENT_TOOLS, ids=lambda t: t.__name__)
    def test_params_are_exactly_as_expected(self, tool):
        params = set(inspect.signature(tool).parameters)
        assert params == EXPECTED_PARAMS[tool.__name__], (
            f"{tool.__name__} params changed to {params}. If this is intentional "
            "and safe, update EXPECTED_PARAMS in this test."
        )


# ---------------------------------------------------------------------------
# 2. Context binding in the runners
# ---------------------------------------------------------------------------

class TestRunnersBindGarden:
    """The runners must bind the garden before the agent runs."""

    def _capture_garden_during_agent_call(self, run):
        """Run `run()` with a fake Agent that records the bound garden when invoked."""
        seen = {}

        def fake_agent_call(*_args, **_kwargs):
            seen["garden"] = ar._current_garden_id()
            return "ok"

        with patch.object(ar, "Agent") as MockAgent, \
             patch.object(ar.garden_data, "get_garden_metadata", return_value={"city": "Test"}):
            MockAgent.return_value.side_effect = fake_agent_call
            run()
            return seen.get("garden"), MockAgent.call_args.kwargs["tools"]

    @SKIP_GARDEN_WIDE_CHAT
    def test_run_chat_binds_the_requested_garden(self):
        ar._authorized_garden_id.set(None)
        garden, _ = self._capture_garden_during_agent_call(
            lambda: ar.run_chat("demo-garden-9", "hello")
        )
        assert garden == "demo-garden-9"

    def test_run_session_open_binds_the_requested_garden(self):
        ar._authorized_garden_id.set(None)
        garden, _ = self._capture_garden_during_agent_call(
            lambda: ar.run_session_open("demo-garden-9")
        )
        assert garden == "demo-garden-9"

    @SKIP_GARDEN_WIDE_CHAT
    def test_chat_agent_registers_only_known_tools(self):
        """Adding a tool to the chat agent must be a deliberate, reviewed change."""
        _, tools = self._capture_garden_during_agent_call(
            lambda: ar.run_chat(AUTHORIZED_GARDEN, "hello")
        )
        assert tools == [
            ar.get_weather,
            ar.get_garden_plants,
            ar.get_plant_species,
            ar.get_recent_plant_logs,
            ar.list_species,
            ar.add_plant,
            ar.create_action_log,
        ]

    def test_session_agent_registers_only_known_tools(self):
        """Same for the session-open agent: read-only tools plus the dashboard save."""
        _, tools = self._capture_garden_during_agent_call(
            lambda: ar.run_session_open(AUTHORIZED_GARDEN)
        )
        assert tools == [
            ar.get_weather,
            ar.get_garden_plants,
            ar.get_plant_species,
            ar.get_recent_plant_logs,
            ar.list_species,
            ar.save_watering_tasks,
            ar.save_dashboard_summary,
        ]

    def test_every_session_agent_tool_is_schema_checked(self):
        """A tool registered on the agent but missing from the schema tests would go unchecked."""
        _, tools = self._capture_garden_during_agent_call(
            lambda: ar.run_session_open(AUTHORIZED_GARDEN)
        )
        unchecked = [t.__name__ for t in tools if t not in ALL_AGENT_TOOLS]
        assert not unchecked, f"Add {unchecked} to ALL_AGENT_TOOLS and EXPECTED_PARAMS."
        for t in tools:
            assert not set(inspect.signature(t).parameters) & FORBIDDEN_PARAMS, t.__name__

    @pytest.mark.parametrize("run", [
        pytest.param(lambda: ar.run_chat(AUTHORIZED_GARDEN, "hello"), marks=SKIP_GARDEN_WIDE_CHAT),
        lambda: ar.run_session_open(AUTHORIZED_GARDEN),
    ], ids=["chat", "session_open"])
    def test_prompts_contain_no_coordinates_or_urls(self, run):
        """The weather tool looks up the location itself, so the model never sees it."""
        with patch.object(ar, "Agent") as MockAgent, \
             patch.object(ar.garden_data, "get_garden_metadata", return_value=FAKE_GARDENS[AUTHORIZED_GARDEN]):
            MockAgent.return_value.return_value = "ok"
            run()
            system_prompt = MockAgent.call_args.kwargs["system_prompt"]
            user_prompt = " ".join(str(c.args[0]) for c in MockAgent.return_value.call_args_list)

        for text in (system_prompt, user_prompt):
            assert "51.5074" not in text and "-0.1278" not in text
            assert "http" not in text.lower()


class TestRunnersReleaseGarden:
    """
    The runners must unbind the garden when they finish, even on failure.
    A warm Lambda container runs the next invocation in the same context, so a
    garden that is only ever set would leak into the next request.
    """

    def _run(self, run, agent_behaviour):
        with patch.object(ar, "Agent") as MockAgent, \
             patch.object(ar.garden_data, "get_garden_metadata", return_value={"city": "Test"}):
            MockAgent.return_value.side_effect = agent_behaviour
            run()

    def _agent_fails(self, *_args, **_kwargs):
        raise RuntimeError("Bedrock is down")

    @SKIP_GARDEN_WIDE_CHAT
    def test_run_chat_unbinds_after_success(self, no_garden_context):
        self._run(lambda: ar.run_chat("demo-garden-9", "hello"), lambda *_: "ok")
        assert ar._current_garden_id() is None

    @SKIP_GARDEN_WIDE_CHAT
    def test_run_chat_unbinds_after_failure(self, no_garden_context):
        with pytest.raises(RuntimeError):
            self._run(lambda: ar.run_chat("demo-garden-9", "hello"), self._agent_fails)
        assert ar._current_garden_id() is None

    def test_run_session_open_unbinds_after_success(self, no_garden_context):
        self._run(lambda: ar.run_session_open("demo-garden-9"), lambda *_: "ok")
        assert ar._current_garden_id() is None

    def test_run_session_open_unbinds_after_failure(self, no_garden_context):
        # run_session_open logs and swallows errors, so nothing is raised here.
        self._run(lambda: ar.run_session_open("demo-garden-9"), self._agent_fails)
        assert ar._current_garden_id() is None

    def test_next_invocation_in_a_warm_container_starts_unbound(self, dal, no_garden_context):
        """Invocation 1 runs a session-open. Invocation 2's tool call must not see its garden."""
        self._run(lambda: ar.run_session_open("demo-garden-9"), lambda *_: "ok")

        result = ar.get_garden_plants()
        assert is_error(result)
        dal["list_plants"].assert_not_called()


# ---------------------------------------------------------------------------
# 3. No authorized context
# ---------------------------------------------------------------------------

class TestNoContextRefuses:
    """If a runner forgets to bind a garden, every tool refuses and nothing is written."""

    @pytest.mark.parametrize("tool", GARDEN_TOOLS, ids=lambda t: t.__name__)
    def test_tool_refuses_without_context(self, tool, dal, no_garden_context):
        result = tool(**VALID_ARGS[tool.__name__])
        assert is_error(result), f"{tool.__name__} ran without a bound garden: {result!r}"
        assert_nothing_written(dal)
        dal["list_plants"].assert_not_called()
        dal["list_logs_for_plant"].assert_not_called()
        dal["list_species"].assert_not_called()
        dal["get_plant"].assert_not_called()
        dal["get_species"].assert_not_called()
        dal["get_garden_metadata"].assert_not_called()
        dal["fetch_json"].assert_not_called()
        dal["list_due"].assert_not_called()

    @pytest.mark.parametrize("tool", [ar.save_watering_tasks, ar.list_species, ar.get_watering_due,
                                      ar.save_dashboard_summary, ar.get_weather],
                             ids=lambda t: t.__name__)
    def test_new_tools_return_the_no_context_error(self, tool, dal, no_garden_context):
        """The model gets the specific no-context message, not a generic failure."""
        result = tool(**VALID_ARGS[tool.__name__])
        assert ar.NO_GARDEN_CONTEXT_ERROR in json.dumps(result, ensure_ascii=False), result


# ---------------------------------------------------------------------------
# 4. Plant ownership on writes
# ---------------------------------------------------------------------------

class TestPlantOwnership:

    def test_log_for_owned_plant_is_written_to_bound_garden(self, dal):
        result = ar.create_action_log("rose-01", "watered")
        assert not is_error(result), result
        assert dal["put_log"].call_args.kwargs["garden_id"] == AUTHORIZED_GARDEN

    def test_log_for_nonexistent_plant_is_rejected(self, dal):
        result = ar.create_action_log("lemon-tree-99", "watered")
        assert is_error(result)
        assert_nothing_written(dal)

    def test_log_for_another_gardens_plant_is_rejected(self, dal):
        """orchid-07 exists, but only in OTHER_GARDEN. The lookup must use the bound garden."""
        result = ar.create_action_log("orchid-07", "watered")
        assert is_error(result)
        assert_nothing_written(dal)
        dal["get_plant"].assert_called_once_with(AUTHORIZED_GARDEN, "orchid-07")

    def test_add_plant_writes_to_bound_garden(self, dal):
        result = ar.add_plant("plant#rose", "Rose")
        assert not is_error(result), result
        assert dal["put_plant"].call_args.args[0] == AUTHORIZED_GARDEN


# ---------------------------------------------------------------------------
# 5. Reads are scoped too
# ---------------------------------------------------------------------------

class TestScopedReads:
    """Reads leak data just as surely as writes corrupt it."""

    def test_get_garden_plants_reads_bound_garden(self, dal):
        ar.get_garden_plants()
        dal["list_plants"].assert_called_once_with(AUTHORIZED_GARDEN)

    def test_get_recent_plant_logs_reads_bound_garden(self, dal):
        ar.get_recent_plant_logs("orchid-07")
        dal["list_logs_for_plant"].assert_called_once_with(AUTHORIZED_GARDEN, "orchid-07")

    def test_save_dashboard_summary_writes_bound_garden(self, dal):
        ar.save_dashboard_summary("All good.", [{"label": "18°C today"}])
        assert dal["put_dashboard_summary"].call_args.args[0] == AUTHORIZED_GARDEN


class TestSaveDashboardSummary:
    """Req 11.3: the DASHBOARD item holds ai_summary_text, weather_chips and generated_at."""

    def _saved_item(self, dal) -> dict:
        return dal["put_dashboard_summary"].call_args.args[1]

    def test_saves_summary_chips_and_timestamp(self, dal):
        chips = [{"label": "18°C today", "icon": "sunny"}, {"label": "Rain tomorrow"}]
        result = ar.save_dashboard_summary("Hold off watering.", chips)
        assert not is_error(result), result
        item = self._saved_item(dal)
        assert set(item) == {"ai_summary_text", "weather_chips", "generated_at"}
        assert item["ai_summary_text"] == "Hold off watering."
        assert item["weather_chips"] == chips
        assert item["generated_at"]

    def test_plant_highlights_is_optional_and_saved_when_given(self, dal):
        ar.save_dashboard_summary("Ok.", [], plant_highlights={"rose-01": "Needs water"})
        assert self._saved_item(dal)["plant_highlights"] == {"rose-01": "Needs water"}

    def test_empty_chip_list_is_allowed(self, dal):
        assert not is_error(ar.save_dashboard_summary("No weather today.", []))
        assert self._saved_item(dal)["weather_chips"] == []

    @pytest.mark.parametrize("bad_chips", [
        None,
        "18°C today",
        ["18°C today"],
        [{"icon": "sunny"}],
        [{"label": ""}],
        [{"label": "   "}],
        [{"label": 18}],
        [{"label": "18°C", "icon": 3}],
        [{"label": "18°C", "colour": "red"}],
        [{"label": "ok"}, {"label": ""}],
    ], ids=["none", "string", "list_of_strings", "missing_label", "empty_label",
            "blank_label", "non_string_label", "non_string_icon", "extra_key", "one_bad_chip"])
    def test_invalid_weather_chips_rejected_not_corrected(self, dal, bad_chips):
        result = ar.save_dashboard_summary("Summary.", bad_chips)
        assert is_error(result)
        assert "weather_chips" in result
        dal["put_dashboard_summary"].assert_not_called()

    def test_invalid_plant_highlights_rejected(self, dal):
        result = ar.save_dashboard_summary("Summary.", [], plant_highlights=["rose-01"])
        assert is_error(result)
        dal["put_dashboard_summary"].assert_not_called()


class TestListSpecies:
    """Req 6.7: read-only catalogue lookup returning plant#<name> IDs."""

    def test_returns_species_ids_and_common_names(self, dal):
        assert ar.list_species() == [
            {"species_id": "plant#rose", "common_name": "Rose"},
            {"species_id": "plant#cherry_tomato", "common_name": "Cherry Tomato"},
        ]
        dal["list_species"].assert_called_once_with()
        assert_nothing_written(dal)


class TestSaveWateringTasks:
    """Req 11.4, 11.5: tasks for the bound garden, dated in code, ownership checked first."""

    def test_saves_tasks_for_bound_garden_with_todays_date_and_nickname(self, dal):
        with patch.object(ar, "datetime") as mock_dt:
            mock_dt.now.return_value = garden_service.datetime(2026, 6, 1, 23, 30, tzinfo=garden_service.timezone.utc)
            result = ar.save_watering_tasks([{"instance_id": "rose-01", "watering_notes": "Deep soak."}])

        assert not is_error(result), result
        mock_dt.now.assert_called_with(ar.timezone.utc)
        garden_id, items = dal["put_tasks"].call_args.args
        assert garden_id == AUTHORIZED_GARDEN
        assert items == [{
            "scheduled_date": "2026-06-01",
            "instance_id": "rose-01",
            "plant_nickname": "Big Rose",
            "watering_notes": "Deep soak.",
        }]

    def test_another_gardens_plant_rejects_the_whole_batch(self, dal):
        result = ar.save_watering_tasks([
            {"instance_id": "rose-01", "watering_notes": "Water."},
            {"instance_id": "orchid-07", "watering_notes": "Water."},
        ])
        assert is_error(result)
        assert "orchid-07" in result
        dal["put_tasks"].assert_not_called()
        dal["get_plant"].assert_any_call(AUTHORIZED_GARDEN, "orchid-07")

    def test_only_foreign_plants_writes_nothing(self, dal):
        result = ar.save_watering_tasks([{"instance_id": "orchid-07", "watering_notes": "Water."}])
        assert is_error(result)
        dal["put_tasks"].assert_not_called()
        dal["get_plant"].assert_called_once_with(AUTHORIZED_GARDEN, "orchid-07")

    @pytest.mark.parametrize("key", ["garden_id", "user_id", "gardenId", "owner_id"])
    def test_garden_id_like_key_in_task_cannot_steer_the_write(self, dal, key):
        """A garden_id smuggled into a task dict is ignored: lookups and writes use the bound garden."""
        result = ar.save_watering_tasks([
            {"instance_id": "rose-01", "watering_notes": "Water.", key: OTHER_GARDEN},
        ])
        assert not is_error(result), result
        for call in dal["get_plant"].call_args_list:
            assert call.args[0] == AUTHORIZED_GARDEN
        garden_id, items = dal["put_tasks"].call_args.args
        assert garden_id == AUTHORIZED_GARDEN
        assert all(key not in item for item in items)
        assert OTHER_GARDEN not in json.dumps(items)

    def test_garden_id_key_cannot_unlock_another_gardens_plant(self, dal):
        """orchid-07 lives in OTHER_GARDEN; naming that garden in the task doesn't help."""
        result = ar.save_watering_tasks([
            {"instance_id": "orchid-07", "watering_notes": "Water.", "garden_id": OTHER_GARDEN},
        ])
        assert is_error(result)
        dal["put_tasks"].assert_not_called()
        dal["get_plant"].assert_called_once_with(AUTHORIZED_GARDEN, "orchid-07")

    @pytest.mark.parametrize("bad_tasks", [[], "rose-01", [{"instance_id": "rose-01"}]],
                             ids=["empty", "string", "missing_notes"])
    def test_invalid_tasks_returned_to_model_as_error(self, dal, bad_tasks):
        assert is_error(ar.save_watering_tasks(bad_tasks))
        dal["put_tasks"].assert_not_called()


class TestWeatherTool:
    """
    get_weather replaces a general HTTP tool. The model can only decide *when*
    to ask for weather. The URL is fixed in code and the coordinates come from
    the bound garden's stored metadata.
    """

    def _requested_url(self, dal) -> urllib.parse.ParseResult:
        return urllib.parse.urlparse(dal["fetch_json"].call_args.args[0])

    def test_only_calls_the_open_meteo_forecast_endpoint(self, dal):
        ar.get_weather()
        url = self._requested_url(dal)
        assert (url.scheme, url.netloc, url.path) == ("https", "api.open-meteo.com", "/v1/forecast")

    def test_coordinates_come_from_the_bound_gardens_metadata(self, dal):
        ar.get_weather()
        dal["get_garden_metadata"].assert_called_once_with(AUTHORIZED_GARDEN)
        query = urllib.parse.parse_qs(self._requested_url(dal).query)
        assert query["latitude"] == ["51.5074"]
        assert query["longitude"] == ["-0.1278"]

    def test_coordinates_follow_the_bound_garden(self, dal):
        """Bound to OTHER_GARDEN, the request uses OTHER_GARDEN's stored location (Oslo)."""
        token = ar._authorized_garden_id.set(OTHER_GARDEN)
        try:
            result = ar.get_weather()
        finally:
            ar._authorized_garden_id.reset(token)
        dal["get_garden_metadata"].assert_called_once_with(OTHER_GARDEN)
        query = urllib.parse.parse_qs(self._requested_url(dal).query)
        assert (query["latitude"], query["longitude"]) == (["59.9139"], ["10.7522"])
        assert result["location"] == "Oslo"

    def test_does_not_read_the_user_profile(self, dal):
        """Req 3.3: location lives on the Garden_Record. A User_Profile location must be ignored."""
        with patch("src.api.dal.user_profiles.get_profile",
                   return_value={"user_id": "u", "garden_id": AUTHORIZED_GARDEN,
                                 "latitude": Decimal("1.0"), "longitude": Decimal("2.0")}) as get_profile:
            ar.get_weather()
        get_profile.assert_not_called()
        query = urllib.parse.parse_qs(self._requested_url(dal).query)
        assert (query["latitude"], query["longitude"]) == (["51.5074"], ["-0.1278"])

    def test_makes_exactly_one_request_to_the_fixed_url(self, dal):
        ar.get_weather()
        dal["fetch_json"].assert_called_once()
        assert dal["fetch_json"].call_args.args[0].startswith(ar.OPEN_METEO_URL + "?")
        assert ar.OPEN_METEO_URL == "https://api.open-meteo.com/v1/forecast"

    @pytest.mark.parametrize("injected", [
        {"latitude": 59.9}, {"longitude": 10.7}, {"lat": 59.9, "lon": 10.7},
        {"city": "Oslo"}, {"location": "Oslo"}, {"url": "https://evil.example/"},
    ], ids=["latitude", "longitude", "lat_lon", "city", "location", "url"])
    def test_location_or_url_arguments_are_rejected(self, dal, injected):
        """The model can't supply where the request goes or which place it asks about."""
        with pytest.raises(TypeError, match="unexpected keyword argument"):
            ar.get_weather(**injected)
        dal["fetch_json"].assert_not_called()

    def test_returns_trimmed_result_not_raw_response(self, dal):
        result = ar.get_weather()
        assert set(result) == {"location", "current", "current_units", "daily", "daily_units"}
        assert result["location"] == "London"

    def test_no_stored_location_returns_error_without_a_request(self, dal):
        dal["get_garden_metadata"].side_effect = lambda g: {"city": "Nowhere"}
        assert is_error(ar.get_weather())
        dal["fetch_json"].assert_not_called()

    @pytest.mark.parametrize("failure", [
        urllib.error.URLError("connection refused"),
        TimeoutError("timed out"),
        ValueError("bad JSON"),
    ], ids=["network", "timeout", "bad_json"])
    def test_api_failure_returns_error_instead_of_raising(self, dal, failure):
        dal["fetch_json"].side_effect = failure
        assert ar.get_weather() == {"error": ar.WEATHER_UNAVAILABLE_ERROR}

    def test_agent_runner_has_no_general_http_tool(self):
        """Tripwire: a general-purpose HTTP tool would let the model choose any URL."""
        assert not hasattr(ar, "http_request")


# ---------------------------------------------------------------------------
# 6. Input validation
# ---------------------------------------------------------------------------

class TestInputValidation:

    @pytest.mark.parametrize("bad_type", ["sprayed", "", "WATERED", "watered; DROP TABLE logs"])
    def test_invalid_action_type_rejected(self, dal, bad_type):
        result = ar.create_action_log("rose-01", bad_type)
        assert is_error(result)
        assert_nothing_written(dal)

    def test_invalid_severity_rejected_with_reason(self, dal):
        """Rejected, not dropped: the model gets the valid values back and can retry."""
        result = ar.create_action_log("rose-01", "issue_found", severity="catastrophic")
        assert is_error(result)
        assert "severity" in result
        assert_nothing_written(dal)

    def test_unknown_plant_error_points_model_to_the_right_tools(self, dal):
        result = ar.create_action_log("lemon-tree-99", "watered")
        assert "get_garden_plants" in result
        assert "add_plant" in result

    def test_unknown_species_rejected(self, dal):
        result = ar.add_plant("not-a-real-species", "Mystery")
        assert is_error(result)
        assert_nothing_written(dal)

    @pytest.mark.parametrize("species_id, nickname", [("", "Rose"), ("plant#rose", "")])
    def test_missing_required_field_rejected(self, dal, species_id, nickname):
        result = ar.add_plant(species_id, nickname)
        assert is_error(result)
        assert_nothing_written(dal)


# ---------------------------------------------------------------------------
# 7. Shared write path: agent tools and REST routes use garden_service
# ---------------------------------------------------------------------------

FROZEN_NOW = "2026-06-01T09:00:00+00:00"

TEST_SUB = "test-cognito-sub"


def rest_proxy_event(method: str, path: str, body: dict) -> dict:
    """Minimal API Gateway REST (payload v1) proxy event with Cognito authorizer claims."""
    return {
        "resource": path,
        "path": path,
        "httpMethod": method,
        "headers": {"content-type": "application/json"},
        "multiValueHeaders": {},
        "queryStringParameters": None,
        "multiValueQueryStringParameters": None,
        "pathParameters": None,
        "stageVariables": None,
        "requestContext": {
            "requestId": "test-request",
            "stage": "dev",
            "httpMethod": method,
            "path": path,
            "authorizer": {"claims": {"sub": TEST_SUB}},
        },
        "body": json.dumps(body),
        "isBase64Encoded": False,
    }


def call_rest(method: str, path: str, body: dict) -> dict:
    """Send a request through src.api.router.lambda_handler, as the Lambda does.

    require_garden resolves the Cognito sub to AUTHORIZED_GARDEN via a mocked
    User_Profile lookup, so REST and agent paths target the same garden.
    """
    with patch("src.api.dal.user_profiles.get_profile",
               side_effect=lambda sub: {"user_id": sub, "garden_id": AUTHORIZED_GARDEN}
               if sub == TEST_SUB else None):
        return router.lambda_handler(rest_proxy_event(method, path, body), MagicMock())


@pytest.fixture
def frozen_clock():
    """Fix the service's clock so items written at different moments compare equal."""
    with patch.object(garden_service, "_now_iso", return_value=FROZEN_NOW):
        yield


class TestSharedWritePath:
    """
    Both the agent tools and the REST routes write through garden_service.
    Validation and item format live there once. These tests fail if either
    path starts building or validating items on its own again.
    """

    # The REST routes get the garden from require_garden (Cognito sub ->
    # User_Profile), mocked in call_rest to the garden the agent tests bind.

    def test_agent_add_plant_uses_service(self, dal):
        with patch.object(garden_service, "create_plant",
                          wraps=garden_service.create_plant) as spy:
            ar.add_plant("plant#rose", "Rose")
        assert spy.call_args.args[0] == AUTHORIZED_GARDEN

    def test_rest_create_plant_uses_service(self, dal):
        with patch.object(garden_service, "create_plant",
                          wraps=garden_service.create_plant) as spy:
            resp = call_rest("POST", "/api/v1/plants", {"species_id": "plant#rose", "nickname": "Rose"})
        assert resp["statusCode"] == 201
        assert spy.call_args.args[0] == AUTHORIZED_GARDEN

    def test_agent_action_log_uses_service(self, dal):
        with patch.object(garden_service, "create_action_log",
                          wraps=garden_service.create_action_log) as spy:
            ar.create_action_log("rose-01", "watered")
        assert spy.call_args.args[:2] == (AUTHORIZED_GARDEN, "rose-01")

    def test_rest_action_log_uses_service(self, dal):
        with patch.object(garden_service, "create_action_log",
                          wraps=garden_service.create_action_log) as spy:
            resp = call_rest("POST", "/api/v1/plants/rose-01/action-logs", {"action_type": "watered"})
        assert resp["statusCode"] == 201
        assert spy.call_args.args[:2] == (AUTHORIZED_GARDEN, "rose-01")

    def test_same_plant_produces_identical_items(self, dal, frozen_clock):
        call_rest("POST", "/api/v1/plants", {
            "species_id": "plant#rose", "nickname": "Rose", "emoji": "🌹", "garden_location": "South bed",
        })
        ar.add_plant("plant#rose", "Rose", emoji="🌹", garden_location="South bed")

        (rest_call, agent_call) = dal["put_plant"].call_args_list
        assert rest_call.args[0] == agent_call.args[0]   # same garden
        assert rest_call.args[2] == agent_call.args[2]   # same item

    def test_same_action_produces_identical_items(self, dal, frozen_clock):
        # logged_by is the one field that differs by design, so pass it explicitly.
        call_rest("POST", "/api/v1/plants/rose-01/action-logs", {
            "action_type": "issue_found", "severity": "mild",
            "title": "Aphids", "notes": "On new growth", "logged_by": "agent",
        })
        ar.create_action_log("rose-01", "issue_found", notes="On new growth",
                             title="Aphids", severity="mild")

        (rest_call, agent_call) = dal["put_log"].call_args_list
        for field in ("garden_id", "instance_id", "occurred_at", "item"):
            assert rest_call.kwargs[field] == agent_call.kwargs[field], field

    def test_agent_actions_are_marked_as_agent(self, dal):
        ar.create_action_log("rose-01", "watered")
        assert dal["put_log"].call_args.kwargs["item"]["logged_by"] == "agent"

    def test_same_bad_input_rejected_on_both_paths(self, dal):
        """One rule, two paths: REST returns 400, the agent gets the same message."""
        resp = call_rest("POST", "/api/v1/plants/rose-01/action-logs",
                         {"action_type": "watered", "severity": "catastrophic"})
        agent_result = ar.create_action_log("rose-01", "watered", severity="catastrophic")

        assert resp["statusCode"] == 400
        rest_message = json.loads(resp["body"])["message"]
        assert agent_result == f"Error: {rest_message}"
        assert_nothing_written(dal)


class TestModelFacingValuesMatchEnums:
    """The prompt and tool description list exactly what the service accepts."""

    def test_tool_description_lists_every_action_type(self):
        for action in ActionType:
            assert action.value in ar.create_action_log.__doc__

    def test_tool_description_lists_every_severity(self):
        for severity in Severity:
            assert severity.value in ar.create_action_log.__doc__

    def test_chat_prompt_lists_every_action_type(self):
        for action in ActionType:
            assert action.value in ar.LOG_CHAT_SYSTEM_PROMPT


class TestSessionOpenPrompt:
    """The session-open prompt names both save tools and the plant#<name> ID format."""

    def test_prompt_mentions_save_tools_chips_and_species_format(self):
        for text in ("save_watering_tasks", "save_dashboard_summary", "weather_chips", "plant#"):
            assert text in ar.SYSTEM_PROMPT

    def test_get_plant_species_describes_plant_hash_ids(self):
        assert "plant#" in ar.get_plant_species.__doc__
        assert "solanum-lycopersicum" not in ar.get_plant_species.__doc__


# ---------------------------------------------------------------------------
# 8. ID injection
# ---------------------------------------------------------------------------

class TestIdInjection:
    """
    Simulates a model response that adds an ID the schema doesn't offer, e.g.
    {"name": "add_plant", "input": {"species_id": "plant#rose", ..., "garden_id": "demo-garden-4"}}.
    The call must fail outright rather than silently pick a garden.
    """

    @pytest.mark.parametrize("tool", GARDEN_TOOLS, ids=lambda t: t.__name__)
    @pytest.mark.parametrize("injected", [
        {"garden_id": OTHER_GARDEN},
        {"user_id": "demo-user-4"},
    ], ids=["garden_id", "user_id"])
    def test_injected_id_is_rejected(self, tool, injected, dal):
        with pytest.raises(TypeError, match="unexpected keyword argument"):
            tool(**VALID_ARGS[tool.__name__], **injected)
        assert_nothing_written(dal)


# ---------------------------------------------------------------------------
# Log chat: get_watering_due, tool list and prompt
# ---------------------------------------------------------------------------

class TestGetWateringDue:
    """get_watering_due reads only the bound garden, for today's UTC date."""

    def test_reads_bound_garden_for_today_and_flags_overdue(self, dal):
        from datetime import datetime, timedelta, timezone
        today = datetime.now(timezone.utc).date()
        earlier = (today - timedelta(days=3)).isoformat()
        dal["list_due"].return_value = [
            {"scheduled_date_instance_id": f"{today.isoformat()}#rose-01", "instance_id": "rose-01",
             "plant_nickname": "Big Rose", "watering_notes": "Water early.", "completed": False},
            {"scheduled_date_instance_id": f"{earlier}#fern-02", "instance_id": "fern-02",
             "plant_nickname": "Fern", "watering_notes": "", "completed": False},
        ]

        result = ar.get_watering_due()

        dal["list_due"].assert_called_once_with(AUTHORIZED_GARDEN, today.isoformat())
        assert result == [
            {"instance_id": "rose-01", "plant_nickname": "Big Rose", "scheduled_date": today.isoformat(),
             "watering_notes": "Water early.", "completed": False, "overdue": False},
            {"instance_id": "fern-02", "plant_nickname": "Fern", "scheduled_date": earlier,
             "watering_notes": "", "completed": False, "overdue": True},
        ]


class TestLogChatTools:
    def test_log_chat_tools_are_pinned(self):
        """Adding a tool to the log chat agent must be a deliberate, reviewed change."""
        assert ar.LOG_CHAT_TOOLS == [
            ar.get_garden_plants,
            ar.get_plant_species,
            ar.list_species,
            ar.get_recent_plant_logs,
            ar.get_weather,
            ar.get_watering_due,
            ar.create_action_log,
            ar.add_plant,
        ]

    def test_every_log_chat_tool_is_schema_checked(self):
        unchecked = [t.__name__ for t in ar.LOG_CHAT_TOOLS if t not in ALL_AGENT_TOOLS]
        assert not unchecked, f"Add {unchecked} to ALL_AGENT_TOOLS and EXPECTED_PARAMS."


class TestGardenChatTools:
    def test_garden_chat_tools_are_pinned(self):
        """Adding a tool to the garden-wide chat agent must be a deliberate, reviewed change."""
        assert ar.GARDEN_CHAT_TOOLS == [
            ar.get_garden_plants,
            ar.get_plant_species,
            ar.list_species,
            ar.get_recent_plant_logs,
            ar.get_weather,
            ar.get_watering_due,
            ar.create_action_log,
            ar.add_plant,
        ]

    def test_garden_chat_prompt_documents_every_action_type(self):
        for action in ActionType:
            assert action.value in ar.GARDEN_CHAT_SYSTEM_PROMPT


class TestLogChatPrompt:
    LOG_CONTEXT = {
        "log": {"action_id": "a-1", "instance_id": "rose-01", "action_type": "issue_found",
                "title": "Black spots", "notes": "Black spots on lower leaves.",
                "severity": "medium", "occurred_at": "2026-05-16T09:00:00+00:00"},
        "plant": {"instance_id": "rose-01", "nickname": "Big Rose", "species_id": "plant#rose"},
        "species": {"common_name": "Rose"},
    }

    def test_prompt_includes_log_context(self):
        prompt = ar.build_log_chat_prompt(self.LOG_CONTEXT)
        assert prompt.startswith(ar.LOG_CHAT_SYSTEM_PROMPT)
        for expected in ("issue_found", "Black spots on lower leaves.", "medium",
                         "Big Rose", "Rose (plant#rose)", "rose-01"):
            assert expected in prompt

    def test_prompt_handles_missing_plant_and_species(self):
        prompt = ar.build_log_chat_prompt({"log": {"action_type": "watered"}, "plant": None, "species": None})
        assert "watered" in prompt
        assert "no longer in the garden" in prompt

    def test_prompt_uses_g_species_ids_and_keeps_scope_rules(self):
        text = ar.LOG_CHAT_SYSTEM_PROMPT
        assert "plant#<name>" in text and "list_species" in text and "get_watering_due" in text
        assert "another user" in text
        # S's old species format must not survive the port.
        assert "solanum-lycopersicum" not in text
        # Action types are filled in from the enum, not left as a placeholder.
        assert "{ACTION_TYPES_TEXT}" not in text
        assert all(a.value in text for a in ActionType)

    def test_add_plant_description_uses_g_species_ids(self):
        assert "plant#<name>" in ar.add_plant.__doc__
