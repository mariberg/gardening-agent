"""Care instruction route handlers for GET /api/v1/plants/{instance_id}/care-instructions and POST /api/v1/care-instructions.

Instructions created through the API are private to the creating garden
(stored with its ``garden_id``). Instructions without a ``garden_id`` (seeded
data) are shared and visible to everyone.
"""

import uuid
from datetime import datetime, timezone

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.errors import ApiError
from src.api.middleware import require_garden
from src.api.dal import garden_data
from src.api.dal import care_instructions as care_instructions_dal
from src.api.enums import SourceType, Scope, validate_enum

router = Router()


def _build_instruction_response(item: dict) -> dict:
    """Return the canonical care instruction response shape."""
    return {
        "instruction_id": item.get("instruction_id"),
        "species_id": item.get("species_id"),
        "title": item.get("title"),
        "body": item.get("content"),
        "source_type": item.get("source_type"),
        "source_url": item.get("source_url"),
        "created_at": item.get("created_at"),
        "ai_verified": item.get("ai_verified"),
        "ai_confidence": item.get("ai_confidence"),
    }


@router.get("/plants/<instance_id>/care-instructions")
@require_garden
def list_care_instructions(instance_id: str, garden_id: str, user_id: str) -> dict:
    """GET /api/v1/plants/{instance_id}/care-instructions — list care instructions for a plant's species.

    Requirements: 18.1, 18.2, 18.3, 18.4, 18.5, 18.6
    """
    from src.api.router import app  # noqa: PLC0415

    plant = garden_data.get_plant(garden_id, instance_id)
    if not plant:
        raise ApiError(
            404,
            "not_found",
            f"Plant instance '{instance_id}' not found in this garden.",
        )

    species_id = plant.get("species_id")
    # Instructions a user adds are private to their garden: they carry the
    # creator's garden_id. Seeded/shared instructions have none. Filter here, on
    # the server, so another garden's instructions are never returned.
    instructions = [
        i
        for i in care_instructions_dal.list_care_instructions(species_id)
        if i.get("garden_id") in (None, garden_id)
    ]

    # Optional source_type filter (Req 18.5)
    source_type_param = app.current_event.get_query_string_value("source_type")
    if source_type_param is not None:
        validated_source_type = validate_enum("source_type", source_type_param, SourceType)
        instructions = [i for i in instructions if i.get("source_type") == validated_source_type]

    return {"instructions": [_build_instruction_response(i) for i in instructions]}


@router.post("/care-instructions")
@require_garden
def create_care_instruction(garden_id: str, user_id: str) -> tuple:
    """POST /api/v1/care-instructions — submit a new care instruction.

    Requirements: 19.1, 19.2, 19.3, 19.4, 19.5, 19.6, 19.7
    """
    from src.api.router import app, _get_request_id  # noqa: PLC0415

    body = app.current_event.json_body or {}

    species_id = body.get("species_id")
    title = body.get("title")
    content = body.get("body")
    source_type = body.get("source_type")

    # Validate required fields (Req 19.2)
    missing = [f for f, v in [("species_id", species_id), ("title", title), ("body", content), ("source_type", source_type)] if not v]
    if missing:
        raise ApiError(
            400,
            "missing_field",
            f"Required field(s) missing or empty: {missing}.",
        )

    # Validate source_type enum (Req 19.3)
    source_type = validate_enum("source_type", source_type, SourceType)

    # Validate optional scope enum if present (Req 19.3)
    scope = body.get("scope")
    if scope is not None:
        scope = validate_enum("scope", scope, Scope)

    instruction_id = str(uuid.uuid4())
    created_at = datetime.now(timezone.utc).isoformat()

    # garden_id always comes from the caller's token (via require_garden), never
    # from the request body, so an instruction is private to its creator's garden.
    item = {
        "instruction_id": instruction_id,
        "garden_id": garden_id,
        "species_id": species_id,
        "title": title,
        "content": content,
        "source_type": source_type,
        "source_url": body.get("source_url"),
        "created_at": created_at,
        "ai_verified": False,
        "ai_confidence": None,
        "review_status": "pending",
    }
    if scope is not None:
        item["scope"] = scope

    care_instructions_dal.put_care_instruction(item)

    # Trigger async AI review — swallow errors (Req 19.6)
    request_id = _get_request_id()
    try:
        from src.api.async_trigger import trigger_async  # noqa: PLC0415
        trigger_async(
            {
                "action": "review_care_instruction",
                "instruction_id": instruction_id,
                "species_id": species_id,
            },
            request_id,
        )
    except Exception:  # noqa: BLE001
        pass

    return {
        "instruction_id": instruction_id,
        "ai_verified": False,
        "ai_confidence": None,
        "review_status": "pending",
    }, 201
