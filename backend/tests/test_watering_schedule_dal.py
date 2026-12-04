"""Tests for the WateringSchedule DAL (list_due range query, put_tasks)."""
from datetime import datetime, timezone
from unittest.mock import MagicMock, patch

import pytest
from boto3.dynamodb.conditions import ConditionExpressionBuilder

from src.api.dal import watering_schedule


@pytest.fixture
def table():
    t = MagicMock()
    with patch.object(watering_schedule, "_get_table", return_value=t):
        yield t


def _key_condition(call):
    built = ConditionExpressionBuilder().build_expression(
        call.kwargs["KeyConditionExpression"], is_key_condition=True
    )
    names = built.attribute_name_placeholders
    values = built.attribute_value_placeholders
    return built.condition_expression, names, values


def test_list_due_uses_single_between_query(table):
    table.query.return_value = {"Items": []}
    watering_schedule.list_due("g1", "2026-05-16")

    assert table.query.call_count == 1
    expr, names, values = _key_condition(table.query.call_args)
    assert "BETWEEN" in expr
    assert set(names.values()) == {"garden_id", "scheduled_date_instance_id"}
    assert set(values.values()) == {"g1", "2026-04-16#", "2026-05-16#\uffff"}
    assert "FilterExpression" not in table.query.call_args.kwargs


def test_list_due_keeps_today_and_incomplete_earlier(table):
    table.query.return_value = {"Items": [
        {"scheduled_date_instance_id": "2026-05-10#a", "completed": False},
        {"scheduled_date_instance_id": "2026-05-11#b", "completed": True},
        {"scheduled_date_instance_id": "2026-05-16#c", "completed": False},
        {"scheduled_date_instance_id": "2026-05-16#d", "completed": True},
    ]}
    sks = [i["scheduled_date_instance_id"]
           for i in watering_schedule.list_due("g1", "2026-05-16")]
    assert sks == ["2026-05-10#a", "2026-05-16#c", "2026-05-16#d"]


def test_list_due_follows_pagination(table):
    table.query.side_effect = [
        {"Items": [{"scheduled_date_instance_id": "2026-05-01#a", "completed": False}],
         "LastEvaluatedKey": {"garden_id": "g1", "scheduled_date_instance_id": "2026-05-01#a"}},
        {"Items": [{"scheduled_date_instance_id": "2026-05-16#b", "completed": True}]},
    ]
    items = watering_schedule.list_due("g1", "2026-05-16")
    assert [i["scheduled_date_instance_id"] for i in items] == ["2026-05-01#a", "2026-05-16#b"]
    assert table.query.call_count == 2
    second = table.query.call_args_list[1].kwargs
    assert second["ExclusiveStartKey"] == {
        "garden_id": "g1", "scheduled_date_instance_id": "2026-05-01#a"}


def test_ttl_is_start_of_day_two_days_after_schedule():
    expected = int(datetime(2026, 5, 18, tzinfo=timezone.utc).timestamp())
    assert watering_schedule._ttl_for("2026-05-16") == expected
    # Month/year rollover
    expected = int(datetime(2027, 1, 1, tzinfo=timezone.utc).timestamp())
    assert watering_schedule._ttl_for("2026-12-30") == expected


def test_put_tasks_item_shape(table):
    batch = MagicMock()
    table.batch_writer.return_value.__enter__.return_value = batch

    items = watering_schedule.put_tasks("g1", [
        {"scheduled_date": "2026-05-16", "instance_id": "i1",
         "plant_nickname": "Rosie", "watering_notes": "Soak"},
        {"scheduled_date": "2026-05-16", "instance_id": "i2"},
    ])

    assert batch.put_item.call_count == 2
    first = batch.put_item.call_args_list[0].kwargs["Item"]
    assert first == {
        "garden_id": "g1",
        "scheduled_date_instance_id": "2026-05-16#i1",
        "instance_id": "i1",
        "plant_nickname": "Rosie",
        "watering_notes": "Soak",
        "completed": False,
        "ttl": watering_schedule._ttl_for("2026-05-16"),
    }
    second = batch.put_item.call_args_list[1].kwargs["Item"]
    assert second["plant_nickname"] == "" and second["watering_notes"] == ""
    assert items == [first, second]


def test_put_tasks_same_task_twice_yields_same_key(table):
    batch = MagicMock()
    table.batch_writer.return_value.__enter__.return_value = batch
    task = {"scheduled_date": "2026-05-16", "instance_id": "i1"}
    watering_schedule.put_tasks("g1", [task])
    watering_schedule.put_tasks("g1", [task])
    keys = {c.kwargs["Item"]["scheduled_date_instance_id"] for c in batch.put_item.call_args_list}
    assert keys == {"2026-05-16#i1"}


def test_put_tasks_empty_writes_nothing(table):
    assert watering_schedule.put_tasks("g1", []) == []
    table.batch_writer.assert_not_called()
