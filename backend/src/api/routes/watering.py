"""Watering route handlers for GET /api/v1/watering/due and POST /api/v1/watering/bulk-log."""

import logging
from datetime import date, datetime, timezone

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.dal import garden_data, watering_schedule
from src.api.errors import ApiError
from src.api.middleware import require_garden
from src.api.routes.plants import _status_label
from src.api.services import garden_service

logger = logging.getLogger(__name__)

router = Router()


@router.get("/watering/due")
@require_garden
def get_watering_due(garden_id: str, user_id: str):
    """Return today's watering tasks plus incomplete overdue tasks (last 30 days).

    ``watering_schedule.list_due`` runs a single key-range query and filters
    in code. Watering_Task items only carry the instance id and nickname, so the
    plant's emoji, location and status are joined in from the garden's plants
    (one extra query) to give the app the full ``due_plants`` shape.

    Requirements: 8.1
    """
    today_date = datetime.now(timezone.utc).date()
    today_str = today_date.isoformat()

    items = watering_schedule.list_due(garden_id, today_str)
    plants_by_id = {}
    if items:
        for plant in garden_data.list_plants(garden_id):
            sort_key = plant.get("sort_key", "")
            if sort_key.startswith("PLANT#"):
                plants_by_id[sort_key.removeprefix("PLANT#")] = plant

    due_plants = []
    for item in items:
        sk = item.get("scheduled_date_instance_id", "")
        # SK format: "<scheduled_date>#<instance_id>"
        parts = sk.split("#", 1)
        scheduled_date_str = parts[0] if parts else ""
        instance_id = parts[1] if len(parts) > 1 else item.get("instance_id", "")

        try:
            scheduled_date = date.fromisoformat(scheduled_date_str)
            days_overdue = max((today_date - scheduled_date).days, 0)
        except (ValueError, TypeError):
            days_overdue = 0

        plant = plants_by_id.get(instance_id, {})
        status = plant.get("status", item.get("status"))
        completed = item.get("completed", False)
        watered_today = bool(completed is True and scheduled_date_str == today_str)

        due_plants.append(
            {
                "instance_id": instance_id,
                "nickname": item.get("plant_nickname") or plant.get("nickname"),
                "emoji": plant.get("emoji", item.get("emoji")),
                "garden_location": plant.get(
                    "garden_location", item.get("garden_location")
                ),
                "status": status,
                "status_label": _status_label(status),
                "next_watering_date": scheduled_date_str,
                "days_overdue": days_overdue,
                "watered_today": watered_today,
            }
        )

    return {"due_plants": due_plants}


@router.post("/watering/bulk-log")
@require_garden
def post_bulk_log(garden_id: str, user_id: str):
    """Log watering for one or more plant instances in bulk.

    All validation and writes go through ``garden_service.bulk_log_watering``,
    which rejects (400) a missing/empty list or any instance outside the
    garden before writing anything.

    Requirements: 8.2, 8.3, 8.4, 8.5
    """
    body = router.current_event.json_body
    if body is None:
        body = {}
    if not isinstance(body, dict):
        raise ApiError(400, "invalid_body", "Request body must be a JSON object.")

    return garden_service.bulk_log_watering(
        garden_id,
        body.get("instance_ids"),
        notes=body.get("notes"),
        occurred_at=body.get("occurred_at"),
        user_id=user_id,
    )
