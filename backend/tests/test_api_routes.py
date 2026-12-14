"""Route tests through the real Lambda entry point (``router.lambda_handler`` →
``app.resolve``) using synthetic API Gateway REST events with Cognito claims.

Covers the ported plant, action-log, watering and care-instruction endpoints:
status codes, response shapes and the main 400/404 cases. The DAL is mocked by
the ``dal`` fixture (conftest.py); ``garden_service`` runs for real on top of
it, so these tests also check that invalid input causes no writes.

The users endpoints are covered in test_dashboard_users_routes.py.

Requirements: 7.1–7.5, 8.1–8.5, 10.1, 14.3
"""
from datetime import date, datetime, timedelta, timezone
from unittest.mock import patch

import pytest

from conftest import ROUTE_TEST_GARDEN as GARDEN, ROUTE_TEST_SUB as SUB

PLANT_FIELDS = {
    "instance_id", "species_id", "nickname", "emoji", "species_common_name",
    "species_latin_name", "garden_location", "planted_at", "status",
    "status_label", "next_watering_date", "sun_requirement", "updated_at",
}
LOG_FIELDS = {
    "action_id", "instance_id", "action_type", "title", "notes", "severity",
    "logged_by", "occurred_at", "is_draft", "image_refs", "resolved",
}
ROSE = {
    "plant_id": "plant#rose",
    "common_name": "Rose",
    "scientific_name": "Rosa",
    "sunlight_requirement": "full_sun",
    "watering_frequency_days": 3,
}


def _plant(iid="p-1", **extra):
    return {
        "garden_id": GARDEN,
        "sort_key": f"PLANT#{iid}",
        "species_id": "plant#rose",
        "nickname": "Rosie",
        "status": "needs_attention",
        **extra,
    }


def _log(action_id="a-1", **extra):
    return {
        "garden_id": GARDEN,
        "sort_key": f"LOG#2024-06-01T10:00:00+00:00#{action_id}",
        "action_id": action_id,
        "instance_id": "p-1",
        "action_type": "watered",
        "logged_by": "user",
        "occurred_at": "2024-06-01T10:00:00+00:00",
        "is_draft": False,
        "resolved": False,
        **extra,
    }


def _assert_no_garden_writes(dal):
    for name in ("put_plant", "put_log", "update_log_fields", "update_plant_fields"):
        getattr(dal.garden_data, name).assert_not_called()
    dal.watering_schedule.mark_completed.assert_not_called()
    dal.watering_schedule.put_tasks.assert_not_called()


# ===========================================================================
# Plants — Req 7.1
# ===========================================================================


class TestPlants:

    def test_list_plants_shape_and_species_join(self, api, dal):
        dal.garden_data.list_plants.return_value = [_plant("p-1"), _plant("p-2", species_id=None)]
        dal.species.get_species.return_value = ROSE

        status, body = api("GET", "/api/v1/plants")

        assert status == 200
        assert len(body["plants"]) == 2
        first = body["plants"][0]
        assert set(first) == PLANT_FIELDS
        assert first["instance_id"] == "p-1"
        assert first["species_common_name"] == "Rose"
        assert first["status_label"] == "Needs attention"
        assert body["plants"][1]["species_common_name"] is None
        dal.garden_data.list_plants.assert_called_once_with(GARDEN)
        dal.species.get_species.assert_called_once_with("plant#rose")

    def test_get_plant_returns_detail_with_ai_insight(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant(ai_insight_text="Looks thirsty.")
        dal.species.get_species.return_value = ROSE

        status, body = api("GET", "/api/v1/plants/p-1")

        assert status == 200
        assert set(body) == PLANT_FIELDS | {"ai_insight_text"}
        assert body["ai_insight_text"] == "Looks thirsty."
        dal.garden_data.get_plant.assert_called_once_with(GARDEN, "p-1")

    def test_get_plant_not_in_garden_returns_404(self, api, dal):
        status, body = api("GET", "/api/v1/plants/p-other")

        assert status == 404
        assert body["error"] == "not_found"

    def test_create_plant_returns_201_and_writes_once(self, api, dal):
        dal.species.get_species.return_value = ROSE

        status, body = api("POST", "/api/v1/plants", body={
            "species_id": "plant#rose", "nickname": "Rosie", "emoji": "🌹",
        })

        assert status == 201
        assert set(body) == PLANT_FIELDS
        assert body["nickname"] == "Rosie"
        assert body["species_id"] == "plant#rose"
        assert body["status"] == "thriving"
        assert body["species_common_name"] == "Rose"
        dal.garden_data.put_plant.assert_called_once()
        gid, iid, item = dal.garden_data.put_plant.call_args[0]
        assert gid == GARDEN
        assert iid == body["instance_id"]
        assert "garden_id" not in item and "user_id" not in item

    @pytest.mark.parametrize("payload, error", [
        ({"nickname": "Rosie"}, "missing_field"),
        ({"species_id": "plant#rose"}, "missing_field"),
        ({"species_id": "rose", "nickname": "Rosie"}, "invalid_param"),
        ({"species_id": "plant#rose", "nickname": "R", "planted_at": "yesterday"}, "invalid_param"),
    ])
    def test_create_plant_invalid_input_returns_400_without_writes(self, api, dal, payload, error):
        dal.species.get_species.return_value = ROSE

        status, body = api("POST", "/api/v1/plants", body=payload)

        assert status == 400
        assert body["error"] == error
        dal.garden_data.put_plant.assert_not_called()

    def test_create_plant_unknown_species_returns_400(self, api, dal):
        status, body = api("POST", "/api/v1/plants", body={
            "species_id": "plant#unicorn", "nickname": "X",
        })

        assert status == 400
        dal.garden_data.put_plant.assert_not_called()


# ===========================================================================
# Per-plant action logs — Req 7.2
# ===========================================================================


class TestPlantActionLogs:

    def test_list_returns_paginated_shape(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant()
        dal.garden_data.list_logs_paginated.return_value = {"items": [_log()], "total": 7}

        status, body = api("GET", "/api/v1/plants/p-1/action-logs",
                           query={"limit": "5", "offset": "2"})

        assert status == 200
        assert body["total"] == 7 and body["limit"] == 5 and body["offset"] == 2
        assert set(body["entries"][0]) == LOG_FIELDS
        assert body["entries"][0]["image_refs"] == []
        dal.garden_data.list_logs_paginated.assert_called_once_with(GARDEN, "p-1", 5, 2)

    def test_list_defaults_and_clamps_pagination(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant()

        status, body = api("GET", "/api/v1/plants/p-1/action-logs",
                           query={"limit": "0", "offset": "-3"})

        assert status == 200
        assert body == {"entries": [], "total": 0, "limit": 1, "offset": 0}

    def test_list_non_integer_limit_returns_400(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant()

        status, body = api("GET", "/api/v1/plants/p-1/action-logs", query={"limit": "ten"})

        assert status == 400
        assert body["error"] == "invalid_param"

    def test_list_unknown_plant_returns_404(self, api, dal):
        status, body = api("GET", "/api/v1/plants/p-other/action-logs")

        assert status == 404
        dal.garden_data.list_logs_paginated.assert_not_called()

    def test_create_returns_201_and_ignores_image_refs(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant()

        status, body = api("POST", "/api/v1/plants/p-1/action-logs", body={
            "action_type": "issue_found",
            "notes": "Aphids",
            "severity": "mild",
            "occurred_at": "2024-06-01T10:00:00+00:00",
            "image_refs": ["photo-1"],
        })

        assert status == 201
        assert set(body) == LOG_FIELDS
        assert body["action_type"] == "issue_found"
        assert body["instance_id"] == "p-1"
        assert body["logged_by"] == "user"
        assert body["image_refs"] == []
        dal.garden_data.put_log.assert_called_once()
        kwargs = dal.garden_data.put_log.call_args.kwargs
        assert kwargs["garden_id"] == GARDEN and kwargs["instance_id"] == "p-1"
        assert kwargs["action_id"] == body["action_id"]

    @pytest.mark.parametrize("payload", [
        {},
        {"action_type": "dug_up"},
        {"action_type": "watered", "severity": "catastrophic"},
        {"action_type": "watered", "is_draft": "yes"},
        {"action_type": "watered", "occurred_at": "not-a-date"},
    ])
    def test_create_invalid_input_returns_400_without_writes(self, api, dal, payload):
        dal.garden_data.get_plant.return_value = _plant()

        status, _ = api("POST", "/api/v1/plants/p-1/action-logs", body=payload)

        assert status == 400
        dal.garden_data.put_log.assert_not_called()

    def test_create_for_plant_not_in_garden_returns_404(self, api, dal):
        status, body = api("POST", "/api/v1/plants/p-other/action-logs",
                           body={"action_type": "watered"})

        assert status == 404
        dal.garden_data.put_log.assert_not_called()


# ===========================================================================
# Garden-wide action logs — Req 7.3
# ===========================================================================


class TestListActionLogs:

    @pytest.fixture
    def logs(self, dal):
        today = datetime.now(timezone.utc).replace(microsecond=0).isoformat()
        dal.garden_data.list_logs.return_value = [
            _log("a-1", action_type="watered", occurred_at="2024-06-01T10:00:00+00:00"),
            _log("a-2", action_type="issue_found", resolved=False, occurred_at=today),
            _log("a-3", action_type="issue_found", resolved=True, occurred_at="2024-06-02T09:00:00+00:00"),
        ]
        return dal

    def _ids(self, body):
        return [e["action_id"] for e in body["entries"]]

    def test_no_filters_returns_all_entries(self, api, logs):
        status, body = api("GET", "/api/v1/action-logs")

        assert status == 200
        assert self._ids(body) == ["a-1", "a-2", "a-3"]
        assert set(body["entries"][0]) == LOG_FIELDS
        logs.garden_data.list_logs.assert_called_once_with(GARDEN)

    def test_type_filter(self, api, logs):
        _, body = api("GET", "/api/v1/action-logs", query={"type": "issue_found"})
        assert self._ids(body) == ["a-2", "a-3"]

    def test_resolved_filter(self, api, logs):
        _, body = api("GET", "/api/v1/action-logs",
                      query={"type": "issue_found", "resolved": "false"})
        assert self._ids(body) == ["a-2"]

    def test_date_filter_iso_and_today(self, api, logs):
        _, body = api("GET", "/api/v1/action-logs", query={"date": "2024-06-02"})
        assert self._ids(body) == ["a-3"]
        _, body = api("GET", "/api/v1/action-logs", query={"date": "today"})
        assert self._ids(body) == ["a-2"]

    def test_invalid_type_returns_400(self, api, logs):
        status, body = api("GET", "/api/v1/action-logs", query={"type": "dug_up"})
        assert status == 400
        assert body["error"] == "invalid_enum"

    def test_invalid_date_returns_400(self, api, logs):
        status, body = api("GET", "/api/v1/action-logs", query={"date": "last-week"})
        assert status == 400
        assert body["error"] == "invalid_date"


# ===========================================================================
# PATCH /action-logs/{action_id} — Req 7.4, 7.5
# ===========================================================================


class TestPatchActionLog:

    def test_updates_is_draft_and_image_refs_only(self, api, dal):
        log = _log(is_draft=True)
        dal.garden_data.get_log_by_id.return_value = log

        status, body = api("PATCH", "/api/v1/action-logs/a-1", body={
            "is_draft": False,
            "image_refs": ["ref-1"],
            "notes": "should be ignored",
            "action_type": "pruned",
        })

        assert status == 200
        assert set(body) == LOG_FIELDS
        assert body["is_draft"] is False
        assert body["image_refs"] == ["ref-1"]
        assert body["action_type"] == "watered"
        dal.garden_data.get_log_by_id.assert_called_once_with(GARDEN, "a-1")
        dal.garden_data.update_log_fields.assert_called_once_with(
            GARDEN, log["sort_key"], {"is_draft": False, "image_refs": ["ref-1"]},
        )

    def test_log_not_in_garden_returns_404(self, api, dal):
        status, body = api("PATCH", "/api/v1/action-logs/a-other", body={"is_draft": False})

        assert status == 404
        assert body["error"] == "not_found"
        dal.garden_data.update_log_fields.assert_not_called()

    @pytest.mark.parametrize("payload", [
        {},
        {"notes": "only unpatchable fields"},
        {"is_draft": "false"},
        {"image_refs": "ref-1"},
        {"image_refs": [1, 2]},
    ])
    def test_invalid_body_returns_400_without_writes(self, api, dal, payload):
        dal.garden_data.get_log_by_id.return_value = _log()

        status, _ = api("PATCH", "/api/v1/action-logs/a-1", body=payload)

        assert status == 400
        dal.garden_data.update_log_fields.assert_not_called()

    def test_non_object_body_returns_400_invalid_body(self, api, dal):
        dal.garden_data.get_log_by_id.return_value = _log()

        status, body = api("PATCH", "/api/v1/action-logs/a-1", body=["is_draft"])

        assert status == 400
        assert body["error"] == "invalid_body"
        dal.garden_data.update_log_fields.assert_not_called()


# ===========================================================================
# Watering — Req 8.1–8.5
# ===========================================================================


class TestWateringDue:

    def test_maps_tasks_to_due_plants_shape(self, api, dal):
        today = datetime.now(timezone.utc).date()
        overdue = today - timedelta(days=3)
        dal.watering_schedule.list_due.return_value = [
            {"scheduled_date_instance_id": f"{overdue}#p-1", "instance_id": "p-1",
             "plant_nickname": "Rosie", "completed": False},
            {"scheduled_date_instance_id": f"{today}#p-2", "instance_id": "p-2",
             "plant_nickname": "Basil", "completed": True},
        ]

        status, body = api("GET", "/api/v1/watering/due")

        assert status == 200
        dal.watering_schedule.list_due.assert_called_once_with(GARDEN, today.isoformat())
        first, second = body["due_plants"]
        assert set(first) == {
            "instance_id", "nickname", "emoji", "garden_location", "status",
            "status_label", "next_watering_date", "days_overdue", "watered_today",
        }
        assert first["instance_id"] == "p-1" and first["nickname"] == "Rosie"
        assert first["days_overdue"] == 3 and first["watered_today"] is False
        assert first["next_watering_date"] == overdue.isoformat()
        assert second["days_overdue"] == 0 and second["watered_today"] is True

    def test_joins_plant_fields_into_due_plants(self, api, dal):
        today = datetime.now(timezone.utc).date()
        dal.watering_schedule.list_due.return_value = [
            {"scheduled_date_instance_id": f"{today}#p-1", "instance_id": "p-1",
             "plant_nickname": "Rosie", "completed": False},
        ]
        dal.garden_data.list_plants.return_value = [
            _plant("p-1", emoji="🌹", garden_location="South Bed"),
        ]
        status, body = api("GET", "/api/v1/watering/due")
        assert status == 200
        dal.garden_data.list_plants.assert_called_once_with(GARDEN)
        (plant,) = body["due_plants"]
        assert plant["emoji"] == "🌹"
        assert plant["garden_location"] == "South Bed"
        assert plant["status"] == "needs_attention"
        assert plant["status_label"] == "Needs attention"

    def test_empty_schedule(self, api, dal):
        status, body = api("GET", "/api/v1/watering/due")
        assert status == 200
        assert body == {"due_plants": []}


class TestWateringBulkLog:

    def test_logs_each_plant_and_returns_contract(self, api, dal):
        today = datetime.now(timezone.utc).date().isoformat()
        dal.garden_data.get_plant.side_effect = lambda gid, iid: _plant(iid)
        dal.species.get_species.return_value = ROSE
        dal.watering_schedule.list_due.return_value = [
            {"scheduled_date_instance_id": f"{today}#p-1"},
        ]

        status, body = api("POST", "/api/v1/watering/bulk-log", body={
            "instance_ids": ["p-1", "p-2"],
            "occurred_at": "2024-06-01T08:00:00+00:00",
        })

        assert status == 200
        assert body["logged_count"] == 2
        assert [c["instance_id"] for c in body["created"]] == ["p-1", "p-2"]
        assert all(set(c) == {"action_id", "instance_id", "action_type", "occurred_at"}
                   for c in body["created"])
        assert all(c["action_type"] == "watered" for c in body["created"])
        assert dal.garden_data.put_log.call_count == 2
        # Only p-1 has a task today.
        dal.watering_schedule.mark_completed.assert_called_once_with(
            GARDEN, f"{today}#p-1", completed_by=SUB, completed_at="2024-06-01T08:00:00+00:00",
        )
        dal.garden_data.update_plant_fields.assert_any_call(GARDEN, "p-1", {
            "last_watered_at": "2024-06-01T08:00:00+00:00",
            "next_watering_date": (date(2024, 6, 1) + timedelta(days=3)).isoformat(),
        })

    @pytest.mark.parametrize("payload", [{}, {"instance_ids": []}, {"instance_ids": "p-1"}])
    def test_missing_or_empty_ids_returns_400_without_writes(self, api, dal, payload):
        status, body = api("POST", "/api/v1/watering/bulk-log", body=payload)

        assert status == 400
        assert body["error"] == "missing_instance_ids"
        _assert_no_garden_writes(dal)

    def test_foreign_instance_returns_400_and_writes_nothing(self, api, dal):
        dal.garden_data.get_plant.side_effect = (
            lambda gid, iid: _plant(iid) if iid == "p-1" else None
        )

        status, body = api("POST", "/api/v1/watering/bulk-log",
                           body={"instance_ids": ["p-1", "p-foreign"]})

        assert status == 400
        assert body["error"] == "unrecognised_instance_ids"
        assert "p-foreign" in body["message"]
        _assert_no_garden_writes(dal)

    def test_non_object_body_returns_400(self, api, dal):
        status, body = api("POST", "/api/v1/watering/bulk-log", body=["p-1"])

        assert status == 400
        assert body["error"] == "invalid_body"
        _assert_no_garden_writes(dal)


# ===========================================================================
# Care instructions — Req 10.1, 10.2
# ===========================================================================


class TestCareInstructions:

    def test_list_for_plant_species(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant()
        dal.care_instructions.list_care_instructions.return_value = [
            {"instruction_id": "i-1", "species_id": "plant#rose", "title": "Prune",
             "content": "Prune in March.", "source_type": "rhs", "created_at": "2024-01-01"},
            {"instruction_id": "i-2", "species_id": "plant#rose", "title": "Feed",
             "content": "Feed monthly.", "source_type": "forum"},
        ]

        status, body = api("GET", "/api/v1/plants/p-1/care-instructions")

        assert status == 200
        assert len(body["instructions"]) == 2
        assert set(body["instructions"][0]) == {
            "instruction_id", "species_id", "title", "body", "source_type",
            "source_url", "created_at", "ai_verified", "ai_confidence",
        }
        assert body["instructions"][0]["body"] == "Prune in March."
        dal.care_instructions.list_care_instructions.assert_called_once_with("plant#rose")

    def test_list_hides_other_gardens_instructions(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant()
        dal.care_instructions.list_care_instructions.return_value = [
            {"instruction_id": "shared", "source_type": "rhs"},
            {"instruction_id": "mine", "source_type": "other", "garden_id": GARDEN},
            {"instruction_id": "theirs", "source_type": "other", "garden_id": "garden-someone-else"},
        ]

        status, body = api("GET", "/api/v1/plants/p-1/care-instructions")

        assert status == 200
        assert [i["instruction_id"] for i in body["instructions"]] == ["shared", "mine"]
        assert all("garden_id" not in i for i in body["instructions"])

    def test_list_filters_by_source_type(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant()
        dal.care_instructions.list_care_instructions.return_value = [
            {"instruction_id": "i-1", "source_type": "rhs"},
            {"instruction_id": "i-2", "source_type": "forum"},
        ]

        _, body = api("GET", "/api/v1/plants/p-1/care-instructions", query={"source_type": "rhs"})

        assert [i["instruction_id"] for i in body["instructions"]] == ["i-1"]

    def test_list_invalid_source_type_returns_400(self, api, dal):
        dal.garden_data.get_plant.return_value = _plant()

        status, body = api("GET", "/api/v1/plants/p-1/care-instructions",
                           query={"source_type": "blog"})

        assert status == 400
        assert body["error"] == "invalid_enum"

    def test_list_unknown_plant_returns_404(self, api, dal):
        status, _ = api("GET", "/api/v1/plants/p-other/care-instructions")

        assert status == 404
        dal.care_instructions.list_care_instructions.assert_not_called()

    def test_create_returns_201_and_triggers_review(self, api, dal):
        with patch("src.api.async_trigger.trigger_async") as trigger:
            status, body = api("POST", "/api/v1/care-instructions", body={
                "species_id": "plant#rose", "title": "Prune", "body": "In March.",
                "source_type": "rhs", "scope": "species",
            })

        assert status == 201
        assert set(body) == {"instruction_id", "ai_verified", "ai_confidence", "review_status"}
        assert body["review_status"] == "pending" and body["ai_verified"] is False
        dal.care_instructions.put_care_instruction.assert_called_once()
        item = dal.care_instructions.put_care_instruction.call_args[0][0]
        assert item["instruction_id"] == body["instruction_id"]
        assert item["content"] == "In March." and item["scope"] == "species"
        payload = trigger.call_args[0][0]
        assert payload == {
            "action": "review_care_instruction",
            "instruction_id": body["instruction_id"],
            "species_id": "plant#rose",
        }

    def test_create_stores_garden_id_from_token_not_body(self, api, dal):
        with patch("src.api.async_trigger.trigger_async"):
            status, _ = api("POST", "/api/v1/care-instructions", body={
                "species_id": "plant#rose", "title": "T", "body": "B",
                "source_type": "other", "garden_id": "garden-someone-else",
            })

        assert status == 201
        item = dal.care_instructions.put_care_instruction.call_args[0][0]
        assert item["garden_id"] == GARDEN

    def test_create_still_201_when_trigger_fails(self, api, dal):
        with patch("src.api.async_trigger.trigger_async", side_effect=RuntimeError("boom")):
            status, _ = api("POST", "/api/v1/care-instructions", body={
                "species_id": "plant#rose", "title": "T", "body": "B", "source_type": "book",
            })

        assert status == 201

    @pytest.mark.parametrize("payload, error", [
        ({"title": "T", "body": "B", "source_type": "rhs"}, "missing_field"),
        ({"species_id": "plant#rose", "title": "T", "body": "B", "source_type": "blog"}, "invalid_enum"),
        ({"species_id": "plant#rose", "title": "T", "body": "B", "source_type": "rhs",
          "scope": "planet"}, "invalid_enum"),
    ])
    def test_create_invalid_returns_400_without_writes(self, api, dal, payload, error):
        with patch("src.api.async_trigger.trigger_async") as trigger:
            status, body = api("POST", "/api/v1/care-instructions", body=payload)

        assert status == 400
        assert body["error"] == error
        dal.care_instructions.put_care_instruction.assert_not_called()
        trigger.assert_not_called()


# ===========================================================================
# Species catalogue (used by the add-plant picker)
# ===========================================================================


class TestSpecies:

    def test_lists_species_sorted_by_name(self, api, dal):
        dal.species.list_species.return_value = [
            {"plant_id": "plant#rose", "common_name": "Rose"},
            {"plant_id": "plant#basil", "common_name": "basil"},
            {"plant_id": "plant#mint", "common_name": "Mint"},
        ]

        status, body = api("GET", "/api/v1/species")

        assert status == 200
        assert body == {"species": [
            {"species_id": "plant#basil", "common_name": "basil"},
            {"species_id": "plant#mint", "common_name": "Mint"},
            {"species_id": "plant#rose", "common_name": "Rose"},
        ]}

    def test_skips_incomplete_items(self, api, dal):
        dal.species.list_species.return_value = [
            {"plant_id": "plant#rose"},
            {"common_name": "No id"},
            {"plant_id": "plant#mint", "common_name": "Mint"},
        ]

        _, body = api("GET", "/api/v1/species")

        assert [s["species_id"] for s in body["species"]] == ["plant#mint"]


# ===========================================================================
# Provisioning a new user: POST /users/me
# ===========================================================================


class TestProvisionMe:

    def test_existing_profile_is_returned_unchanged(self, api, dal):
        # The default fixture profile already exists.
        dal.garden_data.get_garden_metadata.return_value = {"latitude": 51.5, "longitude": -0.1}

        status, body = api("POST", "/api/v1/users/me")

        assert status == 200
        assert body["user_id"] == SUB
        dal.garden_data.create_garden_record.assert_not_called()
        dal.user_profiles.create_profile.assert_not_called()

    def test_creates_garden_then_profile_for_new_user(self, api, dal):
        dal.user_profiles.get_profile.return_value = None
        dal.user_profiles.create_profile.return_value = True

        status, body = api("POST", "/api/v1/users/me",
                           extra_claims={"email": "new@example.com", "name": "Nina"})

        assert status == 201
        assert body["user_id"] == SUB
        assert body["name"] == "Nina" and body["email"] == "new@example.com"
        garden_id = f"garden-{SUB}"
        gid, garden_item = dal.garden_data.create_garden_record.call_args[0]
        assert gid == garden_id
        assert garden_item["owner_user_id"] == SUB
        profile = dal.user_profiles.create_profile.call_args[0][0]
        assert profile["user_id"] == SUB
        assert profile["garden_id"] == garden_id
        assert profile["display_name"] == "Nina"

    def test_name_falls_back_to_email_local_part(self, api, dal):
        dal.user_profiles.get_profile.return_value = None
        dal.user_profiles.create_profile.return_value = True

        _, body = api("POST", "/api/v1/users/me", extra_claims={"email": "sam.green@example.com"})

        assert body["name"] == "sam.green"

    def test_identity_comes_from_token_not_body(self, api, dal):
        dal.user_profiles.get_profile.return_value = None
        dal.user_profiles.create_profile.return_value = True

        api("POST", "/api/v1/users/me", body={
            "user_id": "someone-else", "garden_id": "garden-someone-else", "name": "Mallory",
        })

        profile = dal.user_profiles.create_profile.call_args[0][0]
        assert profile["user_id"] == SUB
        assert profile["garden_id"] == f"garden-{SUB}"
        assert profile["display_name"] != "Mallory"
        dal.user_profiles.get_profile.assert_any_call(SUB)

    def test_lost_race_returns_the_stored_profile(self, api, dal):
        stored = {"user_id": SUB, "garden_id": "garden-x",
                  "display_name": "Winner", "created_at": "2024-01-01T00:00:00Z"}
        dal.user_profiles.get_profile.side_effect = [None, stored]
        dal.user_profiles.create_profile.return_value = False

        status, body = api("POST", "/api/v1/users/me")

        assert status == 200
        assert body["name"] == "Winner"

    @pytest.mark.parametrize("sub", [None, "", "   "])
    def test_requires_a_sub_claim(self, api, dal, sub):
        status, body = api("POST", "/api/v1/users/me", sub=sub)

        assert status == 401
        assert body["error"] == "invalid_sub"
        dal.garden_data.create_garden_record.assert_not_called()
        dal.user_profiles.create_profile.assert_not_called()


# ===========================================================================
# Every ported route requires an authenticated profile — Req 4.4, 4.5
# ===========================================================================


@pytest.mark.parametrize("method, path", [
    ("GET", "/api/v1/plants"),
    ("POST", "/api/v1/plants"),
    ("GET", "/api/v1/plants/p-1"),
    ("GET", "/api/v1/plants/p-1/action-logs"),
    ("POST", "/api/v1/plants/p-1/action-logs"),
    ("GET", "/api/v1/action-logs"),
    ("PATCH", "/api/v1/action-logs/a-1"),
    ("GET", "/api/v1/watering/due"),
    ("POST", "/api/v1/watering/bulk-log"),
    ("GET", "/api/v1/users/me"),
    ("PATCH", "/api/v1/users/me"),
    ("GET", "/api/v1/users/me/stats"),
    ("GET", "/api/v1/plants/p-1/care-instructions"),
    ("POST", "/api/v1/care-instructions"),
])
def test_ported_routes_reject_missing_sub_and_unknown_profile(api, dal, method, path):
    status, body = api(method, path, body={}, sub=None)
    assert (status, body["error"]) == (401, "invalid_sub")

    dal.user_profiles.get_profile.return_value = None
    status, body = api(method, path, body={})
    assert (status, body["error"]) == (401, "no_profile")
