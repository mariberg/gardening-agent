"""Unit tests for dashboard and users route handlers.

Tests for:
  - GET /api/v1/dashboard/summary  (task 10.1, Req 11.1–11.4)
  - GET /api/v1/users/me           (task 10.3, Req 12.1–12.3)
  - GET /api/v1/users/me/stats     (task 10.4, Req 13.1–13.2)
  - PATCH /api/v1/users/me         (task 10.6, Req 14.1–14.5)

Strategy: all route handlers are decorated with @require_garden, which intercepts
the call to resolve the Cognito sub → garden_id. In unit tests we bypass that
decorator by calling __wrapped__ directly, passing garden_id and user_id explicitly.
We mock app.current_event via `patch("src.api.router.app")` for handlers that
read the request body or request context.
"""

import pytest
from unittest.mock import MagicMock, patch


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _unwrap(fn):
    """Return the original function beneath @require_garden (functools.wraps sets __wrapped__)."""
    return fn.__wrapped__


def _make_profile(**extra):
    base = {
        "user_id": "user-123",
        "display_name": "Alice",
        "email": "alice@example.com",
        "created_at": "2024-01-01T00:00:00Z",
    }
    base.update(extra)
    return base


def _make_garden(**extra):
    """A Garden_Record as returned by DynamoDB (numbers are Decimal)."""
    from decimal import Decimal

    base = {
        "garden_id": "g-1",
        "sort_key": "GARDEN",
        "latitude": Decimal("51.5"),
        "longitude": Decimal("-0.1"),
        "city": "London",
    }
    base.update(extra)
    return base


def _make_log(action_type="watered", resolved=None):
    log = {"action_type": action_type}
    if resolved is not None:
        log["resolved"] = resolved
    return log


def _mock_app_event(request_id="req-001", json_body=None):
    """Build a MagicMock that looks like app.current_event."""
    mock_event = MagicMock()
    mock_event.request_context.request_id = request_id
    mock_event.json_body = json_body or {}
    return mock_event


# ===========================================================================
# dashboard.get_dashboard_summary
# ===========================================================================

class TestGetDashboardSummary:
    """Requirements: 11.1–11.4"""

    def _call(self, garden_data_item, mock_event=None, trigger_side_effect=None):
        from src.api.routes import dashboard

        if mock_event is None:
            mock_event = _mock_app_event()

        with (
            patch("src.api.routes.dashboard.garden_data") as mock_gd,
            patch("src.api.routes.dashboard.trigger_async") as mock_ta,
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = mock_event
            mock_gd.get_dashboard_summary.return_value = garden_data_item
            if trigger_side_effect is not None:
                mock_ta.side_effect = trigger_side_effect

            fn = _unwrap(dashboard.get_dashboard_summary)
            result = fn(garden_id="g-1", user_id="u-1")

        return result, mock_gd, mock_ta

    def test_returns_cached_summary_when_present(self):
        """Req 11.1, 11.2 — cached summary returned as-is."""
        item = {
            "ai_summary_text": "Your garden is thriving.",
            "weather_chips": [{"label": "Sunny"}],
            "generated_at": "2024-06-01T10:00:00Z",
        }
        result, mock_gd, mock_ta = self._call(item)

        assert result["ai_summary_text"] == "Your garden is thriving."
        assert result["weather_chips"] == [{"label": "Sunny"}]
        assert result["generated_at"] == "2024-06-01T10:00:00Z"
        mock_ta.assert_not_called()

    def test_weather_chips_defaults_to_empty_list_when_absent_in_item(self):
        """Req 11.2 — weather_chips absent in stored item → defaults to []."""
        item = {
            "ai_summary_text": "Nice day.",
            "generated_at": "2024-06-01T10:00:00Z",
            # weather_chips intentionally missing
        }
        result, _, _ = self._call(item)
        assert result["weather_chips"] == []

    def test_no_summary_triggers_async_and_returns_empty_state(self):
        """Req 11.3, 11.4 — no cached item → trigger async, return empty state."""
        result, mock_gd, mock_ta = self._call(None)

        mock_ta.assert_called_once()
        payload = mock_ta.call_args[0][0]
        assert payload["action"] == "session_open"
        assert payload["garden_id"] == "g-1"

        assert result["ai_summary_text"] is None
        assert result["weather_chips"] == []
        assert result["generated_at"] is None

    def test_trigger_error_swallowed_still_returns_empty_state(self):
        """Req 11.3 — exception in trigger_async must be swallowed."""
        result, _, mock_ta = self._call(None, trigger_side_effect=RuntimeError("boom"))
        assert result["ai_summary_text"] is None
        assert result["weather_chips"] == []
        assert result["generated_at"] is None


# ===========================================================================
# users.get_me
# ===========================================================================

class TestGetMe:
    """Requirements: 3.5, 9.1"""

    def _call(self, profile, garden, garden_id="g-1", user_id="user-123"):
        from src.api.routes import users

        with (
            patch("src.api.routes.users.user_profiles") as mock_up,
            patch("src.api.routes.users.garden_data") as mock_gd,
        ):
            mock_up.get_profile.return_value = profile
            mock_gd.get_garden_metadata.return_value = garden
            result = _unwrap(users.get_me)(garden_id=garden_id, user_id=user_id)
        return result, mock_up, mock_gd

    def test_returns_profile_fields_and_garden_location(self):
        """Req 3.5, 9.1 — name from profile, location from Garden_Record (Decimal → float)."""
        result, mock_up, mock_gd = self._call(_make_profile(), _make_garden())

        assert result == {
            "user_id": "user-123",
            "name": "Alice",
            "email": "alice@example.com",
            "location": {"latitude": 51.5, "longitude": -0.1, "city": "London"},
            "created_at": "2024-01-01T00:00:00Z",
        }
        assert isinstance(result["location"]["latitude"], float)
        mock_up.get_profile.assert_called_once_with("user-123")
        mock_gd.get_garden_metadata.assert_called_once_with("g-1")

    def test_profile_lat_long_are_ignored(self):
        """Req 3.2 — legacy lat/long on the profile is never used."""
        profile = _make_profile(latitude=10.0, longitude=20.0)
        result, _, _ = self._call(profile, None)
        assert result["location"] == {"latitude": None, "longitude": None}

    def test_raises_404_when_profile_not_found(self):
        """Profile absent → ApiError 404."""
        from src.api.errors import ApiError

        with pytest.raises(ApiError) as exc_info:
            self._call(None, _make_garden(), user_id="u-missing")

        assert exc_info.value.status_code == 404
        assert exc_info.value.error == "not_found"

    def test_optional_fields_are_none_when_absent(self):
        """Missing optional fields and no Garden_Record location → None."""
        result, _, _ = self._call({"user_id": "u-1"}, {"garden_id": "g-1"}, user_id="u-1")

        assert result["name"] is None
        assert result["email"] is None
        assert result["location"] == {"latitude": None, "longitude": None}
        assert result["created_at"] is None


# ===========================================================================
# users.get_me_stats
# ===========================================================================

class TestGetMeStats:
    """Requirements: 13.1–13.2"""

    def _call(self, plants, logs):
        from src.api.routes import users

        with patch("src.api.routes.users.garden_data") as mock_gd:
            mock_gd.list_plants.return_value = plants
            mock_gd.list_logs.return_value = logs
            result = _unwrap(users.get_me_stats)(garden_id="g-1", user_id="u-1")

        return result

    def test_counts_plants_correctly(self):
        """Req 13.1 — total_plants = number of plant items."""
        plants = [{"instance_id": f"p-{i}"} for i in range(5)]
        result = self._call(plants, [])
        assert result["total_plants"] == 5

    def test_counts_total_actions(self):
        """Req 13.2 — total_actions = total number of log entries."""
        logs = [_make_log("watered") for _ in range(7)]
        result = self._call([], logs)
        assert result["total_actions"] == 7

    def test_counts_active_issues_correctly(self):
        """Req 13.2 — active_issues counts issue_found logs where resolved is falsy."""
        logs = [
            _make_log("issue_found", resolved=False),   # active issue
            _make_log("issue_found", resolved=None),    # resolved=None → falsy → active
            _make_log("issue_found"),                   # resolved key absent → falsy → active
            _make_log("issue_found", resolved=True),    # resolved=True → NOT counted
            _make_log("watered"),                       # different type → NOT counted
        ]
        result = self._call([], logs)
        assert result["active_issues"] == 3

    def test_zero_counts_on_empty_garden(self):
        """Req 13.1, 13.2 — empty garden → all zeros."""
        result = self._call([], [])
        assert result == {"total_plants": 0, "active_issues": 0, "total_actions": 0}

    def test_no_issues_when_all_resolved(self):
        """Req 13.2 — all issues resolved → active_issues = 0."""
        logs = [_make_log("issue_found", resolved=True) for _ in range(4)]
        result = self._call([], logs)
        assert result["active_issues"] == 0


# ===========================================================================
# users.patch_me
# ===========================================================================

class TestPatchMe:
    """Requirements: 3.4, 9.1, 9.2, 9.3"""

    def _call(self, body, updated_profile=None, garden=None):
        from src.api.routes import users

        if updated_profile is None:
            updated_profile = _make_profile()
        if garden is None:
            garden = _make_garden()

        mock_event = _mock_app_event(json_body=body)
        mock_event.json_body = body

        with (
            patch("src.api.routes.users.user_profiles") as mock_up,
            patch("src.api.routes.users.garden_data") as mock_gd,
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = mock_event
            mock_up.get_profile.return_value = updated_profile
            mock_gd.get_garden_metadata.return_value = garden
            result = _unwrap(users.patch_me)(garden_id="g-1", user_id="user-123")

        return result, mock_up, mock_gd

    def _expect_400(self, body):
        from src.api.errors import ApiError

        with pytest.raises(ApiError) as exc_info:
            self._call(body)
        assert exc_info.value.status_code == 400
        assert exc_info.value.error == "validation_error"
        return exc_info.value

    def test_update_name_only(self):
        """Req 9.2 — name → display_name on the profile; Garden_Record untouched."""
        _, mock_up, mock_gd = self._call({"name": "Bob"})
        mock_up.update_profile.assert_called_once_with("user-123", {"display_name": "Bob"})
        mock_gd.update_garden_location.assert_not_called()

    def test_update_location_only(self):
        """Req 3.4 — location → Garden_Record of the resolved garden; profile untouched."""
        _, mock_up, mock_gd = self._call({"location": {"latitude": 40.7, "longitude": -74.0}})
        mock_gd.update_garden_location.assert_called_once_with("g-1", 40.7, -74.0, None)
        mock_up.update_profile.assert_not_called()

    def test_update_location_with_city(self):
        """Req 3.1, 3.4 — optional city is passed through."""
        _, _, mock_gd = self._call(
            {"location": {"latitude": 1, "longitude": 2, "city": "Leeds"}}
        )
        mock_gd.update_garden_location.assert_called_once_with("g-1", 1.0, 2.0, "Leeds")

    def test_update_name_and_location(self):
        """Req 3.4, 9.2 — both provided → both written to their own tables."""
        _, mock_up, mock_gd = self._call(
            {"name": "Carol", "location": {"latitude": 1.0, "longitude": 2.0}}
        )
        mock_up.update_profile.assert_called_once_with("user-123", {"display_name": "Carol"})
        mock_gd.update_garden_location.assert_called_once_with("g-1", 1.0, 2.0, None)

    def test_returns_same_shape_as_get_me(self):
        """Req 9.1 — response shape unchanged; location read back from the Garden_Record."""
        result, _, mock_gd = self._call({"name": "Dave"})
        assert set(result) == {"user_id", "name", "email", "location", "created_at"}
        assert result["location"] == {
            "latitude": 51.5, "longitude": -0.1, "city": "London",
        }
        mock_gd.get_garden_metadata.assert_called_once_with("g-1")

    def test_raises_400_when_no_fields_provided(self):
        """Req 9.3 — neither name nor location → 400."""
        self._expect_400({})

    def test_raises_400_on_null_body(self):
        """Req 9.3 — null body treated as empty → 400."""
        self._expect_400(None)

    @pytest.mark.parametrize(
        "location",
        [
            "London",
            {"latitude": 51.5},
            {"longitude": -0.1},
            {"latitude": "51.5", "longitude": -0.1},
            {"latitude": True, "longitude": -0.1},
            {"latitude": 91, "longitude": 0},
            {"latitude": 0, "longitude": -181},
            {"latitude": 0, "longitude": 0, "city": ""},
            {"latitude": 0, "longitude": 0, "city": 5},
        ],
    )
    def test_invalid_location_rejected_without_writes(self, location):
        """Req 5.3 style — invalid location is rejected, nothing is written."""
        from src.api.errors import ApiError

        with (
            patch("src.api.routes.users.user_profiles") as mock_up,
            patch("src.api.routes.users.garden_data") as mock_gd,
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = _mock_app_event(
                json_body={"name": "Bob", "location": location}
            )
            with pytest.raises(ApiError) as exc_info:
                from src.api.routes import users
                _unwrap(users.patch_me)(garden_id="g-1", user_id="user-123")

        assert exc_info.value.status_code == 400
        mock_up.update_profile.assert_not_called()
        mock_gd.update_garden_location.assert_not_called()

    @pytest.mark.parametrize("name", ["", "   ", 42])
    def test_invalid_name_rejected(self, name):
        """Blank or non-string name → 400."""
        self._expect_400({"name": name})

    def test_never_writes_lat_long_to_profile(self):
        """Req 3.2 — the User_Profile never receives latitude/longitude."""
        _, mock_up, _ = self._call(
            {"name": "Eve", "location": {"latitude": 1.0, "longitude": 2.0}}
        )
        fields = mock_up.update_profile.call_args[0][1]
        assert "latitude" not in fields and "longitude" not in fields

    def test_fetches_fresh_data_after_update(self):
        """Profile and Garden_Record are read after the writes."""
        from src.api.routes import users

        call_order = []
        with (
            patch("src.api.routes.users.user_profiles") as mock_up,
            patch("src.api.routes.users.garden_data") as mock_gd,
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = _mock_app_event(
                json_body={"name": "Eve", "location": {"latitude": 1.0, "longitude": 2.0}}
            )
            mock_up.update_profile.side_effect = lambda *_a: call_order.append("update_profile")
            mock_gd.update_garden_location.side_effect = lambda *_a: call_order.append("update_garden")
            mock_up.get_profile.side_effect = lambda *_a: (call_order.append("get_profile") or _make_profile())
            mock_gd.get_garden_metadata.side_effect = lambda *_a: (call_order.append("get_garden") or _make_garden())
            _unwrap(users.patch_me)(garden_id="g-1", user_id="user-123")

        assert call_order == ["update_profile", "update_garden", "get_profile", "get_garden"]


# ===========================================================================
# Users endpoints end-to-end through router.lambda_handler (app.resolve)
# ===========================================================================
# The classes above call the handlers directly. These go through the real
# routing, middleware and error handlers with the DAL mocked (``dal`` and
# ``api`` fixtures in conftest.py), checking HTTP status codes and JSON shapes.
# Requirements: 3.4, 3.5, 9.1, 9.2, 9.3, 14.3

from conftest import ROUTE_TEST_GARDEN, ROUTE_TEST_SUB  # noqa: E402

_USER_FIELDS = {"user_id", "name", "email", "location", "created_at"}


class TestUsersThroughRouter:

    def test_get_me_200_shape(self, api, dal):
        dal.garden_data.get_garden_metadata.return_value = _make_garden()

        status, body = api("GET", "/api/v1/users/me")

        assert status == 200
        assert set(body) == _USER_FIELDS
        assert body["user_id"] == ROUTE_TEST_SUB
        assert body["name"] == "Alice"
        assert body["location"] == {
            "latitude": 51.5, "longitude": -0.1, "city": "London",
        }
        dal.garden_data.get_garden_metadata.assert_called_once_with(ROUTE_TEST_GARDEN)

    def test_get_stats_200_shape(self, api, dal):
        dal.garden_data.list_plants.return_value = [{"instance_id": "p-1"}]
        dal.garden_data.list_logs.return_value = [
            _make_log("issue_found", resolved=False), _make_log("watered"),
        ]

        status, body = api("GET", "/api/v1/users/me/stats")

        assert status == 200
        assert body == {"total_plants": 1, "active_issues": 1, "total_actions": 2}

    def test_patch_name_and_location_200(self, api, dal):
        dal.garden_data.get_garden_metadata.return_value = _make_garden()

        status, body = api("PATCH", "/api/v1/users/me", body={
            "name": "Bob", "location": {"latitude": 40.7, "longitude": -74.0, "city": "NYC"},
        })

        assert status == 200
        assert set(body) == _USER_FIELDS
        dal.user_profiles.update_profile.assert_called_once_with(
            ROUTE_TEST_SUB, {"display_name": "Bob"})
        dal.garden_data.update_garden_location.assert_called_once_with(
            ROUTE_TEST_GARDEN, 40.7, -74.0, "NYC")

    @pytest.mark.parametrize("payload", [
        {},
        {"email": "x@example.com"},
        {"name": ""},
        {"name": "Bob", "location": {"latitude": 91, "longitude": 0}},
        {"name": "Bob", "location": {"latitude": "1", "longitude": 0}},
        ["name"],
    ])
    def test_patch_invalid_returns_400_without_writes(self, api, dal, payload):
        status, body = api("PATCH", "/api/v1/users/me", body=payload)

        assert status == 400
        assert body["error"] == "validation_error"
        dal.user_profiles.update_profile.assert_not_called()
        dal.garden_data.update_garden_location.assert_not_called()
