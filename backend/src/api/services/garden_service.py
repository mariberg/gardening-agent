"""Shared write operations for plants and action logs.

Both the REST routes (src/api/routes) and the agent tools
(src/api/agent_runner.py) call these functions. Validation, item format and
the database write all live here once, so the two paths can't drift apart.

Callers decide which garden to write to. REST routes get it from
require_garden; agent tools get it from the authorized request context.
The model never supplies it.

Invalid input raises ApiError. REST routes let it propagate to the router's
error handler, which returns a 4xx. Agent tools catch it and hand the message
back to the model, which can retry or explain the problem to the user.
Nothing is silently dropped or corrected.
"""

import logging
import re
import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Optional

from src.api import async_trigger
from src.api.dal import garden_data, watering_schedule
from src.api.dal import species as species_dal
from src.api.enums import ActionType, LoggedBy, Severity, validate_enum
from src.api.errors import ApiError


logger = logging.getLogger(__name__)


# Species IDs are the garden_plants table's plant_id: "plant#<name>", e.g.
# "plant#rose" or "plant#cherry_tomato". The name part has no whitespace.
SPECIES_ID_FORMAT = "plant#<name>"
_SPECIES_ID_RE = re.compile(r"^plant#\S+$")
_SPECIES_ID_HINT = (
    f"Species IDs use the format '{SPECIES_ID_FORMAT}', e.g. 'plant#rose'. "
    "Use list_species to see the available IDs."
)


# Sentinel for "field not supplied", so callers can tell an omitted field
# apart from an explicit value (including falsy ones like False or []).
_UNSET = object()


@dataclass(frozen=True)
class CreatedPlant:
    instance_id: str
    item: dict       # exactly what was written (before DAL key fields)
    species: dict    # species record, so callers don't need a second lookup


@dataclass(frozen=True)
class CreatedActionLog:
    action_id: str
    instance_id: str
    occurred_at: str
    item: dict       # exactly what was written (before DAL key fields)
    plant: dict      # plant record, e.g. for its nickname


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def request_summary_refresh(garden_id: str) -> None:
    """Note that the garden's data changed and regenerate the dashboard summary.

    The summary is a cached snapshot, so any change to the garden (a plant added,
    an action logged, plants watered) makes it out of date. This marks the
    garden changed, which the dashboard route reports as ``refreshing`` until a
    newer summary is saved, and starts the session-open agent that writes one.

    Every write in this module calls it, so the Water tab, the log sheet and the
    chat agent all keep the summary current the same way. It never raises: a
    failure here must not fail the write that already succeeded.
    """
    try:
        garden_data.mark_garden_changed(garden_id)
        async_trigger.trigger_async(
            {"action": "session_open", "garden_id": garden_id}, "garden-change"
        )
    except Exception:  # noqa: BLE001
        logger.exception("Could not request a summary refresh for garden_id=%s", garden_id)


def _validate_timestamp(field_name: str, value) -> str:
    """Accept an ISO 8601 date or timestamp string; reject anything else."""
    if not isinstance(value, str):
        raise ApiError(400, "invalid_param", f"'{field_name}' must be an ISO 8601 string.")
    try:
        datetime.fromisoformat(value)
    except ValueError:
        raise ApiError(
            400,
            "invalid_param",
            f"'{field_name}' must be an ISO 8601 timestamp (e.g. 2026-06-01T09:00:00Z), got '{value}'.",
        )
    return value


def _validate_bool(field_name: str, value) -> bool:
    if not isinstance(value, bool):
        raise ApiError(400, "invalid_param", f"'{field_name}' must be true or false.")
    return value


def _without_none(item: dict) -> dict:
    """Store optional fields only when they have a value. One format for every caller."""
    return {k: v for k, v in item.items() if v is not None}


def _first_watering_date(planted_at: str, species_data: Optional[dict]) -> Optional[str]:
    """When a new plant is first due for watering, as an ISO date.

    Planting date + the species' watering frequency, but never in the past:
    a plant added with an old planting date is due today. Without this the
    plant has no `next_watering_date` and never appears on the Water screen
    until it has been watered once. None when the species has no frequency.
    """
    frequency = _watering_frequency_days(species_data)
    if not frequency:
        return None
    planted_on = datetime.fromisoformat(planted_at).date()
    today = datetime.now(timezone.utc).date()
    return max(planted_on + timedelta(days=frequency), today).isoformat()


def create_plant(
    garden_id: str,
    species_id: Optional[str],
    nickname: Optional[str],
    emoji: Optional[str] = None,
    garden_location: Optional[str] = None,
    planted_at: Optional[str] = None,
) -> CreatedPlant:
    """Validate and write a new plant to garden_id."""
    missing = [name for name, value in (("species_id", species_id), ("nickname", nickname)) if not value]
    if missing:
        raise ApiError(400, "missing_field", f"Required field(s) missing: {missing}.")

    if not isinstance(species_id, str) or not _SPECIES_ID_RE.match(species_id):
        # Reject rather than rewrite (e.g. 'rose' -> 'plant#rose'): the caller
        # must send the real ID.
        raise ApiError(
            400,
            "invalid_param",
            f"'species_id' must be in the format '{SPECIES_ID_FORMAT}', got '{species_id}'. "
            + _SPECIES_ID_HINT,
        )

    species_data = species_dal.get_species(species_id)
    if not species_data:
        raise ApiError(400, "not_found", f"Species '{species_id}' not found. " + _SPECIES_ID_HINT)

    now = _now_iso()
    planted_at = _validate_timestamp("planted_at", planted_at) if planted_at else now
    item = _without_none({
        "species_id": species_id,
        "nickname": nickname,
        "emoji": emoji or None,
        "garden_location": garden_location or None,
        "planted_at": planted_at,
        "status": "thriving",
        "next_watering_date": _first_watering_date(planted_at, species_data),
        "updated_at": now,
    })

    instance_id = str(uuid.uuid4())
    garden_data.put_plant(garden_id, instance_id, item)
    request_summary_refresh(garden_id)
    return CreatedPlant(instance_id=instance_id, item=item, species=species_data)


def _build_log_item(
    action_type,
    title=None,
    notes=None,
    severity=None,
    logged_by=LoggedBy.user.value,
    is_draft=False,
    resolved=False,
) -> dict:
    """Validate and build an action log item. Shared so every log write has one format."""
    if not action_type:
        raise ApiError(400, "missing_field", "'action_type' is required.")
    return _without_none({
        "action_type": validate_enum("action_type", action_type, ActionType),
        "title": title or None,
        "notes": notes or None,
        "severity": validate_enum("severity", severity, Severity) if severity else None,
        "logged_by": validate_enum("logged_by", logged_by, LoggedBy),
        "is_draft": _validate_bool("is_draft", is_draft),
        "image_refs": [],
        "resolved": _validate_bool("resolved", resolved),
    })


def create_action_log(
    garden_id: str,
    instance_id: str,
    action_type: Optional[str],
    title: Optional[str] = None,
    notes: Optional[str] = None,
    severity: Optional[str] = None,
    logged_by: str = LoggedBy.user.value,
    occurred_at: Optional[str] = None,
    is_draft: bool = False,
    resolved: bool = False,
    user_id: Optional[str] = None,
) -> CreatedActionLog:
    """Validate and write an action log for a plant in garden_id.

    The plant must exist in garden_id. A plant ID from another garden is
    treated the same as one that doesn't exist.

    A confirmed (non-draft) `watered` log also does what bulk watering does:
    completes today's watering task for the plant and moves its
    `last_watered_at` / `next_watering_date` on. Otherwise a watering logged
    one way would leave the plant due in every view that reads the dates or the
    tasks. Any new log then asks for a fresh dashboard summary.
    """
    if not instance_id or not isinstance(instance_id, str):
        raise ApiError(400, "missing_field", "'instance_id' is required.")

    plant = garden_data.get_plant(garden_id, instance_id)
    if not plant:
        raise ApiError(
            404,
            "not_found",
            f"Plant '{instance_id}' not found in this garden. 'instance_id' is the plant "
            f"instance's ID in the garden, not a species ID ('{SPECIES_ID_FORMAT}').",
        )

    item = _build_log_item(action_type, title, notes, severity, logged_by, is_draft, resolved)
    occurred_at = _validate_timestamp("occurred_at", occurred_at) if occurred_at else _now_iso()

    action_id = str(uuid.uuid4())
    garden_data.put_log(
        garden_id=garden_id,
        instance_id=instance_id,
        occurred_at=occurred_at,
        action_id=action_id,
        item=item,
    )
    if item["action_type"] == ActionType.watered.value and not item["is_draft"]:
        _apply_watering(
            garden_id,
            instance_id,
            plant,
            occurred_at,
            today_task_keys=_today_task_keys(garden_id),
            species_cache={},
            user_id=user_id,
        )
    request_summary_refresh(garden_id)
    return CreatedActionLog(
        action_id=action_id,
        instance_id=instance_id,
        occurred_at=occurred_at,
        item=item,
        plant=plant,
    )


def _validate_image_refs(value) -> list:
    if not isinstance(value, list) or not all(isinstance(ref, str) for ref in value):
        raise ApiError(400, "invalid_param", "'image_refs' must be a list of strings.")
    return value


def update_action_log(
    garden_id: str,
    action_id: str,
    is_draft=_UNSET,
    image_refs=_UNSET,
) -> dict:
    """Update is_draft and/or image_refs on an action log in garden_id.

    These are the only fields that can be changed. The log must exist in
    garden_id; a log from another garden is treated as not found. Returns the
    full log item with the updates applied.
    """
    if not action_id or not isinstance(action_id, str):
        raise ApiError(400, "missing_field", "'action_id' is required.")

    log = garden_data.get_log_by_id(garden_id, action_id)
    if not log:
        raise ApiError(404, "not_found", f"Action log '{action_id}' not found in this garden.")

    fields = {}
    if is_draft is not _UNSET:
        fields["is_draft"] = _validate_bool("is_draft", is_draft)
    if image_refs is not _UNSET:
        fields["image_refs"] = _validate_image_refs(image_refs)
    if not fields:
        raise ApiError(
            400,
            "missing_field",
            "Provide at least one of 'is_draft' or 'image_refs' to update.",
        )

    garden_data.update_log_fields(garden_id, log["sort_key"], fields)
    return {**log, **fields}


def _today() -> str:
    return datetime.now(timezone.utc).date().isoformat()


def _watering_frequency_days(species_data: Optional[dict]) -> Optional[int]:
    """The species' watering frequency as a positive int, or None if unknown.

    DynamoDB returns numbers as Decimal, so convert. A missing, zero or
    non-numeric value means we can't schedule the next watering.
    """
    value = (species_data or {}).get("watering_frequency_days")
    try:
        days = int(value)
    except (TypeError, ValueError):
        return None
    return days if days > 0 else None


def _today_task_keys(garden_id: str) -> set:
    """Sort keys of today's watering tasks, so only tasks that exist get completed."""
    return {
        task.get("scheduled_date_instance_id")
        for task in watering_schedule.list_due(garden_id, _today())
    }


def _apply_watering(
    garden_id: str,
    instance_id: str,
    plant: dict,
    occurred_at: str,
    today_task_keys: set,
    species_cache: dict,
    user_id: Optional[str] = None,
) -> None:
    """What a watering does besides writing the log, for one plant.

    Completes today's watering task for the plant, if there is one, and sets the
    plant's `last_watered_at` and, when its species has a watering frequency,
    `next_watering_date` = the watering's date + `watering_frequency_days`.
    `species_cache` lets a caller watering many plants look each species up once.
    """
    task_key = f"{_today()}#{instance_id}"
    if task_key in today_task_keys:
        watering_schedule.mark_completed(
            garden_id, task_key, completed_by=user_id, completed_at=occurred_at,
        )

    species_id = plant.get("species_id")
    if species_id not in species_cache:
        species_cache[species_id] = species_dal.get_species(species_id) if species_id else None
    frequency = _watering_frequency_days(species_cache[species_id])

    if _is_older_than_last_watering(occurred_at, plant.get("last_watered_at")):
        return  # a backdated log must not move the plant's dates back

    fields = {"last_watered_at": occurred_at}
    if frequency:
        watered_on = datetime.fromisoformat(occurred_at).date()
        fields["next_watering_date"] = (watered_on + timedelta(days=frequency)).isoformat()
    garden_data.update_plant_fields(garden_id, instance_id, fields)


def _is_older_than_last_watering(occurred_at: str, last_watered_at) -> bool:
    """True if this watering happened before the one already recorded on the plant."""
    if not isinstance(last_watered_at, str):
        return False
    try:
        new = datetime.fromisoformat(occurred_at)
        last = datetime.fromisoformat(last_watered_at)
        if new.tzinfo is None:
            new = new.replace(tzinfo=timezone.utc)
        if last.tzinfo is None:
            last = last.replace(tzinfo=timezone.utc)
        return new < last
    except ValueError:
        return False


def bulk_log_watering(
    garden_id: str,
    instance_ids,
    notes: Optional[str] = None,
    occurred_at: Optional[str] = None,
    user_id: Optional[str] = None,
    logged_by: str = LoggedBy.user.value,
) -> dict:
    """Log a watering for each plant in instance_ids (all in garden_id).

    All input is validated, and every instance checked against garden_id,
    before anything is written. A plant from another garden is rejected
    (400) and nothing is logged for any of the plants.

    For each plant this then:
    - writes a `watered` action log (same item format as create_action_log),
    - marks today's Watering_Task for the plant completed, if there is one,
    - sets `last_watered_at` and, when the species has a watering frequency,
      `next_watering_date` = occurred_at's date + watering_frequency_days.

    Returns {"logged_count": n, "created": [{action_id, instance_id,
    action_type, occurred_at}, ...]}.
    """
    if (
        not isinstance(instance_ids, list)
        or not instance_ids
        or not all(isinstance(iid, str) and iid for iid in instance_ids)
    ):
        raise ApiError(
            400,
            "missing_instance_ids",
            "'instance_ids' is required and must be a non-empty list of plant instance IDs.",
        )

    item = _build_log_item(ActionType.watered.value, notes=notes, logged_by=logged_by)
    occurred_at = _validate_timestamp("occurred_at", occurred_at) if occurred_at else _now_iso()
    plants = {iid: garden_data.get_plant(garden_id, iid) for iid in instance_ids}
    unrecognised = [iid for iid, plant in plants.items() if not plant]
    if unrecognised:
        raise ApiError(
            400,
            "unrecognised_instance_ids",
            f"The following instance_ids were not found in this garden: {unrecognised}",
        )

    # Validation passed. Look up today's tasks once so we only complete tasks
    # that exist (update_item on a missing key would create a stray task).
    today_task_keys = _today_task_keys(garden_id)
    species_cache: dict = {}

    created = []
    for iid in instance_ids:
        action_id = str(uuid.uuid4())
        garden_data.put_log(
            garden_id=garden_id,
            instance_id=iid,
            occurred_at=occurred_at,
            action_id=action_id,
            item=dict(item),
        )
        _apply_watering(
            garden_id,
            iid,
            plants[iid],
            occurred_at,
            today_task_keys=today_task_keys,
            species_cache=species_cache,
            user_id=user_id,
        )
        created.append({
            "action_id": action_id,
            "instance_id": iid,
            "action_type": ActionType.watered.value,
            "occurred_at": occurred_at,
        })

    request_summary_refresh(garden_id)
    return {"logged_count": len(created), "created": created}


_TASKS_HINT = (
    "'tasks' must be a non-empty list of {instance_id, watering_notes} objects, "
    "one per plant instance in this garden."
)


def _validate_watering_tasks(tasks) -> list[dict]:
    """Check the shape of the agent's task list. Reject, never correct."""
    if not isinstance(tasks, list) or not tasks:
        raise ApiError(400, "invalid_param", _TASKS_HINT)

    seen = set()
    for index, task in enumerate(tasks):
        if not isinstance(task, dict):
            raise ApiError(400, "invalid_param", f"tasks[{index}] must be an object. " + _TASKS_HINT)
        iid = task.get("instance_id")
        if not isinstance(iid, str) or not iid:
            raise ApiError(
                400,
                "missing_field",
                f"tasks[{index}].instance_id is required and must be a non-empty string. "
                f"It is the plant instance's ID in the garden, not a species ID "
                f"('{SPECIES_ID_FORMAT}').",
            )
        if not isinstance(task.get("watering_notes"), str):
            raise ApiError(
                400,
                "invalid_param",
                f"tasks[{index}].watering_notes is required and must be a string.",
            )
        if iid in seen:
            raise ApiError(
                400,
                "invalid_param",
                f"instance_id '{iid}' appears more than once. Send one task per plant.",
            )
        seen.add(iid)
    return tasks


def save_watering_tasks(garden_id: str, tasks, today: Optional[str] = None) -> dict:
    """Save one Watering_Task per plant for `today` (defaults to today, UTC).

    `tasks` comes from the agent: a list of {instance_id, watering_notes}.
    The scheduled date and plant_nickname are set here, and ttl by the DAL,
    so the model can't supply them. Every instance must belong to garden_id;
    a plant from another garden is treated as not found (404). All checks run
    before anything is written.

    Saving again for the same day overwrites the existing tasks (the DAL's
    sort key is deterministic). Returns {"saved_count", "scheduled_date",
    "instance_ids"}.
    """
    tasks = _validate_watering_tasks(tasks)
    scheduled_date = today or _today()

    plants = {t["instance_id"]: garden_data.get_plant(garden_id, t["instance_id"]) for t in tasks}
    missing = [iid for iid, plant in plants.items() if not plant]
    if missing:
        raise ApiError(
            404,
            "not_found",
            f"The following instance_ids were not found in this garden: {missing}. "
            "Use get_garden_plants to see the plant instance IDs.",
        )

    items = [
        {
            "scheduled_date": scheduled_date,
            "instance_id": t["instance_id"],
            "plant_nickname": plants[t["instance_id"]].get("nickname") or "",
            "watering_notes": t["watering_notes"],
        }
        for t in tasks
    ]
    watering_schedule.put_tasks(garden_id, items)
    return {
        "saved_count": len(items),
        "scheduled_date": scheduled_date,
        "instance_ids": [item["instance_id"] for item in items],
    }


def get_log_for_chat(garden_id: str, action_id: str) -> dict:
    """Load an action log in garden_id with its plant and species.

    Used to build the log-chat system prompt. A log from another garden is
    treated as not found (404). The plant or species may have been deleted
    since the log was written; they come back as None rather than failing.

    Returns {"log": dict, "plant": dict | None, "species": dict | None}.
    """
    if not action_id or not isinstance(action_id, str):
        raise ApiError(400, "missing_field", "'action_id' is required.")

    log = garden_data.get_log_by_id(garden_id, action_id)
    if not log:
        raise ApiError(404, "not_found", f"Action log '{action_id}' not found in this garden.")

    instance_id = log.get("instance_id")
    plant = garden_data.get_plant(garden_id, instance_id) if instance_id else None
    species_id = (plant or {}).get("species_id")
    species_data = species_dal.get_species(species_id) if species_id else None
    return {"log": log, "plant": plant or None, "species": species_data or None}
