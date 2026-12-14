"""User route handlers for GET/PATCH /api/v1/users/me and GET /api/v1/users/me/stats.

Identity (``garden_id``, ``user_id``) always comes from ``require_garden``.
The display name lives on the User_Profile; the location lives on the
Garden_Record (GardenData, ``sort_key = "GARDEN"``), never on the profile.
"""

import logging
import math
from decimal import Decimal
from typing import Any, Optional

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.dal import garden_data, user_profiles
from src.api.errors import ApiError
from datetime import datetime, timezone

from src.api.middleware import get_claims, require_garden

logger = logging.getLogger(__name__)

router = Router()


def _to_float(value: Any) -> Optional[float]:
    """Convert a DynamoDB Decimal (or number) to float for JSON output."""
    if value is None:
        return None
    if isinstance(value, Decimal):
        return float(value)
    return value


def _build_user_response(profile: dict, garden: Optional[dict]) -> dict:
    """Build the canonical user response shape.

    Name/email/created_at come from the User_Profile; location comes from the
    Garden_Record. The shape is unchanged from the original contract.
    """
    garden = garden or {}
    location = {
        "latitude": _to_float(garden.get("latitude")),
        "longitude": _to_float(garden.get("longitude")),
    }
    # ``city`` is optional and additive: the app shows it as the place name and
    # falls back to the coordinates when it is absent.
    if garden.get("city"):
        location["city"] = garden["city"]
    return {
        "user_id": profile["user_id"],
        "name": profile.get("display_name"),
        "email": profile.get("email"),
        "location": location,
        "created_at": profile.get("created_at"),
    }


def _parse_coordinate(value: Any, field: str, limit: float) -> float:
    """Validate a latitude/longitude value: a finite number within ±limit."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ApiError(400, "validation_error", f"'location.{field}' must be a number.")
    number = float(value)
    if not math.isfinite(number) or not -limit <= number <= limit:
        raise ApiError(
            400,
            "validation_error",
            f"'location.{field}' must be between -{limit:g} and {limit:g}.",
        )
    return number


def _parse_location(location: Any) -> tuple[float, float, Optional[str]]:
    """Validate the PATCH ``location`` object. Rejects rather than corrects."""
    if not isinstance(location, dict):
        raise ApiError(
            400,
            "validation_error",
            "'location' must be an object with 'latitude' and 'longitude'.",
        )
    latitude = _parse_coordinate(location.get("latitude"), "latitude", 90)
    longitude = _parse_coordinate(location.get("longitude"), "longitude", 180)

    city = location.get("city")
    if city is not None:
        if not isinstance(city, str) or not city.strip():
            raise ApiError(400, "validation_error", "'location.city' must be a non-empty string.")
        city = city.strip()
    return latitude, longitude, city


def _display_name_from_claims(claims: dict) -> str:
    """Pick a display name: the ``name`` claim, else the email's local part."""
    name = (claims.get("name") or "").strip()
    if not name:
        name = (claims.get("email") or "").split("@")[0].strip()
    return (name or "Gardener")[:100]


@router.post("/users/me")
def provision_me():
    """POST /api/v1/users/me — make sure the signed-in user has a profile and garden.

    Called by the app after sign-in. It is deliberately not behind
    ``require_garden`` (a brand-new user has no profile yet), so it reads the
    verified ``sub`` from the authorizer claims itself and only ever creates
    records for that user.

    Idempotent and race-safe: if the profile already exists it is returned
    unchanged (200); otherwise a garden (id ``garden-<sub>``) and a profile are
    created with conditional writes (201). Location is set later via PATCH.
    """
    claims = get_claims()
    sub = (claims.get("sub") or "").strip()
    if not sub:
        raise ApiError(401, "invalid_sub", "Token sub claim is missing.")

    existing = user_profiles.get_profile(sub)
    if existing:
        garden = garden_data.get_garden_metadata(existing["garden_id"])
        return _build_user_response(existing, garden)

    garden_id = f"garden-{sub}"
    name = _display_name_from_claims(claims)
    created_at = datetime.now(timezone.utc).isoformat()

    # Garden first: a profile must never point at a garden that doesn't exist.
    garden_data.create_garden_record(garden_id, {
        "garden_name": f"{name}'s Garden",
        "owner_user_id": sub,
        "created_at": created_at,
    })

    profile = {
        "user_id": sub,
        "garden_id": garden_id,
        "display_name": name,
        "created_at": created_at,
    }
    email = (claims.get("email") or "").strip()
    if email:
        profile["email"] = email

    if not user_profiles.create_profile(profile):
        # Another request created it first: return what is stored.
        profile = user_profiles.get_profile(sub) or profile
        return _build_user_response(profile, garden_data.get_garden_metadata(garden_id))

    return _build_user_response(profile, garden_data.get_garden_metadata(garden_id)), 201


@router.get("/users/me")
@require_garden
def get_me(garden_id: str, user_id: str) -> dict:
    """GET /api/v1/users/me — return the current user's profile.

    ``location`` is read from the Garden_Record of the resolved garden.

    Requirements: 3.5, 9.1
    """
    profile = user_profiles.get_profile(user_id)
    if not profile:
        raise ApiError(404, "not_found", "User profile not found.")

    return _build_user_response(profile, garden_data.get_garden_metadata(garden_id))


@router.get("/users/me/stats")
@require_garden
def get_me_stats(garden_id: str, user_id: str) -> dict:
    """GET /api/v1/users/me/stats — return garden-level statistics for the current user.

    Requirements: 9.1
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

    - ``name`` (non-empty string) → ``display_name`` on the User_Profile.
    - ``location`` ({latitude, longitude, city?}) → the Garden_Record.

    At least one must be provided. All input is validated before any write.
    Returns the same shape as GET /users/me.

    Requirements: 3.4, 9.1, 9.2, 9.3
    """
    from src.api.router import app  # noqa: PLC0415

    body = app.current_event.json_body or {}
    if not isinstance(body, dict):
        raise ApiError(400, "validation_error", "Request body must be a JSON object.")

    name = body.get("name")
    location = body.get("location")

    if name is None and location is None:
        raise ApiError(
            400,
            "validation_error",
            "At least one of 'name' or 'location' must be provided.",
        )

    # Validate everything first so an invalid field causes no partial write.
    if name is not None:
        if not isinstance(name, str) or not name.strip():
            raise ApiError(400, "validation_error", "'name' must be a non-empty string.")
        name = name.strip()

    parsed_location = _parse_location(location) if location is not None else None

    if name is not None:
        user_profiles.update_profile(user_id, {"display_name": name})

    if parsed_location is not None:
        latitude, longitude, city = parsed_location
        garden_data.update_garden_location(garden_id, latitude, longitude, city)

    updated_profile = user_profiles.get_profile(user_id)
    if not updated_profile:
        raise ApiError(404, "not_found", "User profile not found after update.")

    return _build_user_response(updated_profile, garden_data.get_garden_metadata(garden_id))
