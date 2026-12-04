"""
Tests for the ``require_garden`` middleware, driven end-to-end through
``src.api.router.lambda_handler`` with synthetic API Gateway REST proxy events.

Replaces G's ``legacy/tests/test_auth_garden.py``, which targeted the retired
``resolve_garden_id`` / ``get_profile_by_sub`` scan. Identity is now resolved by
a single ``user_profiles.get_profile(sub)`` GetItem on the Cognito sub.

Requirements: 4.3, 4.4, 4.5, 4.6, 14.3

No AWS credentials or network access are used: the DAL functions are patched,
and Strands is stubbed by conftest.py.
"""
import json
from unittest.mock import patch

import pytest

from src.api import router
from src.api.middleware import require_garden

SUB = "3f1c2a9e-0000-4000-8000-00000000abcd"
PROFILE = {"user_id": SUB, "garden_id": "garden-real", "display_name": "Alice"}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def _event(method="GET", path="/api/v1/plants", claims=None, query=None, body=None,
           path_params=None, resource=None):
    """Build a minimal API Gateway REST proxy event with authorizer claims."""
    request_context = {
        "requestId": "req-test-001",
        "stage": "test",
        "httpMethod": method,
        "path": path,
        "resourcePath": resource or path,
    }
    if claims is not None:
        request_context["authorizer"] = {"claims": claims}
    return {
        "resource": resource or path,
        "path": path,
        "httpMethod": method,
        "headers": {"Content-Type": "application/json"},
        "multiValueHeaders": {},
        "queryStringParameters": query,
        "multiValueQueryStringParameters": (
            {k: [v] for k, v in query.items()} if query else None
        ),
        "pathParameters": path_params,
        "stageVariables": None,
        "requestContext": request_context,
        "body": json.dumps(body) if body is not None else None,
        "isBase64Encoded": False,
    }


def _invoke(event):
    """Run the event through the real Lambda entry point and decode the body."""
    response = router.lambda_handler(event, None)
    body = json.loads(response["body"]) if response.get("body") else None
    return response["statusCode"], body


@pytest.fixture
def mock_get_profile():
    """Patch the UserProfiles GetItem the middleware calls (lazily imported)."""
    with patch("src.api.dal.user_profiles.get_profile") as m:
        yield m


@pytest.fixture
def mock_plants_dal():
    """Patch the garden DAL used by GET /api/v1/plants."""
    with (
        patch("src.api.routes.plants.garden_data") as gd,
        patch("src.api.routes.plants.species") as sp,
    ):
        gd.list_plants.return_value = []
        sp.get_species.return_value = None
        yield gd


# A test-only route whose path parameter is literally named ``garden_id``, so we
# can prove a path-supplied value is overwritten by the middleware (Req 4.6).
# No production route takes garden_id in the path.
_PATH_PROBE = "/__test__/gardens/<garden_id>/probe"


@router.app.get(_PATH_PROBE)
@require_garden
def _path_probe(garden_id: str, user_id: str) -> dict:
    return {"garden_id": garden_id, "user_id": user_id}


# ===========================================================================
# 401 cases — Req 4.4, 4.5, 14.3
# ===========================================================================


class TestUnauthorized:

    def test_missing_sub_claim_returns_401_invalid_sub(self, mock_get_profile, mock_plants_dal):
        """Req 4.4 — claims present but no ``sub`` key."""
        status, body = _invoke(_event(claims={"email": "a@example.com"}))

        assert status == 401
        assert body["error"] == "invalid_sub"
        mock_get_profile.assert_not_called()
        mock_plants_dal.list_plants.assert_not_called()

    def test_missing_authorizer_returns_401_invalid_sub(self, mock_get_profile, mock_plants_dal):
        """Req 4.4 — no authorizer block in the request context at all."""
        status, body = _invoke(_event(claims=None))

        assert status == 401
        assert body["error"] == "invalid_sub"
        mock_get_profile.assert_not_called()

    @pytest.mark.parametrize("blank", ["", " ", "   ", "\t\n"])
    def test_blank_sub_returns_401_invalid_sub(self, blank, mock_get_profile, mock_plants_dal):
        """Req 4.4 — empty or whitespace-only ``sub``."""
        status, body = _invoke(_event(claims={"sub": blank}))

        assert status == 401
        assert body["error"] == "invalid_sub"
        mock_get_profile.assert_not_called()
        mock_plants_dal.list_plants.assert_not_called()

    def test_unknown_sub_returns_401_no_profile(self, mock_get_profile, mock_plants_dal):
        """Req 4.5 — valid sub but no UserProfiles record."""
        mock_get_profile.return_value = None

        status, body = _invoke(_event(claims={"sub": SUB}))

        assert status == 401
        assert body["error"] == "no_profile"
        assert body["request_id"] == "req-test-001"
        mock_get_profile.assert_called_once_with(SUB)
        mock_plants_dal.list_plants.assert_not_called()


# ===========================================================================
# Claim-based garden injection — Req 4.3, 4.6
# ===========================================================================


class TestGardenInjection:

    def test_profile_garden_is_passed_to_dal(self, mock_get_profile, mock_plants_dal):
        """Req 4.6 — the handler receives the profile's garden_id."""
        mock_get_profile.return_value = PROFILE

        status, body = _invoke(_event(claims={"sub": SUB}))

        assert status == 200
        assert body == {"plants": []}
        mock_plants_dal.list_plants.assert_called_once_with("garden-real")

    def test_get_profile_called_once_with_sub(self, mock_get_profile, mock_plants_dal):
        """Req 4.3 — exactly one GetItem, keyed on the (stripped) Cognito sub."""
        mock_get_profile.return_value = PROFILE

        _invoke(_event(claims={"sub": f"  {SUB}  "}))

        mock_get_profile.assert_called_once_with(SUB)

    def test_user_id_is_the_sub(self, mock_get_profile):
        """Req 4.6 — user_id injected into the handler equals the sub claim."""
        mock_get_profile.return_value = {**PROFILE, "user_id": "something-else"}

        status, body = _invoke(_event(
            path="/__test__/gardens/whatever/probe",
            resource="/__test__/gardens/{garden_id}/probe",
            path_params={"garden_id": "whatever"},
            claims={"sub": SUB},
        ))

        assert status == 200
        assert body["user_id"] == SUB

    def test_query_string_garden_id_is_ignored(self, mock_get_profile, mock_plants_dal):
        """Req 4.6 — ?garden_id=... and ?user_id=... have no effect."""
        mock_get_profile.return_value = PROFILE

        status, _ = _invoke(_event(
            claims={"sub": SUB},
            query={"garden_id": "garden-evil", "user_id": "user-evil"},
        ))

        assert status == 200
        mock_plants_dal.list_plants.assert_called_once_with("garden-real")
        mock_get_profile.assert_called_once_with(SUB)

    def test_path_garden_id_is_overwritten(self, mock_get_profile):
        """Req 4.6 — a path parameter named garden_id is replaced by the profile's."""
        mock_get_profile.return_value = PROFILE

        status, body = _invoke(_event(
            path="/__test__/gardens/garden-evil/probe",
            resource="/__test__/gardens/{garden_id}/probe",
            path_params={"garden_id": "garden-evil"},
            claims={"sub": SUB},
        ))

        assert status == 200
        assert body == {"garden_id": "garden-real", "user_id": SUB}

    def test_body_identity_fields_are_ignored(self, mock_get_profile):
        """Req 4.6 — garden_id/user_id in a JSON body don't change the target."""
        mock_get_profile.return_value = PROFILE

        with patch("src.api.routes.users.user_profiles") as mock_up, \
             patch("src.api.routes.users.garden_data") as mock_gd:
            mock_up.get_profile.return_value = PROFILE
            mock_gd.get_garden_metadata.return_value = None
            status, _ = _invoke(_event(
                method="PATCH",
                path="/api/v1/users/me",
                claims={"sub": SUB},
                body={"name": "Bob", "garden_id": "garden-evil", "user_id": "user-evil"},
            ))

        assert status == 200
        mock_up.update_profile.assert_called_once_with(SUB, {"display_name": "Bob"})
        # The middleware's own lookup used the token sub, not the body value.
        mock_get_profile.assert_called_once_with(SUB)
