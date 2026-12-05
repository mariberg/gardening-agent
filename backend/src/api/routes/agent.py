"""Agent route handlers.

Implements:
  POST   /api/v1/agent/session-open                  (async dashboard/watering refresh)
  POST   /api/v1/action-logs/{action_id}/chat        (start an async chat turn)
  GET    /api/v1/action-logs/{action_id}/chat        (poll a chat turn by ?turn_id=)
  DELETE /api/v1/action-logs/{action_id}/chat        (reset the chat thread)

Chat is asynchronous: POST records a pending turn and triggers a ``chat_turn``
Async_Task (run by agent_runner.run_log_chat_turn); the app polls GET until the
turn is done or errored. The garden-wide /agent/chat and photo-analysis routes
are out of scope for this backend.
"""

import uuid
from datetime import datetime, timezone

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.dal import garden_data
from src.api.errors import ApiError
from src.api.middleware import require_garden
from src.api.services import garden_service

router = Router()

#: Error text reported when a pending turn has outlived STALE_TURN_AFTER.
STALE_TURN_MESSAGE = "The assistant took too long to respond. Please try again."


@router.post("/agent/session-open")
@require_garden
def session_open(garden_id: str, user_id: str) -> tuple:
    """POST /api/v1/agent/session-open — trigger async agent session initialisation.

    Always returns 202, even if the trigger fails (the trigger swallows errors).

    Requirements: 11.1, 11.2
    """
    from src.api.router import _get_request_id  # noqa: PLC0415
    from src.api.async_trigger import trigger_async  # noqa: PLC0415

    request_id = _get_request_id()
    try:
        trigger_async(
            {"action": "session_open", "garden_id": garden_id},
            request_id,
        )
    except Exception:  # noqa: BLE001
        pass

    return {"status": "accepted"}, 202


# ---------------------------------------------------------------------------
# Async action-log chat (Req 12)
# ---------------------------------------------------------------------------

@router.post("/action-logs/<action_id>/chat")
@require_garden
def start_chat_turn(action_id: str, garden_id: str, user_id: str) -> tuple:
    """POST /api/v1/action-logs/{action_id}/chat — start an async chat turn.

    Body: {"message": str, "image_refs": [...]}. ``image_refs`` is accepted and
    ignored until photo support exists.

    Returns 202 {turn_id, status: "pending"}; 400 for a missing/blank message;
    404 if the log isn't in this garden; 409 ``turn_in_progress`` if a turn
    started less than 5 minutes ago is still pending.

    Requirements: 12.1, 12.2, 12.3, 12.4, 12.14
    """
    from src.api.router import app, _get_request_id  # noqa: PLC0415
    from src.api.async_trigger import trigger_async  # noqa: PLC0415

    body = app.current_event.json_body or {}
    if not isinstance(body, dict):
        raise ApiError(400, "invalid_body", "Request body must be a JSON object.")

    message = body.get("message")
    if not isinstance(message, str) or not message.strip():
        raise ApiError(400, "missing_field", "'message' is required and must not be blank.")

    # 404 if the log isn't in this garden (also covers other gardens' logs).
    garden_service.get_log_for_chat(garden_id, action_id)

    turn_id = str(uuid.uuid4())
    started = garden_data.start_turn(
        garden_id, action_id, turn_id, message, datetime.now(timezone.utc)
    )
    if not started:
        raise ApiError(
            409,
            "turn_in_progress",
            "The assistant is still answering the previous message. Please wait.",
        )

    trigger_async(
        {
            "action": "chat_turn",
            "garden_id": garden_id,
            "action_id": action_id,
            "turn_id": turn_id,
        },
        _get_request_id(),
    )

    return {"turn_id": turn_id, "status": "pending"}, 202


def _parse_iso(value) -> datetime | None:
    if not isinstance(value, str):
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed


@router.get("/action-logs/<action_id>/chat")
@require_garden
def get_chat_turn(action_id: str, garden_id: str, user_id: str) -> dict:
    """GET /api/v1/action-logs/{action_id}/chat?turn_id= — poll a chat turn.

    Returns {"status": "pending"}, {"status": "done", "reply", "diagnosis_card": null}
    or {"status": "error", "error"}. A turn pending for longer than 5 minutes is
    reported as an error. 404 if ``turn_id`` isn't the thread's current turn (or
    there is no thread); 400 if ``turn_id`` is missing.

    Requirements: 12.5, 12.6, 12.7
    """
    from src.api.router import app  # noqa: PLC0415

    turn_id = app.current_event.get_query_string_value("turn_id")
    if not turn_id:
        raise ApiError(400, "missing_field", "'turn_id' query parameter is required.")

    thread = garden_data.get_chat_thread(garden_id, action_id)
    if not thread or thread.get("turn_id") != turn_id:
        raise ApiError(404, "not_found", f"Chat turn '{turn_id}' not found.")

    status = thread.get("turn_status")

    if status == garden_data.TURN_DONE:
        return {
            "status": "done",
            "reply": thread.get("turn_reply") or "",
            "diagnosis_card": None,
        }

    if status == garden_data.TURN_ERROR:
        return {"status": "error", "error": thread.get("turn_error") or STALE_TURN_MESSAGE}

    # Pending: abandoned turns surface as errors so the app stops polling.
    started_at = _parse_iso(thread.get("turn_started_at"))
    if started_at is None or datetime.now(timezone.utc) - started_at > garden_data.STALE_TURN_AFTER:
        return {"status": "error", "error": STALE_TURN_MESSAGE}
    return {"status": "pending"}


@router.delete("/action-logs/<action_id>/chat")
@require_garden
def delete_chat(action_id: str, garden_id: str, user_id: str) -> dict:
    """DELETE /api/v1/action-logs/{action_id}/chat — reset the log's chat thread.

    Idempotent; always 200.

    Requirements: 12.12
    """
    garden_data.delete_chat_thread(garden_id, action_id)
    return {"status": "deleted"}
