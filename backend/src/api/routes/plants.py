"""Plant route handlers for GET /api/v1/plants and GET /api/v1/plants/{instance_id}."""

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.errors import ApiError
from src.api.middleware import require_garden
from src.api.dal import garden_data, species

router = Router()

# Status label mapping (Req 2.4, 3.3)
_STATUS_LABELS = {
    "thriving": "Thriving",
    "needs_attention": "Needs attention",
    "alert": "Alert",
}


def _status_label(status: str | None) -> str | None:
    """Convert a raw status value to its human-readable label."""
    if status is None:
        return None
    return _STATUS_LABELS.get(status, status.replace("_", " ").title())


def _build_plant_response(plant: dict, species_data: dict | None) -> dict:
    """Merge plant item and species data into the canonical 13-field response shape.

    Missing fields default to None rather than being omitted (Req 2.4, 3.3).
    """
    # Extract instance_id from sort_key by stripping the PLANT# prefix
    sort_key = plant.get("sort_key", "")
    instance_id = sort_key.removeprefix("PLANT#") if sort_key.startswith("PLANT#") else plant.get("instance_id")

    # Species join fields
    species_common_name = None
    species_latin_name = None
    sun_requirement = None
    if species_data:
        species_common_name = species_data.get("common_name")
        species_latin_name = species_data.get("scientific_name")
        sun_requirement = species_data.get("sunlight_requirement")

    status = plant.get("status")

    return {
        "instance_id": instance_id,
        "species_id": plant.get("species_id"),
        "nickname": plant.get("nickname"),
        "emoji": plant.get("emoji"),
        "species_common_name": species_common_name,
        "species_latin_name": species_latin_name,
        "garden_location": plant.get("garden_location"),
        "planted_at": plant.get("planted_at"),
        "status": status,
        "status_label": _status_label(status),
        "next_watering_date": plant.get("next_watering_date"),
        "sun_requirement": sun_requirement,
        "updated_at": plant.get("updated_at"),
    }


@router.get("/plants")
@require_garden
def list_plants(garden_id: str, user_id: str) -> dict:
    """GET /api/v1/plants — list all non-removed plants with species join.

    Requirements: 2.1, 2.2, 2.3, 2.4, 2.5
    """
    plants = garden_data.list_plants(garden_id)

    result = []
    for plant in plants:
        species_id = plant.get("species_id")
        species_data = species.get_species(species_id) if species_id else None
        result.append(_build_plant_response(plant, species_data))

    return {"plants": result}


@router.get("/plants/<instance_id>")
@require_garden
def get_plant(instance_id: str, garden_id: str, user_id: str) -> dict:
    """GET /api/v1/plants/{instance_id} — single plant detail with ai_insight_text.

    Requirements: 3.1, 3.2, 3.3, 3.4, 3.5
    """
    plant = garden_data.get_plant(garden_id, instance_id)
    if not plant:
        raise ApiError(
            404,
            "not_found",
            f"Plant instance '{instance_id}' not found in this garden.",
        )

    species_id = plant.get("species_id")
    species_data = species.get_species(species_id) if species_id else None

    response = _build_plant_response(plant, species_data)
    # Add ai_insight_text (single-plant endpoint only — Req 3.3)
    response["ai_insight_text"] = plant.get("ai_insight_text")

    return response
