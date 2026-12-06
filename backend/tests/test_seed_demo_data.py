"""Tests for scripts/seed_demo_data.py (pure item builder; boto3 mocked)."""
import importlib.util
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest

_SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"


def _load(name):
    spec = importlib.util.spec_from_file_location(name, _SCRIPTS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


seed_species = _load("seed_species")
seed_demo_data = _load("seed_demo_data")

SUB = "a1b2c3d4-e5f6-7890-abcd-ef1234567890"
NOW = datetime(2026, 6, 1, 15, 30, tzinfo=timezone.utc)


@pytest.fixture(scope="module")
def data():
    return seed_demo_data.build_demo_items(SUB, now=NOW)


def _by_prefix(data, prefix):
    return [i for i in data["garden_items"] if i["sort_key"].startswith(prefix)]


def test_garden_record_has_location_on_garden_not_profile(data):
    (garden,) = [i for i in data["garden_items"] if i["sort_key"] == "GARDEN"]
    assert garden["entity_type"] == "garden"
    assert garden["owner_user_id"] == SUB
    assert isinstance(garden["latitude"], Decimal) and isinstance(garden["longitude"], Decimal)
    assert garden["city"] == "London"

    profile = data["user_profile"]
    assert profile["user_id"] == SUB
    assert profile["garden_id"] == garden["garden_id"]
    assert set(profile) == {"user_id", "garden_id", "display_name", "email", "created_at"}


def test_all_items_share_one_garden_id_and_have_no_floats(data):
    gid = data["user_profile"]["garden_id"]
    for item in data["garden_items"]:
        assert item["garden_id"] == gid
        assert not any(isinstance(v, float) for v in item.values())


def test_plants_use_seeded_species_and_consistent_watering_dates(data):
    species = {i["plant_id"]: i for i in seed_species.build_species_items()}
    plants = _by_prefix(data, "PLANT#")
    assert {p["species_id"] for p in plants} == {
        f"plant#{n}" for n in
        ("rose", "basil", "grapevine", "mint", "cherry_tomato", "lavender", "hydrangea", "strawberry")
    }
    for plant in plants:
        assert plant["sort_key"] == f"PLANT#{plant['instance_id']}"
        assert plant["entity_type"] == "plant"
        assert plant["status"] in {"thriving", "needs_attention", "alert"}
        freq = int(species[plant["species_id"]]["watering_frequency_days"])
        expected = date.fromisoformat(plant["last_watered_at"][:10]) + timedelta(days=freq)
        assert plant["next_watering_date"] == expected.isoformat()
    due = [p for p in plants if p["next_watering_date"] <= NOW.date().isoformat()]
    assert due, "demo data should include at least one plant due or overdue for watering"


def test_logs_match_service_format_and_reference_plants(data):
    from src.api.services import garden_service

    instance_ids = {p["instance_id"] for p in _by_prefix(data, "PLANT#")}
    logs = _by_prefix(data, "LOG#")
    assert logs
    for log in logs:
        assert log["instance_id"] in instance_ids
        assert log["sort_key"] == f"LOG#{log['instance_id']}#{log['occurred_at']}#{log['action_id']}"
        assert log["entity_type"] == "log"
        # Same fields (and values for the fixed ones) that garden_service writes.
        built = garden_service._build_log_item(
            log["action_type"], log.get("title"), log.get("notes"), log.get("severity"),
            resolved=log["resolved"],
        )
        assert {k: v for k, v in log.items() if k in built} == built
    assert any(l["action_type"] == "issue_found" and not l["resolved"] for l in logs)


def test_last_watered_at_matches_a_watered_log(data):
    watered = {(l["instance_id"], l["occurred_at"]) for l in _by_prefix(data, "LOG#") if l["action_type"] == "watered"}
    for plant in _by_prefix(data, "PLANT#"):
        assert (plant["instance_id"], plant["last_watered_at"]) in watered


def test_ids_are_deterministic_and_unique():
    a = seed_demo_data.build_demo_items(SUB, now=NOW)
    b = seed_demo_data.build_demo_items(SUB, now=NOW)
    assert a == b
    keys = [i["sort_key"] for i in a["garden_items"]]
    assert len(keys) == len(set(keys))


@pytest.mark.parametrize("bad", ["", "   ", "has space"])
def test_blank_or_spaced_sub_is_rejected(bad):
    with pytest.raises(ValueError):
        seed_demo_data.build_demo_items(bad)


def test_out_of_range_latitude_is_rejected():
    with pytest.raises(ValueError):
        seed_demo_data.build_demo_items(SUB, latitude="95")


def test_dry_run_does_not_touch_aws():
    with patch.dict("sys.modules", {"boto3": None}):
        seed_demo_data.seed_demo_data(SUB, dry_run=True, now=NOW)


def test_seed_writes_garden_items_and_profile_to_named_tables():
    tables = {}

    def table(name):
        tables[name] = tables.get(name) or MagicMock()
        return tables[name]

    resource = MagicMock()
    resource.return_value.Table.side_effect = table
    with patch("boto3.resource", resource):
        result = seed_demo_data.seed_demo_data(
            SUB, garden_table_name="G-test", user_profiles_table_name="U-test",
            region="eu-west-1", now=NOW,
        )

    batch = tables["G-test"].batch_writer.return_value.__enter__.return_value
    assert batch.put_item.call_count == len(result["garden_items"])
    tables["U-test"].put_item.assert_called_once_with(Item=result["user_profile"])
    assert tables["U-test"].put_item.call_args.kwargs["Item"]["user_id"] == SUB
