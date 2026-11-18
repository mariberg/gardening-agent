"""Data access layer for the WateringSchedule DynamoDB table."""

import os
import logging
from datetime import date, timedelta
from typing import Optional

import boto3
from boto3.dynamodb.conditions import Key, Attr

logger = logging.getLogger(__name__)

_table = None


def _get_table():
    global _table
    if _table is None:
        table_name = os.environ.get("WATERING_SCHEDULE_TABLE_NAME", "WateringSchedule-dev")
        _table = boto3.resource("dynamodb").Table(table_name)
    return _table


def list_due(garden_id: str, today_str: str) -> list[dict]:
    """Return today's watering tasks plus any incomplete overdue tasks.

    Queries:
    1. All tasks for today: SK begins_with "<today>#"
    2. All tasks for the last 30 days that are still incomplete (overdue).

    Args:
        garden_id: The resolved garden ID.
        today_str: ISO date string for today, e.g. "2026-05-16".

    Returns a flat list of WateringTask dicts, deduplicated by
    scheduled_date_instance_id (today items take precedence).
    """
    table = _get_table()

    # 1. Today's tasks (both completed and incomplete)
    today_resp = table.query(
        KeyConditionExpression=(
            Key("garden_id").eq(garden_id)
            & Key("scheduled_date_instance_id").begins_with(f"{today_str}#")
        )
    )
    today_items = today_resp.get("Items", [])

    # 2. Overdue incomplete tasks (scheduled_date < today)
    # Query the last 30 days to bound the scan; TTL should have expired older items.
    overdue_items: list[dict] = []
    today_date = date.fromisoformat(today_str)
    for days_back in range(1, 31):
        past_date = (today_date - timedelta(days=days_back)).isoformat()
        past_resp = table.query(
            KeyConditionExpression=(
                Key("garden_id").eq(garden_id)
                & Key("scheduled_date_instance_id").begins_with(f"{past_date}#")
            ),
            FilterExpression=Attr("completed").eq(False),
        )
        overdue_items.extend(past_resp.get("Items", []))

    # Deduplicate: use SK as key, today items take precedence
    seen: dict[str, dict] = {}
    for item in today_items + overdue_items:
        sk = item.get("scheduled_date_instance_id", "")
        if sk not in seen:
            seen[sk] = item

    return list(seen.values())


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
