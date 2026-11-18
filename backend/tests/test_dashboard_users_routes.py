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
        "latitude": 51.5,
        "longitude": -0.1,
        "created_at": "2024-01-01T00:00:00Z",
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
    """Requirements: 12.1–12.3"""

    def test_returns_profile_fields(self):
        """Req 12.1, 12.2 — profile found → correct response shape."""
        from src.api.routes import users

        profile = _make_profile()
        with patch("src.api.routes.users.user_profiles") as mock_up:
            mock_up.get_profile.return_value = profile
            result = _unwrap(users.get_me)(garden_id="g-1", user_id="user-123")

        assert result["user_id"] == "user-123"
        assert result["name"] == "Alice"
        assert result["email"] == "alice@example.com"
        assert result["location"] == {"latitude": 51.5, "longitude": -0.1}
        assert result["created_at"] == "2024-01-01T00:00:00Z"

    def test_raises_404_when_profile_not_found(self):
        """Req 12.3 — profile absent → ApiError 404."""
        from src.api.routes import users
        from src.api.errors import ApiError

        with patch("src.api.routes.users.user_profiles") as mock_up:
            mock_up.get_profile.return_value = None
            with pytest.raises(ApiError) as exc_info:
                _unwrap(users.get_me)(garden_id="g-1", user_id="u-missing")

        assert exc_info.value.status_code == 404
        assert exc_info.value.error == "not_found"

    def test_optional_fields_are_none_when_absent(self):
        """Req 12.2 — missing optional fields default to None."""
        from src.api.routes import users

        profile = {"user_id": "u-1"}  # minimal profile
        with patch("src.api.routes.users.user_profiles") as mock_up:
            mock_up.get_profile.return_value = profile
            result = _unwrap(users.get_me)(garden_id="g-1", user_id="u-1")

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
    """Requirements: 14.1–14.5"""

    def _call(self, body, updated_profile=None):
        from src.api.routes import users

        if updated_profile is None:
            updated_profile = _make_profile()

        mock_event = _mock_app_event(json_body=body)

        with (
            patch("src.api.routes.users.user_profiles") as mock_up,
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = mock_event
            mock_up.get_profile.return_value = updated_profile
            result = _unwrap(users.patch_me)(garden_id="g-1", user_id="user-123")

        return result, mock_up

    def test_update_name_only(self):
        """Req 14.2 — only name provided → display_name updated."""
        _, mock_up = self._call({"name": "Bob"})
        mock_up.update_profile.assert_called_once_with(
            "user-123", {"display_name": "Bob"}
        )

    def test_update_location_only(self):
        """Req 14.3 — only location provided → lat/long updated."""
        _, mock_up = self._call({"location": {"latitude": 40.7, "longitude": -74.0}})
        mock_up.update_profile.assert_called_once_with(
            "user-123", {"latitude": 40.7, "longitude": -74.0}
        )

    def test_update_name_and_location(self):
        """Req 14.2, 14.3 — both fields provided → both updated."""
        _, mock_up = self._call({"name": "Carol", "location": {"latitude": 1.0, "longitude": 2.0}})
        fields = mock_up.update_profile.call_args[0][1]
        assert fields["display_name"] == "Carol"
        assert fields["latitude"] == 1.0
        assert fields["longitude"] == 2.0

    def test_returns_updated_profile_shape(self):
        """Req 14.4, 14.5 — response is same shape as GET /users/me."""
        result, _ = self._call({"name": "Dave"})
        assert "user_id" in result
        assert "name" in result
        assert "email" in result
        assert "location" in result
        assert "latitude" in result["location"]
        assert "longitude" in result["location"]
        assert "created_at" in result

    def test_raises_400_when_no_fields_provided(self):
        """Req 14.1 — neither name nor location → ApiError 400."""
        from src.api.routes import users
        from src.api.errors import ApiError

        mock_event = _mock_app_event(json_body={})

        with (
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = mock_event
            with pytest.raises(ApiError) as exc_info:
                _unwrap(users.patch_me)(garden_id="g-1", user_id="u-1")

        assert exc_info.value.status_code == 400
        assert exc_info.value.error == "validation_error"

    def test_raises_400_on_null_body(self):
        """Req 14.1 — null body treated as empty → ApiError 400."""
        from src.api.routes import users
        from src.api.errors import ApiError

        mock_event = _mock_app_event(json_body=None)
        mock_event.json_body = None  # explicitly None

        with (
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = mock_event
            with pytest.raises(ApiError) as exc_info:
                _unwrap(users.patch_me)(garden_id="g-1", user_id="u-1")

        assert exc_info.value.status_code == 400

    def test_location_as_string_stored_safely(self):
        """Req 14.4 — location provided as string (edge case) doesn't crash."""
        from src.api.routes import users

        mock_event = _mock_app_event(json_body={"location": "London"})
        updated = _make_profile()

        with (
            patch("src.api.routes.users.user_profiles") as mock_up,
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = mock_event
            mock_up.get_profile.return_value = updated
            # Should not raise
            _unwrap(users.patch_me)(garden_id="g-1", user_id="user-123")

        fields = mock_up.update_profile.call_args[0][1]
        assert "location" in fields
        assert fields["location"] == "London"

    def test_fetches_fresh_profile_after_update(self):
        """Req 14.5 — get_profile called after update_profile to fetch latest data."""
        from src.api.routes import users

        mock_event = _mock_app_event(json_body={"name": "Eve"})
        call_order = []
        updated = _make_profile(display_name="Eve")

        with (
            patch("src.api.routes.users.user_profiles") as mock_up,
            patch("src.api.router.app", new_callable=MagicMock) as mock_app,
        ):
            mock_app.current_event = mock_event
            mock_up.update_profile.side_effect = lambda *_a, **_kw: call_order.append("update")
            mock_up.get_profile.side_effect = lambda *_a, **_kw: (call_order.append("get") or updated)
            _unwrap(users.patch_me)(garden_id="g-1", user_id="user-123")

        assert call_order == ["update", "get"], (
            "get_profile must be called after update_profile to return fresh data"
        )
