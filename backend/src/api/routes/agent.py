"""Agent route handlers for POST /api/v1/agent/session-open and POST /api/v1/agent/analyse-photo."""

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.errors import ApiError
from src.api.middleware import require_garden
from src.api.dal import garden_data

router = Router()


@router.post("/agent/session-open")
@require_garden
def session_open(garden_id: str, user_id: str) -> tuple:
    """POST /api/v1/agent/session-open — trigger async agent session initialisation.

    Requirements: 20.1, 20.2, 20.3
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


@router.post("/agent/analyse-photo")
@require_garden
def analyse_photo(garden_id: str, user_id: str) -> tuple:
    """POST /api/v1/agent/analyse-photo — trigger async AI photo analysis.

    Requirements: 21.1, 21.2, 21.3, 21.4, 21.5
    """
    from src.api.router import app, _get_request_id  # noqa: PLC0415
    from src.api.async_trigger import trigger_async  # noqa: PLC0415

    body = app.current_event.json_body or {}

    photo_id = body.get("photo_id")
    instance_id = body.get("instance_id")
    action_id = body.get("action_id")

    # Validate required fields (Req 21.2)
    if not photo_id:
        raise ApiError(400, "missing_field", "'photo_id' is required.")
    if not instance_id:
        raise ApiError(400, "missing_field", "'instance_id' is required.")

    # Validate plant exists in this garden (Req 21.3)
    plant = garden_data.get_plant(garden_id, instance_id)
    if not plant:
        raise ApiError(
            400,
            "not_found",
            f"Plant instance '{instance_id}' not found in this garden.",
        )

    request_id = _get_request_id()
    try:
        trigger_async(
            {
                "action": "analyse_photo",
                "photo_id": photo_id,
                "instance_id": instance_id,
                "action_id": action_id,
                "garden_id": garden_id,
            },
            request_id,
        )
    except Exception:  # noqa: BLE001
        pass

    return {"status": "accepted"}, 202
