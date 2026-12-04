"""Tests for the UserProfiles DAL (Requirements 4.2, 4.3)."""
from unittest.mock import MagicMock, patch

import pytest

from src.api.dal import user_profiles


@pytest.fixture
def table():
    t = MagicMock()
    with patch.object(user_profiles, "_get_table", return_value=t):
        yield t


def test_get_profile_is_getitem_on_user_id(table):
    item = {"user_id": "sub-123", "garden_id": "g-1"}
    table.get_item.return_value = {"Item": item}
    assert user_profiles.get_profile("sub-123") == item
    table.get_item.assert_called_once_with(Key={"user_id": "sub-123"})
    table.scan.assert_not_called()


def test_get_profile_missing_returns_none(table):
    table.get_item.return_value = {}
    assert user_profiles.get_profile("sub-missing") is None


def test_get_profile_by_sub_removed():
    assert not hasattr(user_profiles, "get_profile_by_sub")


def test_update_profile_writes_only_given_fields(table):
    user_profiles.update_profile("sub-123", {"display_name": "Ann"})
    kwargs = table.update_item.call_args.kwargs
    assert kwargs["Key"] == {"user_id": "sub-123"}
    assert kwargs["ExpressionAttributeNames"] == {"#f_display_name": "display_name"}
    assert kwargs["ExpressionAttributeValues"] == {":v_display_name": "Ann"}


def test_update_profile_empty_fields_noop(table):
    user_profiles.update_profile("sub-123", {})
    table.update_item.assert_not_called()
