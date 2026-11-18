"""Photo route handlers for GET /api/v1/photos/{photo_id} and GET /api/v1/plants/{instance_id}/photos."""

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.errors import ApiError
from src.api.middleware import require_garden
from src.api.dal import garden_data

router = Router()


def _build_photo_response(item: dict) -> dict:
    """Return the canonical photo response shape with all fields defaulting to None."""
    return {
        "photo_id": item.get("photo_id"),
        "instance_id": item.get("instance_id"),
        "taken_at": item.get("taken_at"),
        "url": item.get("url"),
        "caption": item.get("caption"),
        "tag": item.get("tag"),
    }


@router.get("/plants/<instance_id>/photos")
@require_garden
def list_photos(instance_id: str, garden_id: str, user_id: str) -> dict:
    """GET /api/v1/plants/{instance_id}/photos — list photos for a plant instance.

    Requirements: 16.1, 16.2, 16.3, 16.4, 16.5
    """
    from src.api.router import app  # noqa: PLC0415

    plant = garden_data.get_plant(garden_id, instance_id)
    if not plant:
        raise ApiError(
            404,
            "not_found",
            f"Plant instance '{instance_id}' not found in this garden.",
        )

    photos = garden_data.list_photos(garden_id, instance_id)

    # Optional tag filter (Req 16.4)
    tag = app.current_event.get_query_string_value("tag")
    if tag is not None:
        photos = [p for p in photos if p.get("tag") == tag]

    return {"photos": [_build_photo_response(p) for p in photos]}


@router.get("/photos/<photo_id>")
@require_garden
def get_photo(photo_id: str, garden_id: str, user_id: str) -> dict:
    """GET /api/v1/photos/{photo_id} — fetch a single photo with optional analysis.

    Requirements: 17.1, 17.2, 17.3, 17.4
    """
    photo = garden_data.get_photo_by_id(garden_id, photo_id)
    if not photo:
        raise ApiError(
            404,
            "not_found",
            f"Photo '{photo_id}' not found.",
        )

    # Attempt to load analysis — never fail the response if unavailable (Req 17.3)
    analysis = None
    try:
        analysis = garden_data.get_analysis(garden_id, photo_id)
    except Exception:  # noqa: BLE001
        analysis = None

    response = _build_photo_response(photo)
    response["analysis"] = analysis
    return response
