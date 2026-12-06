"""Tests for scripts/seed_species.py (pure item builder; no AWS)."""
import importlib.util
import re
from decimal import Decimal
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest

_SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "seed_species.py"
_spec = importlib.util.spec_from_file_location("seed_species", _SCRIPT)
seed_species = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(seed_species)

# Fields agent_runner.get_plant_species / list_species and garden_service read.
REQUIRED_FIELDS = {
    "plant_id", "common_name", "scientific_name", "type", "sunlight_requirement",
    "watering_frequency_days", "min_temp_c", "max_temp_c", "frost_hardy",
    "description", "common_issues",
}


@pytest.fixture(scope="module")
def items():
    return seed_species.build_species_items()


def test_ids_use_plant_hash_format_and_are_unique(items):
    ids = [i["plant_id"] for i in items]
    assert len(ids) == len(set(ids))
    assert all(re.match(r"^plant#[a-z0-9_]+$", i) for i in ids)
    assert "plant#rose" in ids and "plant#cherry_tomato" in ids


def test_items_have_fields_the_code_reads(items):
    for item in items:
        assert REQUIRED_FIELDS <= item.keys(), item["plant_id"]
        assert isinstance(item["common_issues"], list) and item["common_issues"]
        assert isinstance(item["frost_hardy"], bool)
        assert item["min_temp_c"] < item["max_temp_c"]


def test_numbers_are_decimal_not_float(items):
    for item in items:
        for key in ("watering_frequency_days", "min_temp_c", "max_temp_c"):
            assert isinstance(item[key], Decimal), (item["plant_id"], key)
        assert item["watering_frequency_days"] > 0
        assert not any(isinstance(v, float) for v in item.values())


def test_seed_species_dry_run_does_not_touch_aws():
    with patch.dict("sys.modules", {"boto3": None}):
        assert seed_species.seed_species("t", dry_run=True) == len(seed_species.build_species_items())


def test_seed_species_writes_every_item_to_named_table():
    table = MagicMock()
    batch = table.batch_writer.return_value.__enter__.return_value
    resource = MagicMock()
    resource.return_value.Table.return_value = table
    with patch("boto3.resource", resource):
        n = seed_species.seed_species("garden_plants-test", "eu-west-1")
    resource.return_value.Table.assert_called_once_with("garden_plants-test")
    assert batch.put_item.call_count == n
