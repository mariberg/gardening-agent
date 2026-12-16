"""Main API router: registers all /api/v1/* route handlers via AWS Lambda Powertools APIGatewayRestResolver."""

import json
import logging
from typing import Any

from aws_lambda_powertools.event_handler import APIGatewayRestResolver
from aws_lambda_powertools.event_handler import CORSConfig
from aws_lambda_powertools.utilities.typing import LambdaContext

from src.api.errors import ApiError, make_error_response

logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Powertools app — CORS config satisfies Req 1.6 / 22.2 globally
# ---------------------------------------------------------------------------
app = APIGatewayRestResolver(
    cors=CORSConfig(allow_origin="*", allow_headers=["Content-Type", "Authorization"])
)

# ---------------------------------------------------------------------------
# Exception handlers
# ---------------------------------------------------------------------------

@app.exception_handler(ApiError)
def handle_api_error(exc: ApiError):
    from aws_lambda_powertools.event_handler.api_gateway import Response
    request_id = _get_request_id()
    logger.warning("[request_id=%s] ApiError %s: %s", request_id, exc.error, exc.message)
    return Response(
        status_code=exc.status_code,
        content_type="application/json",
        headers={"Access-Control-Allow-Origin": "*"},
        body=json.dumps({
            "error": exc.error,
            "message": exc.message,
            "request_id": request_id,
        }),
    )


@app.exception_handler(Exception)
def handle_unhandled(exc: Exception):
    from aws_lambda_powertools.event_handler.api_gateway import Response
    request_id = _get_request_id()
    logger.exception("[request_id=%s] Unhandled exception", request_id)
    return Response(
        status_code=500,
        content_type="application/json",
        headers={"Access-Control-Allow-Origin": "*"},
        body=json.dumps({
            "error": "internal_error",
            "message": "An unexpected error occurred.",
            "request_id": request_id,
        }),
    )


def _get_request_id() -> str:
    """Safely extract the API Gateway request ID from the current event context."""
    try:
        return app.current_event.request_context.request_id or "unknown"
    except AttributeError:
        return "unknown"


# ---------------------------------------------------------------------------
# Route registration — import each route module and include its router
# ---------------------------------------------------------------------------
# Imports are deferred to avoid circular imports with middleware.py which
# itself imports `app` from this module.

def _register_routes():
    # uploads and photos are out of scope for this port: the modules stay in
    # the repo but are intentionally not registered (Req 12.1).
    from src.api.routes import (  # noqa: PLC0415
        plants,
        action_logs,
        watering,
        dashboard,
        users,
        care_instructions,
        agent,
        species,
    )
    prefix = "/api/v1"
    for module in (plants, action_logs, watering, dashboard, users, care_instructions, agent, species):
        app.include_router(module.router, prefix=prefix)
_register_routes()
# ---------------------------------------------------------------------------
# Async task dispatcher — called when event contains "async_task" key
# ---------------------------------------------------------------------------
def handle_async_task(payload: dict[str, Any]) -> dict:
    """Route an async task payload to the appropriate agent runner.
    This is the entry point for fire-and-forget Lambda self-invocations
    triggered by trigger_async(). Unknown actions are logged and ignored.
    """
    action = payload.get("action", "")
    logger.info("Handling async task: action=%s", action)
    handler = _ASYNC_HANDLERS.get(action)
    if handler is None:
        logger.warning("Unknown async task action: %s", action)
    else:
        handler(payload)
    return {"status": "ok"}
def _handle_session_open(payload: dict) -> None:
    """Refresh dashboard summary and watering tasks via the session-open agent."""
    from src.api import agent_runner  # noqa: PLC0415  (lazy: heavy strands import)
    agent_runner.run_session_open(payload.get("garden_id"))
def _handle_chat_turn(payload: dict) -> None:
    """Run one async action-log chat turn."""
    from src.api import agent_runner  # noqa: PLC0415
    runner = getattr(agent_runner, "run_log_chat_turn", None)
    if runner is None:
        logger.error("chat_turn received but run_log_chat_turn is not available")
        return
    runner(payload.get("garden_id"), payload.get("action_id"), payload.get("turn_id"))
def _handle_garden_chat_turn(payload: dict) -> None:
    """Run one async turn of the garden-wide chat."""
    from src.api import agent_runner  # noqa: PLC0415

    agent_runner.run_garden_chat_turn(payload.get("garden_id"), payload.get("turn_id"))


def _handle_review_care_instruction(payload: dict) -> None:
    """Placeholder: AI review of a submitted care instruction is not implemented yet."""
    logger.info(
        "review_care_instruction received (placeholder): instruction_id=%s",
        payload.get("instruction_id"),
    )
_ASYNC_HANDLERS = {
    "session_open": _handle_session_open,
    "chat_turn": _handle_chat_turn,
    "garden_chat_turn": _handle_garden_chat_turn,
    "review_care_instruction": _handle_review_care_instruction,
}
# ---------------------------------------------------------------------------
# Lambda entry point
# ---------------------------------------------------------------------------

def lambda_handler(event: dict, context: LambdaContext) -> dict:
    """AWS Lambda entry point for the Gardening API Handler function.

    Handles two event types:
    - API Gateway proxy events (routed to Powertools APIGatewayRestResolver)
    - Async task events (containing "async_task" key, fire-and-forget from trigger_async)
    """
    if "async_task" in event:
        return handle_async_task(event["async_task"])
    return app.resolve(event, context)
