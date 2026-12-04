"""Action log route handlers.

Implements:
  GET  /api/v1/action-logs                          (Req 4.1–4.7)
  GET  /api/v1/plants/{instance_id}/action-logs     (Req 5.1–5.6)
  POST /api/v1/plants/{instance_id}/action-logs     (Req 6.1–6.7)
  PATCH /api/v1/action-logs/{action_id}             (Req 7.1–7.5)

The async action-log chat routes (POST/GET/DELETE /action-logs/{id}/chat)
live in routes/agent.py.
"""

from datetime import datetime, timezone

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.dal import garden_data
from src.api.enums import ActionType, LoggedBy, validate_enum
from src.api.errors import ApiError
from src.api.middleware import require_garden
from src.api.services import garden_service

router = Router()


# ---------------------------------------------------------------------------
# Response shape helpers
# ---------------------------------------------------------------------------

def _build_log_response(item: dict) -> dict:
    """Map a raw DynamoDB item to the canonical action log response shape.

    All fields that may be absent default to None or [] rather than being
    omitted, satisfying Req 4.7 / 6.6.
    """
    return {
        "action_id": item.get("action_id"),
        "instance_id": item.get("instance_id"),
        "action_type": item.get("action_type"),
        "title": item.get("title"),
        "notes": item.get("notes"),
        "severity": item.get("severity"),
        "logged_by": item.get("logged_by"),
        "occurred_at": item.get("occurred_at"),
        "is_draft": item.get("is_draft"),
        "image_refs": item.get("image_refs") or [],
        "resolved": item.get("resolved"),
    }


# ---------------------------------------------------------------------------
# 8.1 — GET /api/v1/action-logs  (Req 4.1–4.7)
# ---------------------------------------------------------------------------

@router.get("/action-logs")
@require_garden
def list_action_logs(garden_id: str, user_id: str) -> dict:
    """GET /api/v1/action-logs — list all action logs for the garden with optional filters.

    Query parameters (all optional):
      type      — filter by action_type
      resolved  — "true" or "false"
      date      — "today" or ISO date string (YYYY-MM-DD)

    Requirements: 4.1, 4.2, 4.3, 4.4, 4.5, 4.6, 4.7
    """
    from src.api.router import app  # noqa: PLC0415

    logs = garden_data.list_logs(garden_id)

    # --- query param filters ---
    type_filter = app.current_event.get_query_string_value("type")
    resolved_filter = app.current_event.get_query_string_value("resolved")
    date_filter = app.current_event.get_query_string_value("date")

    if type_filter:
        type_filter = validate_enum("type", type_filter, ActionType)
        logs = [l for l in logs if l.get("action_type") == type_filter]

    if resolved_filter is not None:
        if resolved_filter.lower() == "true":
            resolved_bool = True
        elif resolved_filter.lower() == "false":
            resolved_bool = False
        else:
            resolved_bool = None
        if resolved_bool is not None:
            logs = [l for l in logs if l.get("resolved") == resolved_bool]

    if date_filter:
        if date_filter.lower() == "today":
            target_date = datetime.now(timezone.utc).date()
        else:
            try:
                target_date = datetime.fromisoformat(date_filter).date()
            except ValueError:
                raise ApiError(400, "invalid_date", f"'date' must be 'today' or an ISO date (YYYY-MM-DD), got '{date_filter}'")

        def _matches_date(item: dict) -> bool:
            occurred_at = item.get("occurred_at")
            if not occurred_at:
                return False
            try:
                return datetime.fromisoformat(occurred_at).date() == target_date
            except ValueError:
                return False

        logs = [l for l in logs if _matches_date(l)]

    entries = [_build_log_response(l) for l in logs]
    return {"entries": entries}


# ---------------------------------------------------------------------------
# 8.3 — GET /api/v1/plants/{instance_id}/action-logs  (Req 5.1–5.6)
# ---------------------------------------------------------------------------

@router.get("/plants/<instance_id>/action-logs")
@require_garden
def list_plant_action_logs(instance_id: str, garden_id: str, user_id: str) -> dict:
    """GET /api/v1/plants/{instance_id}/action-logs — paginated logs for one plant.

    Query parameters (all optional):
      limit   — default 20, min 1
      offset  — default 0, min 0

    Requirements: 5.1, 5.2, 5.3, 5.4, 5.5, 5.6
    """
    from src.api.router import app  # noqa: PLC0415

    # Validate plant exists
    plant = garden_data.get_plant(garden_id, instance_id)
    if not plant:
        raise ApiError(404, "not_found", f"Plant instance '{instance_id}' not found in this garden.")

    # Parse pagination params
    raw_limit = app.current_event.get_query_string_value("limit") or "20"
    raw_offset = app.current_event.get_query_string_value("offset") or "0"

    try:
        limit = int(raw_limit)
    except ValueError:
        raise ApiError(400, "invalid_param", "'limit' must be an integer.")
    try:
        offset = int(raw_offset)
    except ValueError:
        raise ApiError(400, "invalid_param", "'offset' must be an integer.")

    limit = max(1, limit)
    offset = max(0, offset)

    result = garden_data.list_logs_paginated(garden_id, instance_id, limit, offset)
    entries = [_build_log_response(item) for item in result["items"]]

    return {
        "entries": entries,
        "total": result["total"],
        "limit": limit,
        "offset": offset,
    }


# ---------------------------------------------------------------------------
# 8.4 — POST /api/v1/plants/{instance_id}/action-logs  (Req 6.1–6.7)
# ---------------------------------------------------------------------------

@router.post("/plants/<instance_id>/action-logs")
@require_garden
def create_plant_action_log(instance_id: str, garden_id: str, user_id: str) -> dict:
    """POST /api/v1/plants/{instance_id}/action-logs — create a new action log entry.

    Required body field: action_type
    Optional body fields: title, notes, severity, logged_by, occurred_at,
                          is_draft, resolved
    (image_refs is accepted but ignored until photo support exists; the
    service always stores an empty list.)

    Requirements: 7.2, 5.1
    """
    from src.api.router import app  # noqa: PLC0415

    body = app.current_event.json_body or {}

    # Validation (plant ownership → 404, enums/timestamps/bools → 400), item
    # format and the write are shared with the agent's create_action_log tool.
    created = garden_service.create_action_log(
        garden_id,
        instance_id,
        action_type=body.get("action_type"),
        title=body.get("title"),
        notes=body.get("notes"),
        severity=body.get("severity"),
        logged_by=body.get("logged_by") or LoggedBy.user.value,
        occurred_at=body.get("occurred_at"),
        is_draft=body.get("is_draft", False),
        resolved=body.get("resolved", False),
    )

    response_item = {
        **created.item,
        "action_id": created.action_id,
        "instance_id": created.instance_id,
        "occurred_at": created.occurred_at,
    }

    from aws_lambda_powertools.event_handler.api_gateway import Response  # noqa: PLC0415
    import json  # noqa: PLC0415

    return Response(
        status_code=201,
        content_type="application/json",
        body=json.dumps(_build_log_response(response_item)),
    )


# ---------------------------------------------------------------------------
# PATCH /api/v1/action-logs/{action_id}  (port spec Req 7.4, 7.5)
# ---------------------------------------------------------------------------

@router.patch("/action-logs/<action_id>")
@require_garden
def patch_action_log(action_id: str, garden_id: str, user_id: str) -> dict:
    """PATCH /api/v1/action-logs/{action_id} — update is_draft and/or image_refs.

    Only is_draft and image_refs are passed through; any other body fields are
    ignored. Validation (log not in garden → 404, non-bool is_draft or
    non-string-list image_refs → 400, nothing to update → 400) lives in
    garden_service.update_action_log.

    Requirements: 7.4, 7.5
    """
    from src.api.router import app  # noqa: PLC0415

    body = app.current_event.json_body or {}
    if not isinstance(body, dict):
        raise ApiError(400, "invalid_body", "Request body must be a JSON object.")

    kwargs = {}
    if "is_draft" in body:
        kwargs["is_draft"] = body["is_draft"]
    if "image_refs" in body:
        kwargs["image_refs"] = body["image_refs"]

    updated = garden_service.update_action_log(garden_id, action_id, **kwargs)
    return _build_log_response(updated)
