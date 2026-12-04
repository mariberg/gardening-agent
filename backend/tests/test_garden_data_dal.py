"""Key-format tests for the GardenData DAL additions (garden_id / sort_key)."""

from decimal import Decimal
from unittest.mock import MagicMock, patch

import pytest

from src.api.dal import garden_data

GARDEN = "garden-1"


@pytest.fixture
def table():
    t = MagicMock()
    with patch.object(garden_data, "_get_table", return_value=t):
        yield t


def test_get_garden_metadata_uses_garden_sort_key(table):
    table.get_item.return_value = {"Item": {"garden_name": "Mine"}}
    assert garden_data.get_garden_metadata(GARDEN) == {"garden_name": "Mine"}
    table.get_item.assert_called_once_with(Key={"garden_id": GARDEN, "sort_key": "GARDEN"})


def test_get_garden_metadata_missing_returns_none(table):
    table.get_item.return_value = {}
    assert garden_data.get_garden_metadata(GARDEN) is None


def test_update_garden_location_stores_decimals_and_city(table):
    garden_data.update_garden_location(GARDEN, 51.5074, -0.1278, city="London")
    kwargs = table.update_item.call_args.kwargs
    assert kwargs["Key"] == {"garden_id": GARDEN, "sort_key": "GARDEN"}
    values = {kwargs["ExpressionAttributeNames"][n.replace(":v_", "#f_")]: v
              for n, v in kwargs["ExpressionAttributeValues"].items()}
    assert values == {"latitude": Decimal("51.5074"), "longitude": Decimal("-0.1278"), "city": "London"}


def test_update_garden_location_without_city_leaves_city_untouched(table):
    garden_data.update_garden_location(GARDEN, 1.5, 2.5)
    names = table.update_item.call_args.kwargs["ExpressionAttributeNames"].values()
    assert set(names) == {"latitude", "longitude"}


def test_put_plant_sets_keys(table):
    garden_data.put_plant(GARDEN, "p1", {"nickname": "Rose", "garden_id": "evil"})
    item = table.put_item.call_args.kwargs["Item"]
    assert item["garden_id"] == GARDEN
    assert item["sort_key"] == "PLANT#p1"
    assert item["entity_type"] == "plant"
    assert item["instance_id"] == "p1"
    assert item["nickname"] == "Rose"


def test_update_plant_fields(table):
    garden_data.update_plant_fields(GARDEN, "p1", {"last_watered_at": "2026-05-01T08:00:00Z"})
    kwargs = table.update_item.call_args.kwargs
    assert kwargs["Key"] == {"garden_id": GARDEN, "sort_key": "PLANT#p1"}
    assert kwargs["ExpressionAttributeValues"] == {":v_last_watered_at": "2026-05-01T08:00:00Z"}


def test_update_plant_fields_noop_when_empty(table):
    garden_data.update_plant_fields(GARDEN, "p1", {})
    table.update_item.assert_not_called()


def test_get_log_by_id_follows_pagination(table):
    table.query.side_effect = [
        {"Items": [], "LastEvaluatedKey": {"k": 1}},
        {"Items": [{"action_id": "a1"}]},
    ]
    assert garden_data.get_log_by_id(GARDEN, "a1") == {"action_id": "a1"}
    assert table.query.call_count == 2
    assert table.query.call_args.kwargs["ExclusiveStartKey"] == {"k": 1}


def test_get_log_by_id_not_found(table):
    table.query.return_value = {"Items": []}
    assert garden_data.get_log_by_id(GARDEN, "missing") is None


# ---------------------------------------------------------------------------
# Chat thread helpers (CHAT#<action_id>)
# ---------------------------------------------------------------------------

from datetime import datetime, timezone  # noqa: E402

from botocore.exceptions import ClientError  # noqa: E402

CHAT_KEY = {"garden_id": GARDEN, "sort_key": "CHAT#a1"}
NOW = datetime(2026, 5, 1, 12, 0, 0, tzinfo=timezone.utc)


def _client_error(code, message="boom"):
    return ClientError({"Error": {"Code": code, "Message": message}}, "UpdateItem")


def test_get_chat_thread_uses_chat_key_and_converts_decimals(table):
    table.get_item.return_value = {"Item": {
        "turn_id": "t1",
        "messages": [{"content": [{"toolUse": {"input": {"lat": Decimal("51.5"), "n": Decimal("3")}}}]}],
    }}
    thread = garden_data.get_chat_thread(GARDEN, "a1")
    table.get_item.assert_called_once_with(Key=CHAT_KEY)
    tool_input = thread["messages"][0]["content"][0]["toolUse"]["input"]
    assert tool_input == {"lat": 51.5, "n": 3}
    assert isinstance(tool_input["lat"], float) and isinstance(tool_input["n"], int)


def test_get_chat_thread_missing_returns_none(table):
    table.get_item.return_value = {}
    assert garden_data.get_chat_thread(GARDEN, "a1") is None


def test_start_turn_writes_pending_turn_with_stale_condition(table):
    assert garden_data.start_turn(GARDEN, "a1", "t1", "Why yellow leaves?", NOW) is True
    kwargs = table.update_item.call_args.kwargs
    assert kwargs["Key"] == CHAT_KEY
    assert kwargs["ConditionExpression"] == (
        "attribute_not_exists(#turn_status) OR #turn_status <> :pending "
        "OR #turn_started_at < :stale_cutoff"
    )
    vals = kwargs["ExpressionAttributeValues"]
    assert vals[":stale_cutoff"] == "2026-05-01T11:55:00Z"
    assert vals[":now"] == "2026-05-01T12:00:00Z"
    assert vals[":tid"] == "t1"
    assert vals[":pending"] == "pending"
    assert vals[":message"] == "Why yellow leaves?"
    assert vals[":entity_type"] == "chat_thread"
    assert vals[":action_id"] == "a1"
    # History is preserved; previous reply/error cleared.
    assert "if_not_exists(#messages, :empty)" in kwargs["UpdateExpression"]
    assert "REMOVE #turn_reply, #turn_error" in kwargs["UpdateExpression"]


def test_start_turn_returns_false_when_turn_in_progress(table):
    table.update_item.side_effect = _client_error("ConditionalCheckFailedException")
    assert garden_data.start_turn(GARDEN, "a1", "t2", "hi", NOW) is False


def test_start_turn_propagates_other_errors(table):
    table.update_item.side_effect = _client_error("ProvisionedThroughputExceededException")
    with pytest.raises(ClientError):
        garden_data.start_turn(GARDEN, "a1", "t2", "hi", NOW)


def test_complete_turn_conditional_on_turn_id_and_converts_floats(table):
    messages = [{"role": "assistant", "content": [{"toolUse": {"input": {"lat": 51.5}}}]}]
    assert garden_data.complete_turn(GARDEN, "a1", "t1", messages, "Water less.") is True
    kwargs = table.update_item.call_args.kwargs
    assert kwargs["Key"] == CHAT_KEY
    assert kwargs["ConditionExpression"] == "#turn_id = :tid"
    vals = kwargs["ExpressionAttributeValues"]
    assert vals[":tid"] == "t1"
    assert vals[":done"] == "done"
    assert vals[":reply"] == "Water less."
    assert vals[":messages"][0]["content"][0]["toolUse"]["input"]["lat"] == Decimal("51.5")


def test_complete_turn_returns_false_for_superseded_turn(table):
    table.update_item.side_effect = _client_error("ConditionalCheckFailedException")
    assert garden_data.complete_turn(GARDEN, "a1", "old", [], "r") is False


def test_complete_turn_raises_item_too_large(table):
    table.update_item.side_effect = _client_error(
        "ValidationException", "Item size has exceeded the maximum allowed size"
    )
    with pytest.raises(garden_data.ChatItemTooLargeError):
        garden_data.complete_turn(GARDEN, "a1", "t1", [], "r")


def test_complete_turn_propagates_other_validation_errors(table):
    table.update_item.side_effect = _client_error("ValidationException", "Invalid UpdateExpression")
    with pytest.raises(ClientError):
        garden_data.complete_turn(GARDEN, "a1", "t1", [], "r")


def test_fail_turn_sets_error_conditional_on_turn_id(table):
    assert garden_data.fail_turn(GARDEN, "a1", "t1", "Please try again.") is True
    kwargs = table.update_item.call_args.kwargs
    assert kwargs["Key"] == CHAT_KEY
    assert kwargs["ConditionExpression"] == "#turn_id = :tid"
    vals = kwargs["ExpressionAttributeValues"]
    assert vals[":error_status"] == "error"
    assert vals[":error"] == "Please try again."
    assert "#messages" not in kwargs["ExpressionAttributeNames"]


def test_fail_turn_returns_false_for_superseded_turn(table):
    table.update_item.side_effect = _client_error("ConditionalCheckFailedException")
    assert garden_data.fail_turn(GARDEN, "a1", "old", "e") is False


def test_delete_chat_thread(table):
    garden_data.delete_chat_thread(GARDEN, "a1")
    table.delete_item.assert_called_once_with(Key=CHAT_KEY)


def test_chat_threads_are_keyed_per_action_log(table):
    garden_data.start_turn(GARDEN, "a1", "t1", "m", NOW)
    garden_data.start_turn(GARDEN, "b2", "t2", "m", NOW)
    keys = [c.kwargs["Key"]["sort_key"] for c in table.update_item.call_args_list]
    assert keys == ["CHAT#a1", "CHAT#b2"]
