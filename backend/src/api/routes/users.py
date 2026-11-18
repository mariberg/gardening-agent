"""User route handlers for GET/PATCH /api/v1/users/me and GET /api/v1/users/me/stats."""

import logging

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.dal import garden_data, user_profiles
from src.api.errors import ApiError
from src.api.middleware import require_garden

logger = logging.getLogger(__name__)

router = Router()


def _build_user_response(profile: dict) -> dict:
    """Build the canonical user response shape from a UserProfile record."""
    return {
        "user_id": profile["user_id"],
        "name": profile.get("display_name"),
        "email": profile.get("email"),
        "location": {
            "latitude": profile.get("latitude"),
            "longitude": profile.get("longitude"),
        },
        "created_at": profile.get("created_at"),
    }


@router.get("/users/me")
@require_garden
def get_me(garden_id: str, user_id: str) -> dict:
    """GET /api/v1/users/me — return the current user's profile.

    Requirements: 12.1, 12.2, 12.3
    """
    profile = user_profiles.get_profile(user_id)
    if not profile:
        raise ApiError(404, "not_found", "User profile not found.")

    return _build_user_response(profile)


@router.get("/users/me/stats")
@require_garden
def get_me_stats(garden_id: str, user_id: str) -> dict:
    """GET /api/v1/users/me/stats — return garden-level statistics for the current user.

    Requirements: 13.1, 13.2
    """
    plants = garden_data.list_plants(garden_id)
    total_plants = len(plants)

    logs = garden_data.list_logs(garden_id)
    total_actions = len(logs)

    active_issues = sum(
        1
        for log in logs
        if log.get("action_type") == "issue_found" and not log.get("resolved")
    )

    return {
        "total_plants": total_plants,
        "active_issues": active_issues,
        "total_actions": total_actions,
    }


@router.patch("/users/me")
@require_garden
def patch_me(garden_id: str, user_id: str) -> dict:
    """PATCH /api/v1/users/me — partial update of the current user's profile.

    Accepts optional fields: name (string) and location (dict with latitude/longitude).
    At least one must be provided (Req 14.1). Only the supplied fields are written
    to the database; other attributes are left unchanged (Req 14.2, 14.3).

    Requirements: 14.1, 14.2, 14.3, 14.4, 14.5
    """
    from src.api.router import app  # noqa: PLC0415

    body = app.current_event.json_body or {}

    name = body.get("name")
    location = body.get("location")

    if name is None and location is None:
        raise ApiError(
            400,
            "validation_error",
            "At least one of 'name' or 'location' must be provided.",
        )

    fields: dict = {}

    if name is not None:
        fields["display_name"] = name

    if location is not None:
        # location may arrive as a dict or, in edge cases, a string — handle both
        if isinstance(location, dict):
            fields["latitude"] = location.get("latitude")
            fields["longitude"] = location.get("longitude")
        else:
            # Treat a non-dict location as a raw string stored under "location"
            fields["location"] = location

    user_profiles.update_profile(user_id, fields)

    updated_profile = user_profiles.get_profile(user_id)
    if not updated_profile:
        raise ApiError(404, "not_found", "User profile not found after update.")

    return _build_user_response(updated_profile)
