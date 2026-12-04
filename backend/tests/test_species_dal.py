"""Tests for the Species (garden_plants) DAL."""
from unittest.mock import MagicMock, patch

import pytest

from src.api.dal import species


@pytest.fixture
def table():
    t = MagicMock()
    with patch.object(species, "_get_table", return_value=t):
        yield t


def test_get_species_keys_on_plant_id(table):
    table.get_item.return_value = {"Item": {"plant_id": "plant#rose", "common_name": "Rose"}}
    assert species.get_species("plant#rose")["common_name"] == "Rose"
    table.get_item.assert_called_once_with(Key={"plant_id": "plant#rose"})


def test_get_species_missing_returns_none(table):
    table.get_item.return_value = {}
    assert species.get_species("plant#nope") is None


def test_list_species_projects_id_and_common_name(table):
    table.scan.return_value = {"Items": [{"plant_id": "plant#rose", "common_name": "Rose"}]}
    assert species.list_species() == [{"plant_id": "plant#rose", "common_name": "Rose"}]
    kwargs = table.scan.call_args.kwargs
    names = kwargs["ExpressionAttributeNames"]
    projected = {names[p.strip()] for p in kwargs["ProjectionExpression"].split(",")}
    assert projected == {"plant_id", "common_name"}
    assert "ExclusiveStartKey" not in kwargs


def test_list_species_follows_pagination(table):
    table.scan.side_effect = [
        {"Items": [{"plant_id": "plant#rose", "common_name": "Rose"}],
         "LastEvaluatedKey": {"plant_id": "plant#rose"}},
        {"Items": [{"plant_id": "plant#mint", "common_name": "Mint"}]},
    ]
    result = species.list_species()
    assert [s["plant_id"] for s in result] == ["plant#rose", "plant#mint"]
    assert table.scan.call_count == 2
    assert table.scan.call_args_list[1].kwargs["ExclusiveStartKey"] == {"plant_id": "plant#rose"}


def test_list_species_empty_table(table):
    table.scan.return_value = {"Items": []}
    assert species.list_species() == []
