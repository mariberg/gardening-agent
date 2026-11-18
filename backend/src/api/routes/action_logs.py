"""Action log route handlers.

Implements:
  GET  /api/v1/action-logs                          (Req 4.1–4.7)
  GET  /api/v1/plants/{instance_id}/action-logs     (Req 5.1–5.6)
  POST /api/v1/plants/{instance_id}/action-logs     (Req 6.1–6.7)
  PATCH /api/v1/action-logs/{action_id}             (Req 7.1–7.5)
  POST /api/v1/action-logs/{action_id}/chat         (Req 8.1–8.6)
"""

import uuid
from datetime import datetime, timezone

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.dal import garden_data
from src.api.enums import ActionType, LoggedBy, Severity, validate_enum
from src.api.errors import ApiError
from src.api.middleware import require_garden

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
                          is_draft, image_refs, resolved

    Requirements: 6.1, 6.2, 6.3, 6.4, 6.5, 6.6, 6.7
    """
    from src.api.router import app  # noqa: PLC0415

    # Validate plant exists
    plant = garden_data.get_plant(garden_id, instance_id)
    if not plant:
        raise ApiError(404, "not_found", f"Plant instance '{instance_id}' not found in this garden.")

    body = app.current_event.json_body or {}

    # Required field: action_type
    raw_action_type = body.get("action_type")
    if not raw_action_type:
        raise ApiError(400, "missing_field", "'action_type' is required.")
    action_type = validate_enum("action_type", raw_action_type, ActionType)

    # Optional validated enums
    raw_severity = body.get("severity")
    severity = validate_enum("severity", raw_severity, Severity) if raw_severity else None

    raw_logged_by = body.get("logged_by")
    logged_by = validate_enum("logged_by", raw_logged_by, LoggedBy) if raw_logged_by else None

    # Generate IDs and timestamps
    action_id = str(uuid.uuid4())
    occurred_at = body.get("occurred_at") or datetime.now(timezone.utc).isoformat()

    # Build the item
    item = {
        "action_type": action_type,
        "title": body.get("title"),
        "notes": body.get("notes"),
        "severity": severity,
        "logged_by": logged_by,
        "is_draft": body.get("is_draft", False),
        "image_refs": body.get("image_refs") or [],
        "resolved": body.get("resolved", False),
    }

    garden_data.put_log(
        garden_id=garden_id,
        instance_id=instance_id,
        occurred_at=occurred_at,
        action_id=action_id,
        item=item,
    )

    response_item = dict(item)
    response_item["action_id"] = action_id
    response_item["instance_id"] = instance_id
    response_item["occurred_at"] = occurred_at

    from aws_lambda_powertools.event_handler.api_gateway import Response  # noqa: PLC0415
    import json  # noqa: PLC0415

    return Response(
        status_code=201,
        content_type="application/json",
        body=json.dumps(_build_log_response(response_item)),
    )


# ---------------------------------------------------------------------------
# 8.5 — PATCH /api/v1/action-logs/{action_id}  (Req 7.1–7.5)
# ---------------------------------------------------------------------------

@router.patch("/action-logs/<action_id>")
@require_garden
def patch_action_log(action_id: str, garden_id: str, user_id: str) -> dict:
    """PATCH /api/v1/action-logs/{action_id} — update is_draft and/or image_refs.

    Only accepts: is_draft, image_refs  (other fields are ignored).

    Requirements: 7.1, 7.2, 7.3, 7.4, 7.5
    """
    from src.api.router import app  # noqa: PLC0415

    # Find the log item by scanning all logs for this garden
    all_logs = garden_data.list_logs(garden_id)
    item = next((l for l in all_logs if l.get("action_id") == action_id), None)
    if not item:
        raise ApiError(404, "not_found", f"Action log '{action_id}' not found in this garden.")

    body = app.current_event.json_body or {}

    # Accept only is_draft and image_refs
    patch_fields = {}
    if "is_draft" in body:
        patch_fields["is_draft"] = body["is_draft"]
    if "image_refs" in body:
        patch_fields["image_refs"] = body["image_refs"]

    if patch_fields:
        garden_data.update_log_fields(garden_id, item["sort_key"], patch_fields)

    # Re-fetch the updated item to return the authoritative state
    updated_logs = garden_data.list_logs(garden_id)
    updated_item = next((l for l in updated_logs if l.get("action_id") == action_id), None)
    if not updated_item:
        raise ApiError(404, "not_found", f"Action log '{action_id}' not found after update.")

    return _build_log_response(updated_item)


# ---------------------------------------------------------------------------
# 8.7 — POST /api/v1/action-logs/{action_id}/chat  (Req 8.1–8.6)
# ---------------------------------------------------------------------------

@router.post("/action-logs/<action_id>/chat")
@require_garden
def chat_action_log(action_id: str, garden_id: str, user_id: str) -> dict:
    """POST /api/v1/action-logs/{action_id}/chat — AI chat about an action log entry.

    Required body field: message

    Requirements: 8.1, 8.2, 8.3, 8.4, 8.5, 8.6
    """
    from src.api.router import app  # noqa: PLC0415

    # Find the log
    all_logs = garden_data.list_logs(garden_id)
    action_log = next((l for l in all_logs if l.get("action_id") == action_id), None)
    if not action_log:
        raise ApiError(404, "not_found", f"Action log '{action_id}' not found in this garden.")

    body = app.current_event.json_body or {}
    message = body.get("message", "")
    if not message or not str(message).strip():
        raise ApiError(400, "missing_field", "'message' is required and must be non-empty.")

    # Call AI agent via Bedrock
    try:
        import boto3
        import json as _json
        import os as _os

        bedrock = boto3.client(
            "bedrock-runtime",
            region_name=_os.environ.get("BEDROCK_REGION", "eu-west-2"),
        )
        prompt = f"Action log context: {action_log.get('notes', '')}. User question: {message}"
        response = bedrock.invoke_model(
            modelId="amazon.nova-lite-v1:0",
            body=_json.dumps({"messages": [{"role": "user", "content": [{"text": prompt}]}]}),
            contentType="application/json",
            accept="application/json",
        )
        body_bytes = _json.loads(response["body"].read())
        reply_text = body_bytes["output"]["message"]["content"][0]["text"]
    except Exception as exc:
        raise ApiError(502, "ai_unavailable", "AI service is currently unavailable.") from exc

    return {"reply": reply_text, "diagnosis_card": None}
