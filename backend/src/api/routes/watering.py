"""Watering route handlers for GET /api/v1/watering/due and POST /api/v1/watering/bulk-log."""

import logging
import uuid
from datetime import date, datetime, timezone

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.async_trigger import trigger_async
from src.api.dal import garden_data, watering_schedule
from src.api.errors import ApiError
from src.api.middleware import require_garden

logger = logging.getLogger(__name__)

router = Router()


@router.get("/watering/due")
@require_garden
def get_watering_due(garden_id: str, user_id: str):
    """Return today's due watering tasks plus any incomplete overdue tasks.

    Requirements: 9.1–9.5
    """
    today_date = datetime.now(timezone.utc).date()
    today_str = today_date.isoformat()

    items = watering_schedule.list_due(garden_id, today_str)

    due_plants = []
    for item in items:
        sk = item.get("scheduled_date_instance_id", "")
        # SK format: "<scheduled_date>#<instance_id>"
        parts = sk.split("#", 1)
        scheduled_date_str = parts[0] if parts else ""
        instance_id = parts[1] if len(parts) > 1 else item.get("instance_id", "")

        # Compute days_overdue
        try:
            scheduled_date = date.fromisoformat(scheduled_date_str)
            if scheduled_date == today_date:
                days_overdue = 0
            else:
                days_overdue = (today_date - scheduled_date).days
        except (ValueError, TypeError):
            days_overdue = 0

        # watered_today: completed AND scheduled_date is today
        completed = item.get("completed", False)
        watered_today = bool(completed is True and scheduled_date_str == today_str)

        due_plants.append(
            {
                "instance_id": instance_id,
                "nickname": item.get("plant_nickname"),
                "emoji": item.get("emoji", None),
                "garden_location": item.get("garden_location", None),
                "status": item.get("status", None),
                "next_watering_date": scheduled_date_str,
                "days_overdue": days_overdue,
                "watered_today": watered_today,
            }
        )

    return {"due_plants": due_plants}


@router.post("/watering/bulk-log")
@require_garden
def post_bulk_log(garden_id: str, user_id: str):
    """Log watering actions for one or more plant instances in bulk.

    Requirements: 10.1–10.6
    """
    body = router.current_event.json_body or {}

    instance_ids = body.get("instance_ids")
    notes = body.get("notes")
    occurred_at_override = body.get("occurred_at")

    # Validate instance_ids present and non-empty
    if not instance_ids:
        raise ApiError(400, "missing_instance_ids", "instance_ids is required and must be non-empty.")

    # Validate each instance_id belongs to this garden
    unrecognised = []
    for iid in instance_ids:
        plant = garden_data.get_plant(garden_id, iid)
        if not plant:
            unrecognised.append(iid)

    if unrecognised:
        raise ApiError(
            400,
            "unrecognised_instance_ids",
            f"The following instance_ids were not found in this garden: {unrecognised}",
        )

    # Determine occurred_at timestamp
    now_utc = datetime.now(timezone.utc).isoformat()
    occurred_at = occurred_at_override or now_utc

    # Write a log entry for each instance_id
    created = []
    for iid in instance_ids:
        action_id = str(uuid.uuid4())
        garden_data.put_log(
            garden_id=garden_id,
            instance_id=iid,
            occurred_at=occurred_at,
            action_id=action_id,
            item={
                "action_type": "watered",
                "logged_by": "user",
                "notes": notes,
                "is_draft": False,
            },
        )
        created.append(
            {
                "action_id": action_id,
                "instance_id": iid,
                "action_type": "watered",
                "occurred_at": occurred_at,
            }
        )

    # Fire-and-forget async recalculation — never block the response
    try:
        request_id = getattr(router.current_event.request_context, "request_id", "bulk-log")
        trigger_async(
            {
                "action": "recalculate_watering",
                "garden_id": garden_id,
                "instance_ids": instance_ids,
            },
            request_id=request_id,
        )
    except Exception:  # noqa: BLE001
        logger.exception("Failed to trigger async recalculate_watering after bulk-log")

    return {"logged_count": len(created), "created": created}
