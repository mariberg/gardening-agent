"""Data access layer for the WateringSchedule DynamoDB table."""

import os
import logging
from datetime import date, datetime, timedelta, timezone
from typing import Optional

import boto3
from boto3.dynamodb.conditions import Key

logger = logging.getLogger(__name__)

_table = None


def _get_table():
    global _table
    if _table is None:
        table_name = os.environ.get("WATERING_SCHEDULE_TABLE_NAME", "WateringSchedule-dev")
        _table = boto3.resource("dynamodb").Table(table_name)
    return _table


DUE_LOOKBACK_DAYS = 30


def _sort_key(scheduled_date: str, instance_id: str) -> str:
    return f"{scheduled_date}#{instance_id}"


def _ttl_for(scheduled_date: str) -> int:
    """Epoch seconds for 00:00:00 UTC two days after ``scheduled_date``.

    That instant is the end of ``scheduled_date`` (midnight UTC at the start
    of the following day) plus one day. Example: "2026-05-16" ->
    2026-05-18T00:00:00Z.
    """
    d = date.fromisoformat(scheduled_date) + timedelta(days=2)
    return int(datetime(d.year, d.month, d.day, tzinfo=timezone.utc).timestamp())


def list_due(garden_id: str, today_str: str) -> list[dict]:
    """Return today's watering tasks plus any incomplete overdue tasks.

    Runs ONE key-range Query (following pagination):
        garden_id = :g AND scheduled_date_instance_id
            BETWEEN "<today-30>#" AND "<today>#\\uffff"
    and then keeps every item scheduled for today (completed or not) plus
    earlier items whose ``completed`` attribute is ``False``.

    Args:
        garden_id: The resolved garden ID.
        today_str: ISO date string for today, e.g. "2026-05-16".
    """
    table = _get_table()
    today_date = date.fromisoformat(today_str)
    from_date = (today_date - timedelta(days=DUE_LOOKBACK_DAYS)).isoformat()
    today_prefix = f"{today_str}#"

    query_kwargs: dict = {
        "KeyConditionExpression": (
            Key("garden_id").eq(garden_id)
            & Key("scheduled_date_instance_id").between(
                f"{from_date}#", f"{today_str}#\uffff"
            )
        )
    }

    result: list[dict] = []
    while True:
        resp = table.query(**query_kwargs)
        for item in resp.get("Items", []):
            sk = item.get("scheduled_date_instance_id", "")
            if sk.startswith(today_prefix) or item.get("completed") is False:
                result.append(item)
        last_key = resp.get("LastEvaluatedKey")
        if not last_key:
            break
        query_kwargs["ExclusiveStartKey"] = last_key
    return result


def put_tasks(garden_id: str, tasks: list[dict]) -> list[dict]:
    """Write watering tasks with ``batch_writer``; returns the written items.

    Input task shape (built by ``garden_service.save_watering_tasks``)::

        {
            "scheduled_date": "YYYY-MM-DD",   # required
            "instance_id": str,               # required
            "plant_nickname": str,            # optional, default ""
            "watering_notes": str,            # optional, default ""
        }

    Each item is keyed ``<scheduled_date>#<instance_id>``, so saving the same
    task again overwrites the existing item (and resets ``completed`` to
    False). ``ttl`` is computed by ``_ttl_for``. Validation of ownership and
    field values is the service layer's job.
    """
    table = _get_table()
    items = [
        {
            "garden_id": garden_id,
            "scheduled_date_instance_id": _sort_key(t["scheduled_date"], t["instance_id"]),
            "instance_id": t["instance_id"],
            "plant_nickname": t.get("plant_nickname") or "",
            "watering_notes": t.get("watering_notes") or "",
            "completed": False,
            "ttl": _ttl_for(t["scheduled_date"]),
        }
        for t in tasks
    ]
    if not items:
        return []
    with table.batch_writer(overwrite_by_pkeys=["garden_id", "scheduled_date_instance_id"]) as batch:
        for item in items:
            batch.put_item(Item=item)
    return items


def mark_completed(
    garden_id: str,
    scheduled_date_instance_id: str,
    completed_by: Optional[str] = None,
    completed_at: Optional[str] = None,
) -> None:
    """Mark a watering task as completed. (Access Pattern #26)"""
    table = _get_table()
    update_expr = "SET #completed = :true"
    expr_names = {"#completed": "completed"}
    expr_vals: dict = {":true": True}

    if completed_by:
        update_expr += ", #completed_by = :completed_by"
        expr_names["#completed_by"] = "completed_by"
        expr_vals[":completed_by"] = completed_by

    if completed_at:
        update_expr += ", #completed_at = :completed_at"
        expr_names["#completed_at"] = "completed_at"
        expr_vals[":completed_at"] = completed_at

    table.update_item(
        Key={
            "garden_id": garden_id,
            "scheduled_date_instance_id": scheduled_date_instance_id,
        },
        UpdateExpression=update_expr,
        ExpressionAttributeNames=expr_names,
        ExpressionAttributeValues=expr_vals,
    )
