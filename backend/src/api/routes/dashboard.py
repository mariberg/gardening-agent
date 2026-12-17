"""Dashboard route handlers for GET /api/v1/dashboard/summary."""

import logging
from datetime import datetime, timedelta, timezone

from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.async_trigger import trigger_async
from src.api.dal import garden_data
from src.api.middleware import require_garden

logger = logging.getLogger(__name__)

router = Router()

#: A change older than this no longer counts as "being refreshed". The summary
#: agent is capped by the Lambda timeout (5 minutes); if it failed, the app
#: should stop waiting rather than show "updating" forever.
REFRESH_WINDOW = timedelta(minutes=10)


def _parse_timestamp(value) -> datetime | None:
    if not isinstance(value, str):
        return None
    try:
        parsed = datetime.fromisoformat(value)
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def _is_refreshing(changed_at, generated_at) -> bool:
    """True while the garden has changed since the summary was generated.

    ``generated_at`` is when the run that wrote the summary *started*, so a run
    that began before the change doesn't count as having seen it. Gives up
    after REFRESH_WINDOW.
    """
    changed = _parse_timestamp(changed_at)
    if changed is None:
        return False
    if datetime.now(timezone.utc) - changed > REFRESH_WINDOW:
        return False
    generated = _parse_timestamp(generated_at)
    return generated is None or changed > generated


@router.get("/dashboard/summary")
@require_garden
def get_dashboard_summary(garden_id: str, user_id: str) -> dict:
    """GET /api/v1/dashboard/summary — return cached AI summary or trigger generation.

    If a cached summary exists, return it immediately (Req 11.1, 11.2).
    If not, fire an async session_open task to generate it, and return an
    empty-state response so the client can poll (Req 11.3, 11.4).

    Requirements: 11.1, 11.2, 11.3, 11.4
    """
    from src.api.router import app  # noqa: PLC0415

    item = garden_data.get_dashboard_summary(garden_id)

    if item is not None:
        garden = garden_data.get_garden_metadata(garden_id) or {}
        return {
            "ai_summary_text": item.get("ai_summary_text"),
            "weather_chips": item.get("weather_chips", []),
            "generated_at": item.get("generated_at"),
            # True while a newer summary is being generated because the garden
            # changed (a plant added, an action logged). The app keeps showing
            # this one and polls until the flag clears.
            "refreshing": _is_refreshing(
                garden.get("data_changed_at"), item.get("generated_at")
            ),
        }

    # No cached summary — trigger async generation and return empty state
    try:
        request_id = getattr(app.current_event.request_context, "request_id", "dashboard")
    except AttributeError:
        request_id = "dashboard"

    try:
        trigger_async({"action": "session_open", "garden_id": garden_id}, request_id)
    except Exception:  # noqa: BLE001
        logger.exception(
            "[request_id=%s] Failed to trigger session_open for garden_id=%s",
            request_id,
            garden_id,
        )

    return {
        "ai_summary_text": None,
        "weather_chips": [],
        "generated_at": None,
        "refreshing": False,
    }
