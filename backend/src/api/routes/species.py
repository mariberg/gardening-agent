"""Species catalogue route: GET /api/v1/species.

Lets the app show a "choose a plant type" picker when adding a plant. The
catalogue is shared reference data, so it is not garden-scoped; the route still
requires an authenticated user with a profile like every other route.
"""

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.dal import species
from src.api.middleware import require_garden

router = Router()


@router.get("/species")
@require_garden
def list_species(garden_id: str, user_id: str) -> dict:
    """GET /api/v1/species — the species a user can add, sorted by common name.

    Returns {"species": [{"species_id": "plant#rose", "common_name": "Rose"}, ...]}.
    Items without an id or a name are skipped.
    """
    items = [
        {"species_id": s["plant_id"], "common_name": s["common_name"]}
        for s in species.list_species()
        if s.get("plant_id") and s.get("common_name")
    ]
    items.sort(key=lambda s: s["common_name"].lower())
    return {"species": items}
