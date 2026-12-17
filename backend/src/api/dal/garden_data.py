"""Data access layer for the GardenData DynamoDB table.

Key scheme (partition key ``garden_id``, sort key ``sort_key``):
  sort_key = GARDEN
           | PLANT#<instance_id>
           | LOG#<instance_id>#<occurred_at>#<action_id>
           | PHOTO#<instance_id>#<taken_at>#<photo_id>
           | ANALYSIS#<photo_id>
           | DASHBOARD
           | CHAT#<action_id>
           | CHAT#garden          (the garden-wide chat, see GARDEN_CHAT_ID)
"""

import json
import os
import logging
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from typing import Any, Optional

import boto3
from boto3.dynamodb.conditions import Key, Attr
from botocore.exceptions import ClientError

logger = logging.getLogger(__name__)

_table = None


def _get_table():
    global _table
    if _table is None:
        table_name = os.environ.get("GARDEN_DATA_TABLE_NAME", "GardenData-dev")
        _table = boto3.resource("dynamodb").Table(table_name)
    return _table


def _build_set_update(fields: dict) -> tuple[str, dict, dict]:
    """Build a SET UpdateExpression with placeholder names/values for ``fields``."""
    update_expr = "SET " + ", ".join(f"#f_{k} = :v_{k}" for k in fields)
    expr_names = {f"#f_{k}": k for k in fields}
    expr_vals = {f":v_{k}": v for k, v in fields.items()}
    return update_expr, expr_names, expr_vals


# ---------------------------------------------------------------------------
# Garden Record (metadata + location)
# ---------------------------------------------------------------------------

def get_garden_metadata(garden_id: str) -> Optional[dict]:
    """Get the Garden_Record (name, owner, latitude, longitude, city)."""
    table = _get_table()
    resp = table.get_item(Key={"garden_id": garden_id, "sort_key": "GARDEN"})
    return resp.get("Item")


def create_garden_record(garden_id: str, item: dict) -> bool:
    """Create the Garden_Record (``sort_key = "GARDEN"``) only if it doesn't exist.

    Returns True if created, False if it already existed. Never overwrites.
    """
    record = dict(item)
    record["garden_id"] = garden_id
    record["sort_key"] = "GARDEN"
    record["entity_type"] = "garden"
    try:
        _get_table().put_item(
            Item=record,
            ConditionExpression="attribute_not_exists(garden_id)",
        )
    except ClientError as exc:
        if _is_condition_failure(exc):
            return False
        raise
    return True


def now_precise_iso() -> str:
    """Now in UTC as a fixed-width ISO 8601 string with microseconds (``...:SS.ffffffZ``).

    Fixed width, so two of these compare correctly as plain strings. Used for the
    timestamps that decide whether the dashboard summary is up to date.
    """
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def mark_garden_changed(garden_id: str) -> None:
    """Record on the Garden_Record that the garden's data just changed.

    Sets ``data_changed_at``. The dashboard summary counts as out of date while
    this is later than the summary's ``generated_at``. Does nothing if the
    garden record doesn't exist (the update never creates one).
    """
    try:
        _get_table().update_item(
            Key={"garden_id": garden_id, "sort_key": "GARDEN"},
            UpdateExpression="SET #changed = :now",
            ConditionExpression="attribute_exists(garden_id)",
            ExpressionAttributeNames={"#changed": "data_changed_at"},
            ExpressionAttributeValues={":now": now_precise_iso()},
        )
    except ClientError as exc:
        if not _is_condition_failure(exc):
            raise


def update_garden_location(
    garden_id: str,
    latitude: float,
    longitude: float,
    city: Optional[str] = None,
) -> None:
    """Set the garden's location on the Garden_Record.

    Coordinates are stored as Decimal (DynamoDB does not accept floats).
    ``city`` is only written when provided.
    """
    fields: dict = {
        "latitude": Decimal(str(latitude)),
        "longitude": Decimal(str(longitude)),
    }
    if city is not None:
        fields["city"] = city
    update_expr, expr_names, expr_vals = _build_set_update(fields)
    _get_table().update_item(
        Key={"garden_id": garden_id, "sort_key": "GARDEN"},
        UpdateExpression=update_expr,
        ExpressionAttributeNames=expr_names,
        ExpressionAttributeValues=expr_vals,
    )


# ---------------------------------------------------------------------------
# Plants
# ---------------------------------------------------------------------------

def list_plants(garden_id: str) -> list[dict]:
    """Query all non-removed plant instances for a garden. (Access Pattern #1)"""
    table = _get_table()
    resp = table.query(
        KeyConditionExpression=(
            Key("garden_id").eq(garden_id) & Key("sort_key").begins_with("PLANT#")
        ),
        FilterExpression=Attr("status").ne("removed"),
    )
    return resp.get("Items", [])


def get_plant(garden_id: str, instance_id: str) -> Optional[dict]:
    """Get a single plant instance by garden_id + instance_id. (Access Pattern #2)"""
    table = _get_table()
    resp = table.get_item(
        Key={"garden_id": garden_id, "sort_key": f"PLANT#{instance_id}"}
    )
    return resp.get("Item")


def put_plant(garden_id: str, instance_id: str, item: dict) -> None:
    """Write a new plant instance to GardenData."""
    table = _get_table()
    item = dict(item)
    item["garden_id"] = garden_id
    item["sort_key"] = f"PLANT#{instance_id}"
    item["entity_type"] = "plant"
    item["instance_id"] = instance_id
    table.put_item(Item=item)


def update_plant_fields(garden_id: str, instance_id: str, fields: dict) -> None:
    """Update specific fields on an existing plant instance using UpdateItem."""
    if not fields:
        return
    update_expr, expr_names, expr_vals = _build_set_update(fields)
    _get_table().update_item(
        Key={"garden_id": garden_id, "sort_key": f"PLANT#{instance_id}"},
        UpdateExpression=update_expr,
        ExpressionAttributeNames=expr_names,
        ExpressionAttributeValues=expr_vals,
    )


# ---------------------------------------------------------------------------
# Action Logs
# ---------------------------------------------------------------------------

def list_logs(garden_id: str, sk_prefix: str = "LOG#") -> list[dict]:
    """Query all action logs for a garden, sorted descending. (Access Pattern #6)"""
    table = _get_table()
    resp = table.query(
        KeyConditionExpression=(
            Key("garden_id").eq(garden_id) & Key("sort_key").begins_with(sk_prefix)
        ),
        ScanIndexForward=False,
    )
    return resp.get("Items", [])


def list_logs_for_plant(garden_id: str, instance_id: str) -> list[dict]:
    """Query all action logs for a specific plant instance, sorted descending."""
    return list_logs(garden_id, sk_prefix=f"LOG#{instance_id}#")


def list_logs_paginated(
    garden_id: str, instance_id: str, limit: int = 20, offset: int = 0
) -> dict:
    """Query paginated action logs for a plant instance. (Access Pattern #4)

    Returns {"items": [...], "total": N}.
    Note: offset pagination is implemented by fetching offset+limit items and
    slicing. Suitable at prototype scale; cursor-based pagination can replace
    this without changing the API contract.
    """
    table = _get_table()
    sk_prefix = f"LOG#{instance_id}#"

    # Count query
    count_resp = table.query(
        KeyConditionExpression=(
            Key("garden_id").eq(garden_id) & Key("sort_key").begins_with(sk_prefix)
        ),
        Select="COUNT",
    )
    total = count_resp.get("Count", 0)

    if total == 0 or offset >= total:
        return {"items": [], "total": total}

    # Page query — fetch offset+limit then slice
    fetch_limit = offset + limit
    page_resp = table.query(
        KeyConditionExpression=(
            Key("garden_id").eq(garden_id) & Key("sort_key").begins_with(sk_prefix)
        ),
        ScanIndexForward=False,
        Limit=fetch_limit,
    )
    items = page_resp.get("Items", [])[offset:]
    return {"items": items, "total": total}


def put_log(
    garden_id: str,
    instance_id: str,
    occurred_at: str,
    action_id: str,
    item: dict,
) -> None:
    """Write an action log item to GardenData. (Access Pattern #8)"""
    table = _get_table()
    item = dict(item)
    item["garden_id"] = garden_id
    item["sort_key"] = f"LOG#{instance_id}#{occurred_at}#{action_id}"
    item["entity_type"] = "log"
    item["instance_id"] = instance_id
    item["action_id"] = action_id
    item["occurred_at"] = occurred_at
    table.put_item(Item=item)


def update_log_fields(garden_id: str, sort_key: str, fields: dict) -> None:
    """Update specific fields on an existing action log item using UpdateItem."""
    if not fields:
        return
    update_expr, expr_names, expr_vals = _build_set_update(fields)
    _get_table().update_item(
        Key={"garden_id": garden_id, "sort_key": sort_key},
        UpdateExpression=update_expr,
        ExpressionAttributeNames=expr_names,
        ExpressionAttributeValues=expr_vals,
    )


def get_log_by_id(garden_id: str, action_id: str) -> Optional[dict]:
    """Find an action log by action_id within a garden.

    The sort key encodes instance_id and occurred_at (unknown here), so this
    queries ``begins_with LOG#`` and filters on action_id, following
    LastEvaluatedKey because DynamoDB applies filters per 1 MB page.
    Acceptable at prototype scale; a GSI on action_id would avoid the scan
    of the garden's logs.
    """
    table = _get_table()
    kwargs = {
        "KeyConditionExpression": (
            Key("garden_id").eq(garden_id) & Key("sort_key").begins_with("LOG#")
        ),
        "FilterExpression": Attr("action_id").eq(action_id),
    }
    while True:
        resp = table.query(**kwargs)
        items = resp.get("Items", [])
        if items:
            return items[0]
        last_key = resp.get("LastEvaluatedKey")
        if not last_key:
            return None
        kwargs["ExclusiveStartKey"] = last_key


# ---------------------------------------------------------------------------
# Dashboard Summary
# ---------------------------------------------------------------------------

def get_dashboard_summary(garden_id: str) -> Optional[dict]:
    """Get the cached dashboard summary for a garden. (Access Pattern #3 partial)"""
    table = _get_table()
    resp = table.get_item(Key={"garden_id": garden_id, "sort_key": "DASHBOARD"})
    return resp.get("Item")


def put_dashboard_summary(garden_id: str, item: dict) -> bool:
    """Write or overwrite the dashboard summary for a garden.

    Returns True if written. If ``item`` has a ``generated_at`` and the stored
    summary is newer, nothing is written and False is returned: two summary runs
    can overlap (one per change to the garden), and the run that started first
    must not replace the result of the one that started later.
    """
    item = dict(item)
    item["garden_id"] = garden_id
    item["sort_key"] = "DASHBOARD"
    item["entity_type"] = "dashboard"
    kwargs: dict = {"Item": item}
    if item.get("generated_at"):
        kwargs["ConditionExpression"] = (
            "attribute_not_exists(generated_at) OR generated_at <= :generated_at"
        )
        kwargs["ExpressionAttributeValues"] = {":generated_at": item["generated_at"]}
    try:
        _get_table().put_item(**kwargs)
    except ClientError as exc:
        if _is_condition_failure(exc):
            return False
        raise
    return True


# ---------------------------------------------------------------------------
# Chat Threads (one per action log, sort_key = CHAT#<action_id>)
#
# Failure signalling:
#   * start_turn / complete_turn / fail_turn return ``False`` when their
#     condition expression fails (a fresh turn is already pending, or the
#     thread's current turn_id no longer matches). Routes map a False from
#     start_turn to 409 ``turn_in_progress``; the worker treats False from
#     complete/fail as "superseded" and drops its result.
#   * complete_turn raises ``ChatItemTooLargeError`` when DynamoDB rejects the
#     item for exceeding the 400 KB limit, so the runner can retry with
#     trimmed history. Any other ClientError propagates unchanged.
# ---------------------------------------------------------------------------

TURN_PENDING = "pending"
TURN_DONE = "done"
TURN_ERROR = "error"

#: Thread id of the garden-wide chat. A thread is keyed ``CHAT#<id>``; action log
#: threads use the log's UUID, so this fixed id can never collide with one.
GARDEN_CHAT_ID = "garden"

#: A pending turn older than this is considered abandoned.
STALE_TURN_AFTER = timedelta(minutes=5)


class ChatItemTooLargeError(Exception):
    """The chat thread item would exceed DynamoDB's item size limit."""


def _chat_key(garden_id: str, action_id: str) -> dict:
    return {"garden_id": garden_id, "sort_key": f"CHAT#{action_id}"}


def _iso_utc(dt: datetime) -> str:
    """Fixed-width ISO 8601 UTC (``YYYY-MM-DDTHH:MM:SSZ``) so string comparison is chronological."""
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _now_iso() -> str:
    return _iso_utc(datetime.now(timezone.utc))


def _to_dynamo(value: Any) -> Any:
    """Convert floats to Decimal (boto3 rejects floats) via a JSON round-trip."""
    return json.loads(json.dumps(value), parse_float=Decimal)


def _from_dynamo(value: Any) -> Any:
    """Convert Decimals back to int/float so messages are JSON-serialisable."""
    if isinstance(value, list):
        return [_from_dynamo(v) for v in value]
    if isinstance(value, dict):
        return {k: _from_dynamo(v) for k, v in value.items()}
    if isinstance(value, Decimal):
        return int(value) if value == value.to_integral_value() else float(value)
    return value


def _is_condition_failure(exc: ClientError) -> bool:
    return exc.response.get("Error", {}).get("Code") == "ConditionalCheckFailedException"


def _is_item_too_large(exc: ClientError) -> bool:
    err = exc.response.get("Error", {})
    return (
        err.get("Code") == "ValidationException"
        and "size" in err.get("Message", "").lower()
    )


def get_chat_thread(garden_id: str, action_id: str) -> Optional[dict]:
    """Get the Chat_Thread for an action log, or None if no chat has started."""
    resp = _get_table().get_item(Key=_chat_key(garden_id, action_id))
    item = resp.get("Item")
    if item is None:
        return None
    if "messages" in item:
        item["messages"] = _from_dynamo(item["messages"])
    return item


def start_turn(
    garden_id: str, action_id: str, turn_id: str, message: str, now: datetime
) -> bool:
    """Record a new pending turn on the thread, creating the thread if needed.

    Succeeds unless a turn is pending and started less than 5 minutes before
    ``now``. Returns True if the turn was started, False if one is in progress.
    Existing ``messages`` are preserved; the previous turn's reply/error is cleared.
    """
    now_iso = _iso_utc(now)
    stale_cutoff = _iso_utc(now - STALE_TURN_AFTER)
    try:
        _get_table().update_item(
            Key=_chat_key(garden_id, action_id),
            UpdateExpression=(
                "SET #entity_type = :entity_type, #action_id = :action_id, "
                "#messages = if_not_exists(#messages, :empty), "
                "#turn_id = :tid, #turn_status = :pending, "
                "#turn_started_at = :now, #turn_message = :message, #updated_at = :now "
                "REMOVE #turn_reply, #turn_error"
            ),
            ConditionExpression=(
                "attribute_not_exists(#turn_status) OR #turn_status <> :pending "
                "OR #turn_started_at < :stale_cutoff"
            ),
            ExpressionAttributeNames={
                "#entity_type": "entity_type",
                "#action_id": "action_id",
                "#messages": "messages",
                "#turn_id": "turn_id",
                "#turn_status": "turn_status",
                "#turn_started_at": "turn_started_at",
                "#turn_message": "turn_message",
                "#turn_reply": "turn_reply",
                "#turn_error": "turn_error",
                "#updated_at": "updated_at",
            },
            ExpressionAttributeValues={
                ":entity_type": "chat_thread",
                ":action_id": action_id,
                ":empty": [],
                ":tid": turn_id,
                ":pending": TURN_PENDING,
                ":now": now_iso,
                ":message": message,
                ":stale_cutoff": stale_cutoff,
            },
        )
    except ClientError as exc:
        if _is_condition_failure(exc):
            return False
        raise
    return True


def complete_turn(
    garden_id: str, action_id: str, turn_id: str, messages: list, reply: str
) -> bool:
    """Save the updated conversation and reply, marking the turn done.

    Only applies if ``turn_id`` is still the thread's current turn; returns
    False otherwise (stale worker). Raises ChatItemTooLargeError if the item
    would exceed DynamoDB's size limit.
    """
    try:
        _get_table().update_item(
            Key=_chat_key(garden_id, action_id),
            UpdateExpression=(
                "SET #messages = :messages, #turn_status = :done, "
                "#turn_reply = :reply, #updated_at = :now REMOVE #turn_error"
            ),
            ConditionExpression="#turn_id = :tid",
            ExpressionAttributeNames={
                "#messages": "messages",
                "#turn_status": "turn_status",
                "#turn_reply": "turn_reply",
                "#turn_error": "turn_error",
                "#turn_id": "turn_id",
                "#updated_at": "updated_at",
            },
            ExpressionAttributeValues={
                ":messages": _to_dynamo(messages),
                ":done": TURN_DONE,
                ":reply": reply,
                ":tid": turn_id,
                ":now": _now_iso(),
            },
        )
    except ClientError as exc:
        if _is_condition_failure(exc):
            return False
        if _is_item_too_large(exc):
            raise ChatItemTooLargeError(str(exc)) from exc
        raise
    return True


def fail_turn(garden_id: str, action_id: str, turn_id: str, error: str) -> bool:
    """Mark the turn as error with a user-safe message. History is untouched.

    Returns False if ``turn_id`` is no longer the thread's current turn.
    """
    try:
        _get_table().update_item(
            Key=_chat_key(garden_id, action_id),
            UpdateExpression=(
                "SET #turn_status = :error_status, #turn_error = :error, #updated_at = :now "
                "REMOVE #turn_reply"
            ),
            ConditionExpression="#turn_id = :tid",
            ExpressionAttributeNames={
                "#turn_status": "turn_status",
                "#turn_error": "turn_error",
                "#turn_reply": "turn_reply",
                "#turn_id": "turn_id",
                "#updated_at": "updated_at",
            },
            ExpressionAttributeValues={
                ":error_status": TURN_ERROR,
                ":error": error,
                ":tid": turn_id,
                ":now": _now_iso(),
            },
        )
    except ClientError as exc:
        if _is_condition_failure(exc):
            return False
        raise
    return True


def delete_chat_thread(garden_id: str, action_id: str) -> None:
    """Delete an action log's Chat_Thread. Idempotent."""
    _get_table().delete_item(Key=_chat_key(garden_id, action_id))


# ---------------------------------------------------------------------------
# Photos
# ---------------------------------------------------------------------------

def list_photos(garden_id: str, instance_id: str) -> list[dict]:
    """Query all photos for a plant instance, sorted descending by taken_at. (Access Pattern #11)"""
    table = _get_table()
    resp = table.query(
        KeyConditionExpression=(
            Key("garden_id").eq(garden_id)
            & Key("sort_key").begins_with(f"PHOTO#{instance_id}#")
        ),
        ScanIndexForward=False,
    )
    return resp.get("Items", [])


def get_photo_by_id(garden_id: str, photo_id: str) -> Optional[dict]:
    """Find a photo item by photo_id within a garden.

    Because the SK encodes taken_at (unknown at query time), we query all
    photos and filter in-app. At prototype scale (<100 photos per plant) this
    is fine. A GSI on photo_id would remove the need for a Query+filter.
    """
    table = _get_table()
    resp = table.query(
        KeyConditionExpression=Key("garden_id").eq(garden_id),
        FilterExpression=Attr("photo_id").eq(photo_id) & Attr("entity_type").eq("photo"),
    )
    items = resp.get("Items", [])
    return items[0] if items else None


def put_photo(garden_id: str, instance_id: str, taken_at: str, photo_id: str, item: dict) -> None:
    """Write a photo metadata item to GardenData. (Access Pattern #23)"""
    table = _get_table()
    item = dict(item)
    item["garden_id"] = garden_id
    item["sort_key"] = f"PHOTO#{instance_id}#{taken_at}#{photo_id}"
    item["entity_type"] = "photo"
    item["instance_id"] = instance_id
    item["photo_id"] = photo_id
    item["taken_at"] = taken_at
    table.put_item(Item=item)


# ---------------------------------------------------------------------------
# AI Analysis
# ---------------------------------------------------------------------------

def get_analysis(garden_id: str, photo_id: str) -> Optional[dict]:
    """Get the AI analysis for a photo. (Access Pattern #13)"""
    table = _get_table()
    resp = table.get_item(
        Key={"garden_id": garden_id, "sort_key": f"ANALYSIS#{photo_id}"}
    )
    return resp.get("Item")


def put_analysis(garden_id: str, photo_id: str, item: dict) -> None:
    """Write an AI analysis item. (Access Pattern #24)"""
    table = _get_table()
    item = dict(item)
    item["garden_id"] = garden_id
    item["sort_key"] = f"ANALYSIS#{photo_id}"
    item["entity_type"] = "analysis"
    item["photo_id"] = photo_id
    table.put_item(Item=item)
