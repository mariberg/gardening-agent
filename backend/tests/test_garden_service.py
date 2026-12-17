"""
Tests for src/api/services/garden_service.py.

This is the one place plant and action-log writes are validated and built.
Both the REST routes and the agent tools call it (see
test_garden_tool_guardrails.py::TestSharedWritePath), so every rule here
applies to both paths.

Rule for bad input: reject with ApiError and a clear message. Never write a
partial or "corrected" item.
"""

from datetime import datetime, timezone
from decimal import Decimal
from unittest.mock import patch

import pytest

from src.api.dal import garden_data, species as species_dal, watering_schedule
from src.api.errors import ApiError
from src.api.services import garden_service

GARDEN = "demo-garden-1"
NOW = "2026-06-01T09:00:00+00:00"


@pytest.fixture
def dal():
    """Fake DAL: one plant (rose-01) in GARDEN, one species (plant#rose)."""
    with patch.object(garden_data, "get_plant",
                      side_effect=lambda g, i: {"instance_id": i, "nickname": "Big Rose"}
                      if (g, i) == (GARDEN, "rose-01") else None) as get_plant, \
         patch.object(garden_data, "put_plant") as put_plant, \
         patch.object(garden_data, "put_log") as put_log, \
         patch.object(garden_data, "update_plant_fields") as update_plant_fields, \
         patch.object(watering_schedule, "list_due", return_value=[]) as list_due, \
         patch.object(watering_schedule, "mark_completed") as mark_completed, \
         patch.object(species_dal, "get_species",
                      side_effect=lambda s: {"common_name": "Rose"} if s == "plant#rose" else None), \
         patch.object(garden_service, "_now_iso", return_value=NOW):
        yield {"get_plant": get_plant, "put_plant": put_plant, "put_log": put_log,
               "update_plant_fields": update_plant_fields, "list_due": list_due,
               "mark_completed": mark_completed}


def assert_rejected(call, status: int, fragment: str):
    with pytest.raises(ApiError) as exc_info:
        call()
    assert exc_info.value.status_code == status
    assert fragment in exc_info.value.message
    return exc_info.value


# ---------------------------------------------------------------------------
# create_plant
# ---------------------------------------------------------------------------

class TestCreatePlant:

    def test_minimal_plant_item_format(self, dal):
        created = garden_service.create_plant(GARDEN, "plant#rose", "Rose")
        garden_id, instance_id, item = dal["put_plant"].call_args.args
        assert garden_id == GARDEN
        assert instance_id == created.instance_id
        # Optional fields that weren't given are absent, not stored as null.
        assert item == {
            "species_id": "plant#rose",
            "nickname": "Rose",
            "planted_at": NOW,
            "status": "thriving",
            "updated_at": NOW,
        }

    def test_optional_fields_stored_when_given(self, dal):
        garden_service.create_plant(GARDEN, "plant#rose", "Rose", emoji="🌹",
                                    garden_location="South bed", planted_at="2026-04-01")
        item = dal["put_plant"].call_args.args[2]
        assert item["emoji"] == "🌹"
        assert item["garden_location"] == "South bed"
        assert item["planted_at"] == "2026-04-01"

    @pytest.mark.parametrize("planted_at, expected", [
        # Planted today: first watering is one cycle away.
        ("2026-06-01T09:00:00+00:00", "2026-06-04"),
        # Planted long ago: the computed date is in the past, so it is due today.
        ("2026-04-01", "2026-06-01"),
    ])
    def test_next_watering_date_from_species_frequency(self, dal, planted_at, expected):
        species = {"common_name": "Rose", "watering_frequency_days": Decimal("3")}
        with patch.object(species_dal, "get_species", return_value=species), \
             patch.object(garden_service, "datetime", wraps=datetime) as dt:
            dt.now.return_value = datetime(2026, 6, 1, 9, tzinfo=timezone.utc)
            garden_service.create_plant(GARDEN, "plant#rose", "Rose", planted_at=planted_at)
        assert dal["put_plant"].call_args.args[2]["next_watering_date"] == expected

    @pytest.mark.parametrize("frequency", [None, 0, "often"])
    def test_no_next_watering_date_without_usable_frequency(self, dal, frequency):
        species = {"common_name": "Rose", "watering_frequency_days": frequency}
        with patch.object(species_dal, "get_species", return_value=species):
            garden_service.create_plant(GARDEN, "plant#rose", "Rose")
        assert "next_watering_date" not in dal["put_plant"].call_args.args[2]

    @pytest.mark.parametrize("species_id, nickname, missing", [
        (None, "Rose", "species_id"),
        ("plant#rose", None, "nickname"),
        ("", "", "species_id"),
    ])
    def test_missing_required_field(self, dal, species_id, nickname, missing):
        assert_rejected(lambda: garden_service.create_plant(GARDEN, species_id, nickname), 400, missing)
        dal["put_plant"].assert_not_called()

    def test_unknown_species(self, dal):
        err = assert_rejected(lambda: garden_service.create_plant(GARDEN, "plant#lemon", "Lemon"),
                              400, "not found")
        assert "plant#<name>" in err.message
        dal["put_plant"].assert_not_called()

    @pytest.mark.parametrize("bad", ["rose", "lemon-tree", "Plant#rose", "plant#", "plant# rose", 42])
    def test_malformed_species_id_rejected_not_corrected(self, dal, bad):
        err = assert_rejected(lambda: garden_service.create_plant(GARDEN, bad, "Rose"), 400, "species_id")
        assert "plant#<name>" in err.message
        dal["put_plant"].assert_not_called()

    @pytest.mark.parametrize("bad", ["yesterday", "01/04/2026", "2026-13-01", 20260401])
    def test_malformed_planted_at(self, dal, bad):
        assert_rejected(lambda: garden_service.create_plant(GARDEN, "plant#rose", "Rose", planted_at=bad),
                        400, "planted_at")
        dal["put_plant"].assert_not_called()


# ---------------------------------------------------------------------------
# create_action_log
# ---------------------------------------------------------------------------

class TestCreateActionLog:

    def test_minimal_log_item_format(self, dal):
        created = garden_service.create_action_log(GARDEN, "rose-01", "watered")
        kwargs = dal["put_log"].call_args.kwargs
        assert kwargs["garden_id"] == GARDEN
        assert kwargs["instance_id"] == "rose-01"
        assert kwargs["occurred_at"] == NOW
        assert kwargs["action_id"] == created.action_id
        assert kwargs["item"] == {
            "action_type": "watered",
            "logged_by": "user",
            "is_draft": False,
            "image_refs": [],
            "resolved": False,
        }

    def test_optional_fields_stored_when_given(self, dal):
        garden_service.create_action_log(
            GARDEN, "rose-01", "issue_found", title="Aphids", notes="On new growth",
            severity="moderate", logged_by="agent", occurred_at="2026-05-30T18:00:00Z",
        )
        kwargs = dal["put_log"].call_args.kwargs
        assert kwargs["occurred_at"] == "2026-05-30T18:00:00Z"
        assert kwargs["item"]["severity"] == "moderate"
        assert kwargs["item"]["logged_by"] == "agent"
        assert kwargs["item"]["title"] == "Aphids"

    def test_returns_plant_record(self, dal):
        created = garden_service.create_action_log(GARDEN, "rose-01", "watered")
        assert created.plant["nickname"] == "Big Rose"

    def test_plant_not_in_garden(self, dal):
        assert_rejected(lambda: garden_service.create_action_log(GARDEN, "orchid-07", "watered"),
                        404, "not found")
        dal["put_log"].assert_not_called()

    @pytest.mark.parametrize("bad", [None, ""])
    def test_missing_instance_id(self, dal, bad):
        assert_rejected(lambda: garden_service.create_action_log(GARDEN, bad, "watered"), 400, "instance_id")
        dal["put_log"].assert_not_called()

    def test_plant_lookup_uses_given_garden(self, dal):
        """A plant ID is only valid within the garden the caller passed in."""
        with pytest.raises(ApiError):
            garden_service.create_action_log("demo-garden-4", "rose-01", "watered")
        dal["get_plant"].assert_called_once_with("demo-garden-4", "rose-01")

    @pytest.mark.parametrize("field, kwargs", [
        ("action_type", {"action_type": None}),
        ("action_type", {"action_type": "sprayed"}),
        ("action_type", {"action_type": "WATERED"}),
        ("severity", {"action_type": "issue_found", "severity": "catastrophic"}),
        ("logged_by", {"action_type": "watered", "logged_by": "robot"}),
        ("occurred_at", {"action_type": "watered", "occurred_at": "last tuesday"}),
        ("is_draft", {"action_type": "watered", "is_draft": "yes"}),
        ("resolved", {"action_type": "watered", "resolved": 1}),
    ])
    def test_invalid_input_rejected_not_dropped(self, dal, field, kwargs):
        assert_rejected(lambda: garden_service.create_action_log(GARDEN, "rose-01", **kwargs), 400, field)
        dal["put_log"].assert_not_called()

    def test_plant_check_runs_before_field_checks(self, dal):
        """An unknown plant is reported as 404 even when other fields are also bad."""
        assert_rejected(lambda: garden_service.create_action_log(GARDEN, "orchid-07", "sprayed"),
                        404, "not found")


# ---------------------------------------------------------------------------
# update_action_log
# ---------------------------------------------------------------------------

LOG_SK = f"LOG#rose-01#{NOW}#log-01"
EXISTING_LOG = {
    "garden_id": GARDEN,
    "sort_key": LOG_SK,
    "entity_type": "log",
    "action_id": "log-01",
    "instance_id": "rose-01",
    "occurred_at": NOW,
    "action_type": "watered",
    "is_draft": True,
    "image_refs": [],
}


@pytest.fixture
def log_dal():
    """Fake DAL: one action log (log-01) in GARDEN."""
    with patch.object(garden_data, "get_log_by_id",
                      side_effect=lambda g, a: dict(EXISTING_LOG)
                      if (g, a) == (GARDEN, "log-01") else None) as get_log, \
         patch.object(garden_data, "update_log_fields") as update:
        yield {"get_log_by_id": get_log, "update_log_fields": update}


class TestUpdateActionLog:

    def test_updates_is_draft(self, log_dal):
        updated = garden_service.update_action_log(GARDEN, "log-01", is_draft=False)
        log_dal["update_log_fields"].assert_called_once_with(GARDEN, LOG_SK, {"is_draft": False})
        assert updated == {**EXISTING_LOG, "is_draft": False}

    def test_updates_image_refs(self, log_dal):
        updated = garden_service.update_action_log(GARDEN, "log-01", image_refs=["a.jpg", "b.jpg"])
        log_dal["update_log_fields"].assert_called_once_with(
            GARDEN, LOG_SK, {"image_refs": ["a.jpg", "b.jpg"]})
        assert updated["image_refs"] == ["a.jpg", "b.jpg"]
        assert updated["is_draft"] is True

    def test_updates_both_fields(self, log_dal):
        garden_service.update_action_log(GARDEN, "log-01", is_draft=False, image_refs=[])
        log_dal["update_log_fields"].assert_called_once_with(
            GARDEN, LOG_SK, {"is_draft": False, "image_refs": []})

    def test_log_not_in_garden(self, log_dal):
        assert_rejected(lambda: garden_service.update_action_log("demo-garden-4", "log-01", is_draft=False),
                        404, "not found")
        log_dal["get_log_by_id"].assert_called_once_with("demo-garden-4", "log-01")
        log_dal["update_log_fields"].assert_not_called()

    def test_unknown_log(self, log_dal):
        assert_rejected(lambda: garden_service.update_action_log(GARDEN, "log-99", is_draft=False),
                        404, "not found")
        log_dal["update_log_fields"].assert_not_called()

    def test_no_fields_given(self, log_dal):
        assert_rejected(lambda: garden_service.update_action_log(GARDEN, "log-01"), 400, "is_draft")
        log_dal["update_log_fields"].assert_not_called()

    @pytest.mark.parametrize("field, kwargs", [
        ("is_draft", {"is_draft": "false"}),
        ("is_draft", {"is_draft": 0}),
        ("is_draft", {"is_draft": None}),
        ("image_refs", {"image_refs": "a.jpg"}),
        ("image_refs", {"image_refs": ["a.jpg", 3]}),
        ("image_refs", {"image_refs": None}),
        ("image_refs", {"is_draft": False, "image_refs": {"a": 1}}),
    ])
    def test_invalid_input_rejected_not_corrected(self, log_dal, field, kwargs):
        assert_rejected(lambda: garden_service.update_action_log(GARDEN, "log-01", **kwargs), 400, field)
        log_dal["update_log_fields"].assert_not_called()

    @pytest.mark.parametrize("bad", [None, "", 7])
    def test_missing_action_id(self, log_dal, bad):
        assert_rejected(lambda: garden_service.update_action_log(GARDEN, bad, is_draft=False),
                        400, "action_id")
        log_dal["get_log_by_id"].assert_not_called()
        log_dal["update_log_fields"].assert_not_called()

    def test_only_is_draft_and_image_refs_accepted(self, log_dal):
        with pytest.raises(TypeError):
            garden_service.update_action_log(GARDEN, "log-01", notes="changed")
        log_dal["update_log_fields"].assert_not_called()


# ---------------------------------------------------------------------------
# bulk_log_watering
# ---------------------------------------------------------------------------

TODAY = "2026-06-01"
BULK_PLANTS = {
    "rose-01": {"instance_id": "rose-01", "species_id": "plant#rose"},
    "basil-02": {"instance_id": "basil-02", "species_id": "plant#basil"},
}
BULK_SPECIES = {
    "plant#rose": {"common_name": "Rose", "watering_frequency_days": Decimal("3")},
    "plant#basil": {"common_name": "Basil"},  # no watering frequency
}


@pytest.fixture
def bulk_dal():
    """Fake DAL: two plants in GARDEN; only rose-01 has a task today."""
    from src.api.dal import watering_schedule
    with patch.object(garden_data, "get_plant",
                      side_effect=lambda g, i: dict(BULK_PLANTS[i])
                      if g == GARDEN and i in BULK_PLANTS else None), \
         patch.object(garden_data, "put_log") as put_log, \
         patch.object(garden_data, "update_plant_fields") as update_plant, \
         patch.object(species_dal, "get_species", side_effect=lambda s: BULK_SPECIES.get(s)), \
         patch.object(watering_schedule, "list_due", return_value=[
             {"scheduled_date_instance_id": f"{TODAY}#rose-01", "completed": False},
             {"scheduled_date_instance_id": "2026-05-30#basil-02", "completed": False},
         ]) as list_due, \
         patch.object(watering_schedule, "mark_completed") as mark_completed, \
         patch.object(garden_service, "_now_iso", return_value=NOW), \
         patch.object(garden_service, "_today", return_value=TODAY):
        yield {"put_log": put_log, "update_plant_fields": update_plant,
               "list_due": list_due, "mark_completed": mark_completed}


def assert_nothing_written(d):
    d["put_log"].assert_not_called()
    d["update_plant_fields"].assert_not_called()
    d["mark_completed"].assert_not_called()


class TestBulkLogWatering:

    def test_writes_logs_tasks_and_plant_fields(self, bulk_dal):
        result = garden_service.bulk_log_watering(
            GARDEN, ["rose-01", "basil-02"], notes="Morning round", user_id="user-1")

        assert result["logged_count"] == 2
        assert [c["instance_id"] for c in result["created"]] == ["rose-01", "basil-02"]
        assert all(c["action_type"] == "watered" and c["occurred_at"] == NOW
                   for c in result["created"])

        logs = [c.kwargs for c in bulk_dal["put_log"].call_args_list]
        assert [l["action_id"] for l in logs] == [c["action_id"] for c in result["created"]]
        # Same item format as create_action_log.
        assert logs[0]["item"] == {
            "action_type": "watered", "notes": "Morning round", "logged_by": "user",
            "is_draft": False, "image_refs": [], "resolved": False,
        }

        # Only today's task for rose-01 exists, so only it is completed.
        bulk_dal["mark_completed"].assert_called_once_with(
            GARDEN, f"{TODAY}#rose-01", completed_by="user-1", completed_at=NOW)

        bulk_dal["update_plant_fields"].assert_any_call(
            GARDEN, "rose-01", {"last_watered_at": NOW, "next_watering_date": "2026-06-04"})
        # Basil has no frequency: last_watered_at only, no guessed next date.
        bulk_dal["update_plant_fields"].assert_any_call(
            GARDEN, "basil-02", {"last_watered_at": NOW})

    def test_next_date_from_occurred_at(self, bulk_dal):
        garden_service.bulk_log_watering(GARDEN, ["rose-01"], occurred_at="2026-05-30T18:00:00Z")
        assert bulk_dal["put_log"].call_args.kwargs["occurred_at"] == "2026-05-30T18:00:00Z"
        bulk_dal["update_plant_fields"].assert_called_once_with(
            GARDEN, "rose-01",
            {"last_watered_at": "2026-05-30T18:00:00Z", "next_watering_date": "2026-06-02"})

    def test_foreign_instance_rejected_and_nothing_written(self, bulk_dal):
        err = assert_rejected(
            lambda: garden_service.bulk_log_watering(GARDEN, ["rose-01", "orchid-07"]),
            400, "orchid-07")
        assert err.error == "unrecognised_instance_ids"
        assert_nothing_written(bulk_dal)

    def test_other_gardens_plants_rejected(self, bulk_dal):
        assert_rejected(lambda: garden_service.bulk_log_watering("demo-garden-4", ["rose-01"]),
                        400, "rose-01")
        assert_nothing_written(bulk_dal)

    @pytest.mark.parametrize("bad", [None, [], "rose-01", ["rose-01", 3], [""]])
    def test_bad_instance_ids(self, bulk_dal, bad):
        assert_rejected(lambda: garden_service.bulk_log_watering(GARDEN, bad), 400, "instance_ids")
        assert_nothing_written(bulk_dal)

    @pytest.mark.parametrize("field, kwargs", [
        ("occurred_at", {"occurred_at": "yesterday"}),
        ("occurred_at", {"occurred_at": 1717232400}),
        ("logged_by", {"logged_by": "robot"}),
    ])
    def test_invalid_input_rejected(self, bulk_dal, field, kwargs):
        assert_rejected(lambda: garden_service.bulk_log_watering(GARDEN, ["rose-01"], **kwargs),
                        400, field)
        assert_nothing_written(bulk_dal)


# ---------------------------------------------------------------------------
# save_watering_tasks
# ---------------------------------------------------------------------------

TASK_PLANTS = {
    "rose-01": {"instance_id": "rose-01", "nickname": "Big Rose", "species_id": "plant#rose"},
    "basil-02": {"instance_id": "basil-02", "nickname": "Basil", "species_id": "plant#basil"},
}


@pytest.fixture
def task_dal():
    """Fake DAL: two plants in GARDEN; put_tasks recorded."""
    from src.api.dal import watering_schedule
    with patch.object(garden_data, "get_plant",
                      side_effect=lambda g, i: dict(TASK_PLANTS[i])
                      if g == GARDEN and i in TASK_PLANTS else None), \
         patch.object(watering_schedule, "put_tasks") as put_tasks, \
         patch.object(garden_service, "_today", return_value=TODAY):
        yield {"put_tasks": put_tasks}


class TestSaveWateringTasks:

    def test_builds_items_from_plants_and_today(self, task_dal):
        result = garden_service.save_watering_tasks(GARDEN, [
            {"instance_id": "rose-01", "watering_notes": "Water deeply, hot day."},
            {"instance_id": "basil-02", "watering_notes": ""},
        ])

        task_dal["put_tasks"].assert_called_once_with(GARDEN, [
            {"scheduled_date": TODAY, "instance_id": "rose-01",
             "plant_nickname": "Big Rose", "watering_notes": "Water deeply, hot day."},
            {"scheduled_date": TODAY, "instance_id": "basil-02",
             "plant_nickname": "Basil", "watering_notes": ""},
        ])
        assert result == {"saved_count": 2, "scheduled_date": TODAY,
                          "instance_ids": ["rose-01", "basil-02"]}

    def test_explicit_today_and_model_fields_ignored(self, task_dal):
        # Date and nickname always come from code, not from the model's input.
        garden_service.save_watering_tasks(GARDEN, [
            {"instance_id": "rose-01", "watering_notes": "n",
             "scheduled_date": "2030-01-01", "plant_nickname": "Fake"},
        ], today="2026-06-02")
        (item,) = task_dal["put_tasks"].call_args.args[1]
        assert item == {"scheduled_date": "2026-06-02", "instance_id": "rose-01",
                        "plant_nickname": "Big Rose", "watering_notes": "n"}

    def test_foreign_instance_404_and_nothing_written(self, task_dal):
        err = assert_rejected(lambda: garden_service.save_watering_tasks(GARDEN, [
            {"instance_id": "rose-01", "watering_notes": "n"},
            {"instance_id": "orchid-07", "watering_notes": "n"},
        ]), 404, "orchid-07")
        assert err.error == "not_found"
        task_dal["put_tasks"].assert_not_called()

    def test_other_gardens_plants_rejected(self, task_dal):
        assert_rejected(lambda: garden_service.save_watering_tasks(
            "demo-garden-4", [{"instance_id": "rose-01", "watering_notes": "n"}]), 404, "rose-01")
        task_dal["put_tasks"].assert_not_called()

    @pytest.mark.parametrize("bad, fragment", [
        (None, "tasks"),
        ([], "tasks"),
        ({"instance_id": "rose-01", "watering_notes": "n"}, "tasks"),
        (["rose-01"], "tasks[0]"),
        ([{"watering_notes": "n"}], "instance_id"),
        ([{"instance_id": "", "watering_notes": "n"}], "instance_id"),
        ([{"instance_id": 7, "watering_notes": "n"}], "instance_id"),
        ([{"instance_id": "rose-01"}], "watering_notes"),
        ([{"instance_id": "rose-01", "watering_notes": None}], "watering_notes"),
        ([{"instance_id": "rose-01", "watering_notes": 3}], "watering_notes"),
        ([{"instance_id": "rose-01", "watering_notes": "a"},
          {"instance_id": "rose-01", "watering_notes": "b"}], "more than once"),
    ])
    def test_invalid_shape_400_and_nothing_written(self, task_dal, bad, fragment):
        assert_rejected(lambda: garden_service.save_watering_tasks(GARDEN, bad), 400, fragment)
        task_dal["put_tasks"].assert_not_called()


# ---------------------------------------------------------------------------
# get_log_for_chat
# ---------------------------------------------------------------------------

CHAT_LOG = {
    "garden_id": GARDEN, "sort_key": f"LOG#rose-01#{NOW}#log-1", "action_id": "log-1",
    "instance_id": "rose-01", "action_type": "pest_spotted", "notes": "Aphids", "severity": "high",
}


@pytest.fixture
def chat_dal():
    with patch.object(garden_data, "get_log_by_id",
                      side_effect=lambda g, a: dict(CHAT_LOG)
                      if (g, a) == (GARDEN, "log-1") else None), \
         patch.object(garden_data, "get_plant",
                      side_effect=lambda g, i: dict(TASK_PLANTS[i])
                      if g == GARDEN and i in TASK_PLANTS else None) as get_plant, \
         patch.object(species_dal, "get_species",
                      side_effect=lambda s: {"plant_id": s, "common_name": "Rose"}
                      if s == "plant#rose" else None) as get_species:
        yield {"get_plant": get_plant, "get_species": get_species}


class TestGetLogForChat:

    def test_returns_log_plant_and_species(self, chat_dal):
        result = garden_service.get_log_for_chat(GARDEN, "log-1")
        assert result == {
            "log": CHAT_LOG,
            "plant": TASK_PLANTS["rose-01"],
            "species": {"plant_id": "plant#rose", "common_name": "Rose"},
        }
        chat_dal["get_plant"].assert_called_once_with(GARDEN, "rose-01")

    def test_log_not_in_garden(self, chat_dal):
        assert_rejected(lambda: garden_service.get_log_for_chat("demo-garden-4", "log-1"),
                        404, "log-1")

    def test_unknown_log(self, chat_dal):
        assert_rejected(lambda: garden_service.get_log_for_chat(GARDEN, "nope"), 404, "nope")

    @pytest.mark.parametrize("bad", [None, ""])
    def test_missing_action_id(self, chat_dal, bad):
        assert_rejected(lambda: garden_service.get_log_for_chat(GARDEN, bad), 400, "action_id")
        chat_dal["get_plant"].assert_not_called()

    def test_missing_plant_tolerated(self, chat_dal):
        chat_dal["get_plant"].side_effect = lambda g, i: None
        result = garden_service.get_log_for_chat(GARDEN, "log-1")
        assert result["log"] == CHAT_LOG
        assert result["plant"] is None and result["species"] is None
        chat_dal["get_species"].assert_not_called()

    def test_missing_species_tolerated(self, chat_dal):
        chat_dal["get_plant"].side_effect = lambda g, i: {**TASK_PLANTS["rose-01"],
                                                          "species_id": "plant#gone"}
        result = garden_service.get_log_for_chat(GARDEN, "log-1")
        assert result["plant"]["nickname"] == "Big Rose"
        assert result["species"] is None


# ---------------------------------------------------------------------------
# Error codes (design: Error Handling table)
# ---------------------------------------------------------------------------

class TestErrorCodes:
    """REST routes return ApiError.error as the response code, so it must be stable."""

    @pytest.mark.parametrize("call, status, code", [
        (lambda: garden_service.create_plant(GARDEN, None, "Rose"), 400, "missing_field"),
        (lambda: garden_service.create_plant(GARDEN, "rose", "Rose"), 400, "invalid_param"),
        (lambda: garden_service.create_plant(GARDEN, "plant#rose", "Rose", planted_at="x"),
         400, "invalid_param"),
        (lambda: garden_service.create_action_log(GARDEN, "orchid-07", "watered"), 404, "not_found"),
        (lambda: garden_service.create_action_log(GARDEN, "rose-01", None), 400, "missing_field"),
        (lambda: garden_service.create_action_log(GARDEN, "rose-01", "sprayed"), 400, "invalid_enum"),
        (lambda: garden_service.create_action_log(GARDEN, "rose-01", "watered", is_draft="yes"),
         400, "invalid_param"),
    ])
    def test_plant_and_log_codes(self, dal, call, status, code):
        with pytest.raises(ApiError) as exc_info:
            call()
        assert (exc_info.value.status_code, exc_info.value.error) == (status, code)

    @pytest.mark.parametrize("kwargs, status, code", [
        ({"action_id": "log-99", "is_draft": False}, 404, "not_found"),
        ({"action_id": "log-01"}, 400, "missing_field"),
        ({"action_id": "log-01", "is_draft": "no"}, 400, "invalid_param"),
        ({"action_id": "log-01", "image_refs": "a.jpg"}, 400, "invalid_param"),
    ])
    def test_update_action_log_codes(self, log_dal, kwargs, status, code):
        with pytest.raises(ApiError) as exc_info:
            garden_service.update_action_log(GARDEN, **kwargs)
        assert (exc_info.value.status_code, exc_info.value.error) == (status, code)

    @pytest.mark.parametrize("kwargs, code", [
        ({"instance_ids": []}, "missing_instance_ids"),
        ({"instance_ids": ["rose-01"], "logged_by": "robot"}, "invalid_enum"),
        ({"instance_ids": ["rose-01"], "occurred_at": "yesterday"}, "invalid_param"),
    ])
    def test_bulk_log_watering_codes(self, bulk_dal, kwargs, code):
        with pytest.raises(ApiError) as exc_info:
            garden_service.bulk_log_watering(GARDEN, **kwargs)
        assert (exc_info.value.status_code, exc_info.value.error) == (400, code)

    @pytest.mark.parametrize("tasks, code", [
        ([], "invalid_param"),
        ([{"watering_notes": "n"}], "missing_field"),
    ])
    def test_save_watering_tasks_codes(self, task_dal, tasks, code):
        with pytest.raises(ApiError) as exc_info:
            garden_service.save_watering_tasks(GARDEN, tasks)
        assert (exc_info.value.status_code, exc_info.value.error) == (400, code)

    def test_get_log_for_chat_code(self, chat_dal):
        with pytest.raises(ApiError) as exc_info:
            garden_service.get_log_for_chat(GARDEN, "nope")
        assert (exc_info.value.status_code, exc_info.value.error) == (404, "not_found")
