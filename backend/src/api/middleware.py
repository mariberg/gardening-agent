"""Garden resolution middleware: resolves Cognito sub to garden_id and injects it into handler context."""

import functools
import logging
from typing import Callable

from src.api.errors import ApiError

logger = logging.getLogger(__name__)


def get_claims() -> dict:
    """Return the Cognito claims API Gateway put on the request, or {}.

    The claims come from the Cognito authorizer, which has already verified the
    token, so they can be trusted. Never read identity from the body or query.
    """
    from src.api.router import app  # noqa: PLC0415  (lazy: avoids a circular import)

    try:
        return app.current_event.request_context.authorizer.claims or {}
    except AttributeError:
        return {}


def require_garden(fn: Callable) -> Callable:
    """Decorator that resolves the caller's garden_id from their Cognito sub claim.

    Extracts the ``sub`` JWT claim injected by API Gateway, looks up the
    corresponding UserProfiles record, and injects ``garden_id`` and
    ``user_id`` as keyword arguments into the decorated handler.

    Raises:
        ApiError(401, "invalid_sub"): when the sub claim is absent or whitespace.
        ApiError(401, "no_profile"): when no UserProfiles record exists for the sub.

    ``garden_id`` and ``user_id`` always come from the token/profile and
    overwrite any same-named kwargs (e.g. path params), so they can never be
    supplied by the client via body, query string or path.

    Requirements: 4.3, 4.4, 4.5, 4.6
    """

    @functools.wraps(fn)
    def wrapper(*args, **kwargs):
        from src.api.dal.user_profiles import get_profile  # noqa: PLC0415

        # Extract sub claim from API Gateway authorizer context
        sub = (get_claims().get("sub") or "").strip()
        if not sub:
            raise ApiError(401, "invalid_sub", "Token sub claim is missing.")

        profile = get_profile(sub)
        if not profile:
            raise ApiError(
                401,
                "no_profile",
                "No user profile associated with this token.",
            )

        kwargs["garden_id"] = profile["garden_id"]
        kwargs["user_id"] = sub
        return fn(*args, **kwargs)

    return wrapper
