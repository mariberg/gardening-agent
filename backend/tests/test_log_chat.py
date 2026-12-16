"""
Async action-log chat: turn lifecycle, routes and the chat runner.

Covers requirements 6.3, 12.1-12.13, 14.2 and 14.3:

  * turn state transitions (pending -> done / error) and 409 while pending
  * stale pending turns reported as errors and restartable
  * 404 for a log that belongs to another garden
  * the authorized-garden ContextVar is reset after run_log_chat_turn,
    on success and on failure
  * a chat on log A never reads or writes CHAT#<B>

The real DAL chat helpers run against an in-memory table that evaluates the
exact condition expressions the DAL sends, so the turn rules are exercised
end to end without AWS. Strands is stubbed (see conftest.py) and
``trigger_async`` is replaced, so nothing leaves the process.
"""

import copy
import json
import logging
import re
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import pytest
from botocore.exceptions import ClientError

from src.api import agent_runner as ar
from src.api import router
from src.api.dal import (
    care_instructions,
    garden_data,
    species as species_dal,
    user_profiles,
    watering_schedule,
)
from src.api.router import handle_async_task

# Two callers in two gardens. conftest's `api` fixture signs requests with a sub.
SUB_1, GARDEN_1 = "sub-chat-1", "g-1"
SUB_2, GARDEN_2 = "sub-chat-2", "g-2"

LOG_A, LOG_B = "log-A", "log-B"   # both in garden 1
LOG_X = "log-X"                   # in garden 2

NOW = datetime(2026, 5, 1, 12, 0, 0, tzinfo=timezone.utc)


def _iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


# ---------------------------------------------------------------------------
# In-memory DynamoDB table for chat threads
# ---------------------------------------------------------------------------

class FakeChatTable:
    """Just enough of a boto3 Table for the chat helpers.

    Supports get_item, update_item (SET with if_not_exists, REMOVE) and
    delete_item, and evaluates the two ConditionExpressions the DAL uses.
    Every call is recorded in ``calls`` as (operation, sort_key) so tests can
    assert which items were touched.
    """

    START_CONDITION = (
        "attribute_not_exists(#turn_status) OR #turn_status <> :pending "
        "OR #turn_started_at < :stale_cutoff"
    )
    TURN_CONDITION = "#turn_id = :tid"
    _SET_RE = re.compile(r"(#\w+)\s*=\s*(?:if_not_exists\((#\w+),\s*(:\w+)\)|(:\w+))")

    def __init__(self):
        self.items = {}
        self.calls = []
        # complete_turn is rejected as "too large" when the saved messages
        # serialise to more than this many characters (None = no limit).
        self.max_messages_chars = None

    # -- helpers ------------------------------------------------------------
    @staticmethod
    def _key(Key):
        return (Key["garden_id"], Key["sort_key"])

    def seed(self, garden_id, action_id, **attrs):
        item = {"garden_id": garden_id, "sort_key": f"CHAT#{action_id}",
                "action_id": action_id, "messages": []}
        item.update(attrs)
        self.items[(garden_id, f"CHAT#{action_id}")] = item
        return item

    def thread(self, garden_id, action_id):
        return self.items.get((garden_id, f"CHAT#{action_id}"))

    def touched_sort_keys(self):
        return {sk for _, sk in self.calls}

    @staticmethod
    def _failed(code="ConditionalCheckFailedException", message="condition failed"):
        return ClientError({"Error": {"Code": code, "Message": message}}, "UpdateItem")

    def _condition_holds(self, item, condition, values):
        if condition is None:
            return True
        if condition == self.TURN_CONDITION:
            return item is not None and item.get("turn_id") == values[":tid"]
        if condition == self.START_CONDITION:
            return (
                item is None
                or "turn_status" not in item
                or item["turn_status"] != values[":pending"]
                or item["turn_started_at"] < values[":stale_cutoff"]
            )
        raise AssertionError(f"FakeChatTable does not understand condition: {condition}")

    # -- table API ----------------------------------------------------------
    def get_item(self, Key, **_):
        self.calls.append(("get_item", Key["sort_key"]))
        item = self.items.get(self._key(Key))
        return {"Item": copy.deepcopy(item)} if item is not None else {}

    def delete_item(self, Key, **_):
        self.calls.append(("delete_item", Key["sort_key"]))
        self.items.pop(self._key(Key), None)
        return {}

    def update_item(self, Key, UpdateExpression, ExpressionAttributeNames,
                    ExpressionAttributeValues, ConditionExpression=None, **_):
        self.calls.append(("update_item", Key["sort_key"]))
        existing = self.items.get(self._key(Key))
        if not self._condition_holds(existing, ConditionExpression, ExpressionAttributeValues):
            raise self._failed()

        names, values = ExpressionAttributeNames, ExpressionAttributeValues
        set_part, _, remove_part = UpdateExpression.partition(" REMOVE ")
        item = copy.deepcopy(existing) if existing is not None else {
            "garden_id": Key["garden_id"], "sort_key": Key["sort_key"]}

        for target, fallback_name, fallback_value, value_ref in self._SET_RE.findall(set_part):
            attr = names[target]
            if value_ref:
                item[attr] = copy.deepcopy(values[value_ref])
            elif fallback_name and names[fallback_name] not in item:  # if_not_exists
                item[attr] = copy.deepcopy(values[fallback_value])
        for ref in filter(None, (r.strip() for r in remove_part.split(","))):
            item.pop(names[ref], None)

        if (self.max_messages_chars is not None and ":messages" in values
                and len(json.dumps(values[":messages"], default=str)) > self.max_messages_chars):
            raise self._failed("ValidationException",
                               "Item size has exceeded the maximum allowed size")

        self.items[self._key(Key)] = item
        return {}


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

LOGS = {
    (GARDEN_1, LOG_A): {"garden_id": GARDEN_1, "action_id": LOG_A, "instance_id": "rose-01",
                        "action_type": "issue_found", "title": "Yellow leaves", "notes": "Leaves yellowing"},
    (GARDEN_1, LOG_B): {"garden_id": GARDEN_1, "action_id": LOG_B, "instance_id": "rose-01",
                        "action_type": "watered", "title": "Watered", "notes": "Gave it a drink"},
    (GARDEN_2, LOG_X): {"garden_id": GARDEN_2, "action_id": LOG_X, "instance_id": "fern-01",
                        "action_type": "pruned", "title": "Pruned", "notes": "Trimmed"},
}
PROFILES = {SUB_1: GARDEN_1, SUB_2: GARDEN_2}


@pytest.fixture
def chat(request):
    """Wire the chat code to an in-memory table and in-memory logs.

    Yields a namespace with the fake ``table``, the ``trigger`` mock and the
    ``lookups`` list of (garden_id, action_id) pairs passed to get_log_by_id.
    Every other DAL table raises if it is reached.
    """
    table = FakeChatTable()
    lookups = []

    def get_log_by_id(garden_id, action_id):
        lookups.append((garden_id, action_id))
        log = LOGS.get((garden_id, action_id))
        return dict(log) if log else None

    def get_profile(sub):
        garden_id = PROFILES.get(sub)
        return {"user_id": sub, "garden_id": garden_id} if garden_id else None

    patches = [
        patch.object(garden_data, "_get_table", return_value=table),
        patch.object(garden_data, "get_log_by_id", side_effect=get_log_by_id),
        patch.object(garden_data, "get_plant", return_value={
            "instance_id": "rose-01", "nickname": "Big Rose", "species_id": "plant#rose"}),
        patch.object(species_dal, "get_species", return_value={
            "plant_id": "plant#rose", "common_name": "Rose"}),
        patch.object(user_profiles, "get_profile", side_effect=get_profile),
        patch.object(watering_schedule, "_get_table", side_effect=AssertionError("watering table reached")),
        patch.object(species_dal, "_get_table", side_effect=AssertionError("species table reached")),
        patch.object(user_profiles, "_get_table", side_effect=AssertionError("profiles table reached")),
        patch.object(care_instructions, "_get_table", side_effect=AssertionError("care table reached")),
    ]
    trigger_patch = patch("src.api.async_trigger.trigger_async")
    for p in patches:
        p.start()
    trigger = trigger_patch.start()
    try:
        yield SimpleNamespace(table=table, trigger=trigger, lookups=lookups)
    finally:
        trigger_patch.stop()
        for p in reversed(patches):
            p.stop()


@pytest.fixture
def unbound():
    """Start with no garden bound, as in a fresh Lambda invocation."""
    token = ar._authorized_garden_id.set(None)
    yield
    ar._authorized_garden_id.reset(token)


def seed_pending(table, garden_id, action_id, turn_id="t-old", started_at=None, **extra):
    started = started_at or datetime.now(timezone.utc)
    return table.seed(garden_id, action_id, turn_id=turn_id, turn_status="pending",
                      turn_started_at=_iso(started), turn_message="hello", **extra)


def seed_done(table, garden_id, action_id, turn_id="t-done", reply="All good.", messages=None):
    return table.seed(garden_id, action_id, turn_id=turn_id, turn_status="done",
                      turn_started_at=_iso(NOW), turn_message="hi", turn_reply=reply,
                      messages=messages if messages is not None else [{"role": "user"}])


# ---------------------------------------------------------------------------
# DAL turn state machine (real helpers, fake table)
# ---------------------------------------------------------------------------

class TestTurnStateTransitions:
    def test_full_lifecycle_pending_done_then_next_turn(self, chat):
        t = chat.table
        assert garden_data.start_turn(GARDEN_1, LOG_A, "t1", "first", NOW) is True
        thread = garden_data.get_chat_thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_status"], thread["turn_message"]) == ("t1", "pending", "first")
        assert thread["messages"] == [] and thread["entity_type"] == "chat_thread"

        history = [{"role": "user", "content": [{"text": "first"}]},
                   {"role": "assistant", "content": [{"text": "answer"}]}]
        assert garden_data.complete_turn(GARDEN_1, LOG_A, "t1", history, "answer") is True
        thread = garden_data.get_chat_thread(GARDEN_1, LOG_A)
        assert (thread["turn_status"], thread["turn_reply"]) == ("done", "answer")

        # A new turn keeps the history and clears the previous reply.
        assert garden_data.start_turn(GARDEN_1, LOG_A, "t2", "second", NOW) is True
        thread = t.thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_status"]) == ("t2", "pending")
        assert thread["messages"] == history
        assert "turn_reply" not in thread and "turn_error" not in thread

    def test_pending_turn_blocks_a_second_start(self, chat):
        assert garden_data.start_turn(GARDEN_1, LOG_A, "t1", "first", NOW) is True
        assert garden_data.start_turn(GARDEN_1, LOG_A, "t2", "second", NOW + timedelta(seconds=30)) is False
        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_message"]) == ("t1", "first")

    def test_fail_turn_sets_error_keeps_history_and_unblocks(self, chat):
        history = [{"role": "user"}]
        seed_done(chat.table, GARDEN_1, LOG_A, messages=history)
        garden_data.start_turn(GARDEN_1, LOG_A, "t2", "again", NOW)

        assert garden_data.fail_turn(GARDEN_1, LOG_A, "t2", "Please try again.") is True
        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_status"], thread["turn_error"]) == ("error", "Please try again.")
        assert thread["messages"] == history
        assert garden_data.start_turn(GARDEN_1, LOG_A, "t3", "retry", NOW) is True

    def test_stale_pending_turn_can_be_restarted(self, chat):
        garden_data.start_turn(GARDEN_1, LOG_A, "t1", "first", NOW)
        later = NOW + garden_data.STALE_TURN_AFTER + timedelta(seconds=1)
        assert garden_data.start_turn(GARDEN_1, LOG_A, "t2", "second", later) is True
        assert chat.table.thread(GARDEN_1, LOG_A)["turn_id"] == "t2"

    def test_exactly_five_minutes_is_not_yet_stale(self, chat):
        garden_data.start_turn(GARDEN_1, LOG_A, "t1", "first", NOW)
        assert garden_data.start_turn(GARDEN_1, LOG_A, "t2", "x", NOW + garden_data.STALE_TURN_AFTER) is False

    def test_superseded_worker_cannot_complete_or_fail_the_new_turn(self, chat):
        garden_data.start_turn(GARDEN_1, LOG_A, "t1", "first", NOW)
        later = NOW + timedelta(minutes=6)
        garden_data.start_turn(GARDEN_1, LOG_A, "t2", "second", later)

        assert garden_data.complete_turn(GARDEN_1, LOG_A, "t1", [{"x": 1}], "late") is False
        assert garden_data.fail_turn(GARDEN_1, LOG_A, "t1", "late error") is False
        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_status"]) == ("t2", "pending")
        assert thread["messages"] == []

    def test_complete_and_fail_without_a_thread_return_false(self, chat):
        assert garden_data.complete_turn(GARDEN_1, LOG_A, "t1", [], "r") is False
        assert garden_data.fail_turn(GARDEN_1, LOG_A, "t1", "e") is False
        assert chat.table.items == {}

    def test_delete_resets_thread_and_allows_new_turn(self, chat):
        garden_data.start_turn(GARDEN_1, LOG_A, "t1", "first", NOW)
        garden_data.delete_chat_thread(GARDEN_1, LOG_A)
        assert garden_data.get_chat_thread(GARDEN_1, LOG_A) is None
        assert garden_data.start_turn(GARDEN_1, LOG_A, "t2", "fresh", NOW) is True
        garden_data.delete_chat_thread(GARDEN_1, LOG_B)  # idempotent on a missing thread


# ---------------------------------------------------------------------------
# POST /action-logs/{action_id}/chat
# ---------------------------------------------------------------------------

CHAT = "/api/v1/action-logs/{}/chat"


class TestStartChatTurnRoute:
    def test_returns_202_records_pending_turn_and_triggers_worker(self, chat, api):
        status, body = api("POST", CHAT.format(LOG_A), body={"message": "Why yellow leaves?"}, sub=SUB_1)

        assert status == 202
        assert body["status"] == "pending" and body["turn_id"]
        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_status"]) == (body["turn_id"], "pending")
        assert thread["turn_message"] == "Why yellow leaves?"
        payload = chat.trigger.call_args.args[0]
        assert payload == {"action": "chat_turn", "garden_id": GARDEN_1,
                           "action_id": LOG_A, "turn_id": body["turn_id"]}
        chat.trigger.assert_called_once()

    def test_image_refs_are_ignored(self, chat, api):
        status, _ = api("POST", CHAT.format(LOG_A), sub=SUB_1,
                        body={"message": "hi", "image_refs": ["photos/x.jpg"]})
        assert status == 202
        assert "image_refs" not in chat.table.thread(GARDEN_1, LOG_A)
        assert "photos/x.jpg" not in json.dumps(chat.trigger.call_args.args[0])

    @pytest.mark.parametrize("payload", [
        {}, {"message": ""}, {"message": "   "}, {"message": None}, {"message": 42},
    ])
    def test_missing_or_blank_message_returns_400_without_writes(self, chat, api, payload):
        status, body = api("POST", CHAT.format(LOG_A), body=payload, sub=SUB_1)
        assert (status, body["error"]) == (400, "missing_field")
        assert chat.table.calls == []
        chat.trigger.assert_not_called()

    def test_non_object_body_returns_400(self, chat, api):
        status, body = api("POST", CHAT.format(LOG_A), body=["hello"], sub=SUB_1)
        assert (status, body["error"]) == (400, "invalid_body")
        assert chat.table.calls == []
        chat.trigger.assert_not_called()

    def test_unknown_log_returns_404(self, chat, api):
        status, body = api("POST", CHAT.format("nope"), body={"message": "hi"}, sub=SUB_1)
        assert (status, body["error"]) == (404, "not_found")
        assert chat.table.calls == []
        chat.trigger.assert_not_called()

    def test_log_in_another_garden_returns_404_and_writes_nothing(self, chat, api):
        # LOG_X belongs to garden 2; the garden-1 caller must not be able to chat on it.
        status, body = api("POST", CHAT.format(LOG_X), body={"message": "hi"}, sub=SUB_1)

        assert (status, body["error"]) == (404, "not_found")
        assert chat.lookups == [(GARDEN_1, LOG_X)]          # looked up only in the caller's garden
        assert chat.table.calls == [] and chat.table.items == {}
        chat.trigger.assert_not_called()

    def test_409_while_a_turn_is_pending(self, chat, api):
        _, first = api("POST", CHAT.format(LOG_A), body={"message": "first"}, sub=SUB_1)
        status, body = api("POST", CHAT.format(LOG_A), body={"message": "second"}, sub=SUB_1)

        assert (status, body["error"]) == (409, "turn_in_progress")
        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_message"]) == (first["turn_id"], "first")
        chat.trigger.assert_called_once()                   # no second worker

    @pytest.mark.parametrize("seeder", [seed_done, lambda t, g, a: t.seed(
        g, a, turn_id="t-err", turn_status="error", turn_error="boom",
        turn_started_at=_iso(NOW), messages=[{"role": "user"}])])
    def test_new_turn_allowed_after_done_or_error(self, chat, api, seeder):
        seeder(chat.table, GARDEN_1, LOG_A)
        status, body = api("POST", CHAT.format(LOG_A), body={"message": "next"}, sub=SUB_1)

        assert status == 202
        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_status"]) == (body["turn_id"], "pending")
        assert thread["messages"] == [{"role": "user"}]     # history kept
        assert "turn_reply" not in thread and "turn_error" not in thread

    def test_stale_pending_turn_is_restartable(self, chat, api):
        seed_pending(chat.table, GARDEN_1, LOG_A, started_at=datetime.now(timezone.utc) - timedelta(minutes=6))
        status, body = api("POST", CHAT.format(LOG_A), body={"message": "retry"}, sub=SUB_1)

        assert status == 202
        assert chat.table.thread(GARDEN_1, LOG_A)["turn_id"] == body["turn_id"] != "t-old"

    def test_unsigned_and_unknown_profile_are_401(self, chat, api):
        status, body = api("POST", CHAT.format(LOG_A), body={"message": "hi"}, sub=None)
        assert (status, body["error"]) == (401, "invalid_sub")
        status, body = api("POST", CHAT.format(LOG_A), body={"message": "hi"}, sub="sub-unknown")
        assert (status, body["error"]) == (401, "no_profile")
        assert chat.table.calls == []


# ---------------------------------------------------------------------------
# GET /action-logs/{action_id}/chat?turn_id=
# ---------------------------------------------------------------------------

class TestPollChatTurnRoute:
    def test_pending(self, chat, api):
        seed_pending(chat.table, GARDEN_1, LOG_A, turn_id="t1")
        assert api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_1) == (200, {"status": "pending"})

    def test_done_returns_reply_and_null_diagnosis_card(self, chat, api):
        seed_done(chat.table, GARDEN_1, LOG_A, turn_id="t1", reply="Water less often.")
        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_1)
        assert status == 200
        assert body == {"status": "done", "reply": "Water less often.", "diagnosis_card": None}

    def test_error_returns_stored_message(self, chat, api):
        chat.table.seed(GARDEN_1, LOG_A, turn_id="t1", turn_status="error",
                        turn_error="The assistant couldn't answer right now. Please try again.",
                        turn_started_at=_iso(NOW))
        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_1)
        assert status == 200
        assert body == {"status": "error",
                        "error": "The assistant couldn't answer right now. Please try again."}

    def test_full_poll_sequence_follows_the_worker_outcome(self, chat, api):
        _, started = api("POST", CHAT.format(LOG_A), body={"message": "hi"}, sub=SUB_1)
        turn_id = started["turn_id"]
        poll = lambda: api("GET", CHAT.format(LOG_A), query={"turn_id": turn_id}, sub=SUB_1)  # noqa: E731

        assert poll() == (200, {"status": "pending"})
        garden_data.complete_turn(GARDEN_1, LOG_A, turn_id, [], "Hello!")
        assert poll() == (200, {"status": "done", "reply": "Hello!", "diagnosis_card": None})

    def test_stale_pending_turn_is_reported_as_error(self, chat, api):
        seed_pending(chat.table, GARDEN_1, LOG_A, turn_id="t1",
                     started_at=datetime.now(timezone.utc) - timedelta(minutes=5, seconds=30))
        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_1)
        assert status == 200
        assert body == {"status": "error", "error": "The assistant took too long to respond. Please try again."}

    def test_pending_just_under_five_minutes_is_still_pending(self, chat, api):
        seed_pending(chat.table, GARDEN_1, LOG_A, turn_id="t1",
                     started_at=datetime.now(timezone.utc) - timedelta(minutes=4, seconds=30))
        assert api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_1) == (200, {"status": "pending"})

    @pytest.mark.parametrize("started_at", [None, "not-a-date"])
    def test_pending_with_unusable_start_time_is_an_error(self, chat, api, started_at):
        item = seed_pending(chat.table, GARDEN_1, LOG_A, turn_id="t1")
        if started_at is None:
            del item["turn_started_at"]
        else:
            item["turn_started_at"] = started_at
        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_1)
        assert (status, body["status"]) == (200, "error")

    def test_stale_turn_then_restart_then_old_turn_id_is_unknown(self, chat, api):
        seed_pending(chat.table, GARDEN_1, LOG_A, turn_id="t-old",
                     started_at=datetime.now(timezone.utc) - timedelta(minutes=10))
        assert api("GET", CHAT.format(LOG_A), query={"turn_id": "t-old"}, sub=SUB_1)[1]["status"] == "error"

        _, restarted = api("POST", CHAT.format(LOG_A), body={"message": "again"}, sub=SUB_1)
        assert api("GET", CHAT.format(LOG_A), query={"turn_id": restarted["turn_id"]}, sub=SUB_1) == (
            200, {"status": "pending"})
        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": "t-old"}, sub=SUB_1)
        assert (status, body["error"]) == (404, "not_found")

    def test_unknown_turn_id_returns_404(self, chat, api):
        seed_done(chat.table, GARDEN_1, LOG_A, turn_id="t1")
        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": "other"}, sub=SUB_1)
        assert (status, body["error"]) == (404, "not_found")

    def test_no_thread_returns_404(self, chat, api):
        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_1)
        assert (status, body["error"]) == (404, "not_found")

    @pytest.mark.parametrize("query", [None, {"turn_id": ""}])
    def test_missing_turn_id_returns_400(self, chat, api, query):
        status, body = api("GET", CHAT.format(LOG_A), query=query, sub=SUB_1)
        assert (status, body["error"]) == (400, "missing_field")
        assert chat.table.calls == []

    def test_another_gardens_caller_cannot_poll_the_thread(self, chat, api):
        seed_done(chat.table, GARDEN_1, LOG_A, turn_id="t1", reply="secret advice")
        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_2)
        assert status == 404
        assert "secret advice" not in json.dumps(body)
        assert chat.table.calls == [("get_item", f"CHAT#{LOG_A}")]
        assert chat.table.thread(GARDEN_1, LOG_A)["turn_reply"] == "secret advice"


# ---------------------------------------------------------------------------
# DELETE /action-logs/{action_id}/chat
# ---------------------------------------------------------------------------

class TestDeleteChatRoute:
    def test_deletes_thread_and_later_polls_are_404(self, chat, api):
        seed_done(chat.table, GARDEN_1, LOG_A, turn_id="t1")
        assert api("DELETE", CHAT.format(LOG_A), sub=SUB_1) == (200, {"status": "deleted"})
        assert chat.table.thread(GARDEN_1, LOG_A) is None
        assert api("GET", CHAT.format(LOG_A), query={"turn_id": "t1"}, sub=SUB_1)[0] == 404

    def test_is_idempotent(self, chat, api):
        assert api("DELETE", CHAT.format(LOG_A), sub=SUB_1) == (200, {"status": "deleted"})
        assert api("DELETE", CHAT.format(LOG_A), sub=SUB_1) == (200, {"status": "deleted"})

    def test_clears_a_pending_turn_so_a_new_chat_can_start(self, chat, api):
        api("POST", CHAT.format(LOG_A), body={"message": "first"}, sub=SUB_1)
        api("DELETE", CHAT.format(LOG_A), sub=SUB_1)
        assert api("POST", CHAT.format(LOG_A), body={"message": "fresh"}, sub=SUB_1)[0] == 202

    def test_cannot_delete_another_gardens_thread(self, chat, api):
        seed_done(chat.table, GARDEN_1, LOG_A, turn_id="t1")
        assert api("DELETE", CHAT.format(LOG_A), sub=SUB_2)[0] == 200   # no-op for garden 2
        assert chat.table.thread(GARDEN_1, LOG_A) is not None
        assert chat.table.calls == [("delete_item", f"CHAT#{LOG_A}")]


# ---------------------------------------------------------------------------
# Isolation between threads (route level)
# ---------------------------------------------------------------------------

class TestChatOnLogADoesNotTouchLogB:
    @pytest.fixture
    def with_thread_b(self, chat):
        seed_done(chat.table, GARDEN_1, LOG_B, turn_id="tb", reply="B reply", messages=[{"role": "user", "n": 1}])
        return copy.deepcopy(chat.table.thread(GARDEN_1, LOG_B))

    def test_post_poll_delete_on_a_leave_b_untouched(self, chat, api, with_thread_b):
        _, started = api("POST", CHAT.format(LOG_A), body={"message": "about A"}, sub=SUB_1)
        api("GET", CHAT.format(LOG_A), query={"turn_id": started["turn_id"]}, sub=SUB_1)
        garden_data.complete_turn(GARDEN_1, LOG_A, started["turn_id"], [{"role": "user"}], "A reply")
        api("GET", CHAT.format(LOG_A), query={"turn_id": started["turn_id"]}, sub=SUB_1)
        api("DELETE", CHAT.format(LOG_A), sub=SUB_1)

        assert chat.table.touched_sort_keys() == {f"CHAT#{LOG_A}"}
        assert chat.table.thread(GARDEN_1, LOG_B) == with_thread_b

    def test_b_pending_does_not_block_a(self, chat, api):
        seed_pending(chat.table, GARDEN_1, LOG_B, turn_id="tb")
        assert api("POST", CHAT.format(LOG_A), body={"message": "hi"}, sub=SUB_1)[0] == 202

    def test_polling_a_with_bs_turn_id_is_404(self, chat, api, with_thread_b):
        seed_done(chat.table, GARDEN_1, LOG_A, turn_id="ta")
        assert api("GET", CHAT.format(LOG_A), query={"turn_id": "tb"}, sub=SUB_1)[0] == 404
        assert chat.table.touched_sort_keys() == {f"CHAT#{LOG_A}"}


# ---------------------------------------------------------------------------
# run_log_chat_turn
# ---------------------------------------------------------------------------

def make_agent(reply="Hello from the garden.", messages=None, raises=None, on_call=None):
    """A stand-in Strands Agent instance: callable, with a ``messages`` list."""
    agent = MagicMock(name="agent")
    agent.messages = messages if messages is not None else [
        {"role": "user", "content": [{"text": "hi"}]},
        {"role": "assistant", "content": [{"text": reply}]},
    ]

    def call(prompt):
        if on_call:
            on_call(prompt)
        if raises:
            raise raises
        return reply

    agent.side_effect = call
    return agent


@pytest.fixture
def pending_turn(chat):
    """A pending turn on log A with some prior history, as the POST route leaves it."""
    history = [{"role": "user", "content": [{"text": "earlier"}]}]
    seed_pending(chat.table, GARDEN_1, LOG_A, turn_id="t1", messages=history)
    chat.table.thread(GARDEN_1, LOG_A)["turn_message"] = "Why are the leaves yellow?"
    chat.table.calls.clear()
    return SimpleNamespace(turn_id="t1", history=history)


class TestRunLogChatTurn:
    def test_success_stores_reply_and_resets_context(self, chat, pending_turn, unbound):
        seen = {}
        agent = make_agent(reply="<thinking>hmm</thinking>Water it less.",
                           on_call=lambda _p: seen.setdefault("garden", ar._current_garden_id()))

        with patch.object(ar, "Agent", return_value=agent) as MockAgent:
            assert ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1") is None

        assert seen["garden"] == GARDEN_1              # bound while the agent ran
        assert ar._current_garden_id() is None         # reset afterwards
        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_status"], thread["turn_reply"]) == ("done", "Water it less.")
        assert thread["messages"] == agent.messages
        # The agent saw the stored history, the pending message and the log context.
        kwargs = MockAgent.call_args.kwargs
        assert kwargs["messages"] == pending_turn.history
        assert "Yellow leaves" in kwargs["system_prompt"] and "Big Rose" in kwargs["system_prompt"]
        agent.assert_called_once_with("Why are the leaves yellow?")

    def test_empty_reply_after_stripping_thinking_uses_fallback(self, chat, pending_turn, unbound):
        with patch.object(ar, "Agent", return_value=make_agent(reply="<thinking>only</thinking>")):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")
        assert chat.table.thread(GARDEN_1, LOG_A)["turn_reply"] == ar.CHAT_EMPTY_REPLY

    def test_agent_failure_records_safe_error_and_resets_context(self, chat, pending_turn, unbound, caplog):
        seen = {}
        agent = make_agent(raises=RuntimeError("Bedrock is down: secret-detail"),
                           on_call=lambda _p: seen.setdefault("garden", ar._current_garden_id()))

        with patch.object(ar, "Agent", return_value=agent), \
             caplog.at_level(logging.ERROR, logger=ar.__name__):
            assert ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1") is None   # never raises

        assert seen["garden"] == GARDEN_1
        assert ar._current_garden_id() is None
        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_status"], thread["turn_error"]) == ("error", ar.CHAT_TURN_ERROR_MESSAGE)
        assert "secret-detail" not in json.dumps(thread, default=str)   # user-safe message only
        assert thread["messages"] == pending_turn.history               # history untouched
        errors = [r.getMessage() for r in caplog.records if r.levelno >= logging.ERROR]
        assert any("RuntimeError" in m and LOG_A in m for m in errors)
        assert not any("Why are the leaves yellow" in m for m in errors)  # no message text logged

    def test_agent_construction_failure_is_recorded_and_resets_context(self, chat, pending_turn, unbound):
        with patch.object(ar, "BedrockModel", side_effect=ValueError("bad model config")):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")

        assert ar._current_garden_id() is None
        assert chat.table.thread(GARDEN_1, LOG_A)["turn_status"] == "error"

    def test_missing_log_records_error_and_resets_context(self, chat, unbound):
        seed_pending(chat.table, GARDEN_1, "log-gone", turn_id="t1")
        with patch.object(ar, "Agent") as MockAgent:
            ar.run_log_chat_turn(GARDEN_1, "log-gone", "t1")

        MockAgent.assert_not_called()
        assert ar._current_garden_id() is None
        assert chat.table.thread(GARDEN_1, "log-gone")["turn_status"] == "error"

    def test_save_failure_falls_through_to_error_and_resets_context(self, chat, pending_turn, unbound):
        boom = ClientError({"Error": {"Code": "ProvisionedThroughputExceededException",
                                      "Message": "slow down"}}, "UpdateItem")
        with patch.object(ar, "Agent", return_value=make_agent()), \
             patch.object(garden_data, "complete_turn", side_effect=boom):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")

        assert ar._current_garden_id() is None
        assert chat.table.thread(GARDEN_1, LOG_A)["turn_status"] == "error"

    def test_failure_to_record_failure_is_swallowed_and_context_still_reset(self, chat, pending_turn, unbound):
        with patch.object(ar, "Agent", return_value=make_agent(raises=RuntimeError("x"))), \
             patch.object(garden_data, "fail_turn", side_effect=RuntimeError("table down")):
            assert ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1") is None
        assert ar._current_garden_id() is None

    @pytest.mark.parametrize("current_turn", ["t-newer", None])
    def test_turn_id_mismatch_aborts_without_running_the_agent(self, chat, unbound, current_turn):
        if current_turn:
            seed_pending(chat.table, GARDEN_1, LOG_A, turn_id=current_turn)
        before = copy.deepcopy(chat.table.items)

        with patch.object(ar, "Agent") as MockAgent:
            assert ar.run_log_chat_turn(GARDEN_1, LOG_A, "t-stale") is None

        MockAgent.assert_not_called()
        assert chat.table.items == before                   # nothing written
        assert [c for c in chat.table.calls if c[0] != "get_item"] == []
        assert ar._current_garden_id() is None

    def test_oversized_thread_falls_back_to_reset_notice(self, chat, pending_turn, unbound, caplog):
        chat.table.max_messages_chars = 200
        huge = [{"role": "assistant", "content": [{"text": "x" * 1000}]}]

        with patch.object(ar, "Agent", return_value=make_agent(reply="Short answer.", messages=huge)), \
             caplog.at_level(logging.WARNING, logger=ar.__name__):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")

        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert thread["turn_status"] == "done"
        assert thread["messages"] == []                      # history dropped
        assert thread["turn_reply"] == "Short answer." + ar.CHAT_RESET_NOTICE
        assert any("too large" in r.getMessage() for r in caplog.records)
        assert ar._current_garden_id() is None

    def test_worker_superseded_during_run_drops_its_result(self, chat, pending_turn, unbound):
        def supersede(_prompt):
            # The turn is restarted (e.g. after going stale) while the agent runs.
            chat.table.thread(GARDEN_1, LOG_A).update(turn_id="t-new", turn_status="pending")

        with patch.object(ar, "Agent", return_value=make_agent(on_call=supersede)):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")

        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_status"]) == ("t-new", "pending")
        assert "turn_reply" not in thread
        assert thread["messages"] == pending_turn.history
        assert ar._current_garden_id() is None

    def test_failing_worker_superseded_does_not_mark_new_turn_failed(self, chat, pending_turn, unbound):
        def supersede(_prompt):
            chat.table.thread(GARDEN_1, LOG_A).update(turn_id="t-new", turn_status="pending")

        with patch.object(ar, "Agent", return_value=make_agent(raises=RuntimeError("x"), on_call=supersede)):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")

        thread = chat.table.thread(GARDEN_1, LOG_A)
        assert (thread["turn_id"], thread["turn_status"]) == ("t-new", "pending")
        assert "turn_error" not in thread

    def test_context_is_unbound_between_consecutive_runs(self, chat, pending_turn, unbound):
        garden_during_second = {}
        with patch.object(ar, "Agent", return_value=make_agent()):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")
        assert ar._current_garden_id() is None

        seed_pending(chat.table, GARDEN_2, LOG_X, turn_id="t2")
        agent = make_agent(on_call=lambda _p: garden_during_second.setdefault("g", ar._current_garden_id()))
        with patch.object(ar, "Agent", return_value=agent):
            ar.run_log_chat_turn(GARDEN_2, LOG_X, "t2")
        assert garden_during_second["g"] == GARDEN_2
        assert ar._current_garden_id() is None

    def test_tools_are_unusable_after_the_run(self, chat, pending_turn, unbound):
        with patch.object(ar, "Agent", return_value=make_agent()):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")
        with patch.object(garden_data, "list_plants") as list_plants:
            result = ar.get_garden_plants()
        list_plants.assert_not_called()
        assert result == [{"error": ar.NO_GARDEN_CONTEXT_ERROR}]

    def test_agent_gets_exactly_the_pinned_tool_list(self, chat, pending_turn, unbound):
        with patch.object(ar, "Agent", return_value=make_agent()) as MockAgent:
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "t1")
        assert MockAgent.call_args.kwargs["tools"] == ar.LOG_CHAT_TOOLS


class TestRunLogChatTurnIsolation:
    @pytest.mark.parametrize("fail", [False, True], ids=["success", "failure"])
    def test_chat_on_a_never_reads_or_writes_b(self, chat, unbound, fail):
        seed_pending(chat.table, GARDEN_1, LOG_A, turn_id="ta")
        seed_done(chat.table, GARDEN_1, LOG_B, turn_id="tb", reply="B reply", messages=[{"role": "user", "n": 1}])
        b_before = copy.deepcopy(chat.table.thread(GARDEN_1, LOG_B))
        chat.table.calls.clear()

        agent = make_agent(raises=RuntimeError("x") if fail else None)
        with patch.object(ar, "Agent", return_value=agent) as MockAgent:
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "ta")

        assert chat.table.touched_sort_keys() == {f"CHAT#{LOG_A}"}
        assert chat.table.thread(GARDEN_1, LOG_B) == b_before
        assert chat.lookups == [(GARDEN_1, LOG_A)]
        # B's history is not what the agent was handed.
        assert all("B reply" not in json.dumps(m, default=str)
                   for m in (MockAgent.call_args.kwargs.get("messages") or []))

    def test_chat_in_garden_1_never_touches_garden_2_thread(self, chat, unbound):
        seed_pending(chat.table, GARDEN_1, LOG_A, turn_id="ta")
        seed_done(chat.table, GARDEN_2, LOG_A, turn_id="t-other", reply="other garden")  # same action_id
        other_before = copy.deepcopy(chat.table.thread(GARDEN_2, LOG_A))

        with patch.object(ar, "Agent", return_value=make_agent()):
            ar.run_log_chat_turn(GARDEN_1, LOG_A, "ta")

        assert chat.table.thread(GARDEN_2, LOG_A) == other_before
        assert chat.table.thread(GARDEN_1, LOG_A)["turn_status"] == "done"


# ---------------------------------------------------------------------------
# Async dispatch: the chat_turn trigger reaches run_log_chat_turn
# ---------------------------------------------------------------------------

class TestChatTurnDispatch:
    def test_chat_turn_task_calls_the_runner_with_ids_from_the_payload(self):
        with patch.object(ar, "run_log_chat_turn") as runner:
            result = handle_async_task({"action": "chat_turn", "garden_id": GARDEN_1,
                                        "action_id": LOG_A, "turn_id": "t1"})
        assert result == {"status": "ok"}
        runner.assert_called_once_with(GARDEN_1, LOG_A, "t1")

    def test_post_then_worker_round_trip(self, chat, api, unbound):
        """POST records the turn, the dispatched worker answers it, GET reports done."""
        _, started = api("POST", CHAT.format(LOG_A), body={"message": "hi"}, sub=SUB_1)
        payload = chat.trigger.call_args.args[0]

        with patch.object(ar, "Agent", return_value=make_agent(reply="Hello!")):
            handle_async_task(payload)

        status, body = api("GET", CHAT.format(LOG_A), query={"turn_id": started["turn_id"]}, sub=SUB_1)
        assert (status, body) == (200, {"status": "done", "reply": "Hello!", "diagnosis_card": None})
        assert ar._current_garden_id() is None


# ---------------------------------------------------------------------------
# Garden-wide chat (/agent/chat): one thread per garden, same turn lifecycle
# ---------------------------------------------------------------------------

GARDEN_CHAT = "/api/v1/agent/chat"
GARDEN_THREAD = garden_data.GARDEN_CHAT_ID


class TestGardenChatRoutes:
    def test_post_records_turn_on_the_garden_thread_and_triggers_the_garden_worker(self, chat, api):
        status, body = api("POST", GARDEN_CHAT, body={"message": "What needs water?"}, sub=SUB_1)
        assert status == 202
        assert body["status"] == "pending" and body["turn_id"]
        thread = chat.table.thread(GARDEN_1, GARDEN_THREAD)
        assert (thread["turn_id"], thread["turn_status"]) == (body["turn_id"], "pending")
        assert thread["turn_message"] == "What needs water?"
        assert chat.trigger.call_args.args[0] == {
            "action": "garden_chat_turn", "garden_id": GARDEN_1, "turn_id": body["turn_id"]}
        # Only the garden thread was touched: no action log is involved.
        assert chat.table.touched_sort_keys() == {f"CHAT#{GARDEN_THREAD}"}
        assert chat.lookups == []

    @pytest.mark.parametrize("payload", [{}, {"message": ""}, {"message": "   "}, {"message": 5}])
    def test_blank_or_missing_message_is_400_without_writes(self, chat, api, payload):
        assert api("POST", GARDEN_CHAT, body=payload, sub=SUB_1)[0] == 400
        assert chat.table.calls == []
        chat.trigger.assert_not_called()

    def test_409_while_a_turn_is_pending(self, chat, api):
        assert api("POST", GARDEN_CHAT, body={"message": "one"}, sub=SUB_1)[0] == 202
        status, body = api("POST", GARDEN_CHAT, body={"message": "two"}, sub=SUB_1)
        assert status == 409 and body["error"] == "turn_in_progress"
        chat.trigger.assert_called_once()

    def test_poll_reports_pending_done_and_error(self, chat, api):
        _, started = api("POST", GARDEN_CHAT, body={"message": "hi"}, sub=SUB_1)
        turn_id = started["turn_id"]
        assert api("GET", GARDEN_CHAT, query={"turn_id": turn_id}, sub=SUB_1) == (200, {"status": "pending"})

        chat.table.thread(GARDEN_1, GARDEN_THREAD).update(turn_status="done", turn_reply="Water the rose.")
        assert api("GET", GARDEN_CHAT, query={"turn_id": turn_id}, sub=SUB_1) == (
            200, {"status": "done", "reply": "Water the rose.", "diagnosis_card": None})

        chat.table.thread(GARDEN_1, GARDEN_THREAD).update(turn_status="error", turn_error="boom")
        assert api("GET", GARDEN_CHAT, query={"turn_id": turn_id}, sub=SUB_1) == (
            200, {"status": "error", "error": "boom"})

    def test_poll_without_turn_id_is_400_and_unknown_turn_is_404(self, chat, api):
        assert api("GET", GARDEN_CHAT, sub=SUB_1)[0] == 400
        assert api("GET", GARDEN_CHAT, query={"turn_id": "nope"}, sub=SUB_1)[0] == 404

    def test_delete_resets_the_thread_and_is_idempotent(self, chat, api):
        api("POST", GARDEN_CHAT, body={"message": "first"}, sub=SUB_1)
        assert api("DELETE", GARDEN_CHAT, sub=SUB_1) == (200, {"status": "deleted"})
        assert chat.table.thread(GARDEN_1, GARDEN_THREAD) is None
        assert api("DELETE", GARDEN_CHAT, sub=SUB_1) == (200, {"status": "deleted"})
        assert api("POST", GARDEN_CHAT, body={"message": "fresh"}, sub=SUB_1)[0] == 202

    def test_each_garden_has_its_own_thread(self, chat, api):
        _, one = api("POST", GARDEN_CHAT, body={"message": "mine"}, sub=SUB_1)
        # Garden 2 is not blocked by garden 1's pending turn and cannot poll it.
        assert api("POST", GARDEN_CHAT, body={"message": "theirs"}, sub=SUB_2)[0] == 202
        assert api("GET", GARDEN_CHAT, query={"turn_id": one["turn_id"]}, sub=SUB_2)[0] == 404
        assert chat.table.thread(GARDEN_1, GARDEN_THREAD)["turn_message"] == "mine"
        assert chat.table.thread(GARDEN_2, GARDEN_THREAD)["turn_message"] == "theirs"

    def test_garden_chat_does_not_touch_a_log_chat_thread(self, chat, api):
        seed_done(chat.table, GARDEN_1, LOG_A, turn_id="ta", reply="log reply")
        before = copy.deepcopy(chat.table.thread(GARDEN_1, LOG_A))
        api("POST", GARDEN_CHAT, body={"message": "hello"}, sub=SUB_1)
        api("DELETE", GARDEN_CHAT, sub=SUB_1)
        assert chat.table.thread(GARDEN_1, LOG_A) == before

    def test_unsigned_request_is_401(self, chat, api):
        assert api("POST", GARDEN_CHAT, body={"message": "hi"})[0] == 401


class TestRunGardenChatTurn:
    def test_success_stores_reply_binds_garden_and_resets_context(self, chat, unbound):
        seed_pending(chat.table, GARDEN_1, GARDEN_THREAD, turn_id="g1")
        chat.table.thread(GARDEN_1, GARDEN_THREAD)["turn_message"] = "What needs water?"
        seen = {}
        agent = make_agent(reply="<thinking>hmm</thinking>The rose.",
                           on_call=lambda p: seen.update(garden=ar._current_garden_id(), prompt=p))
        with patch.object(ar, "Agent", return_value=agent) as MockAgent:
            assert ar.run_garden_chat_turn(GARDEN_1, "g1") is None
        assert seen == {"garden": GARDEN_1, "prompt": "What needs water?"}
        assert ar._current_garden_id() is None
        thread = chat.table.thread(GARDEN_1, GARDEN_THREAD)
        assert (thread["turn_status"], thread["turn_reply"]) == ("done", "The rose.")
        assert MockAgent.call_args.kwargs["tools"] == ar.GARDEN_CHAT_TOOLS
        # No action log was read for context.
        assert chat.lookups == []

    def test_prompt_is_garden_wide_and_includes_todays_date(self, chat, unbound):
        seed_pending(chat.table, GARDEN_1, GARDEN_THREAD, turn_id="g1")
        with patch.object(ar, "Agent", return_value=make_agent()) as MockAgent:
            ar.run_garden_chat_turn(GARDEN_1, "g1")
        prompt = MockAgent.call_args.kwargs["system_prompt"]
        assert prompt.startswith(ar.GARDEN_CHAT_SYSTEM_PROMPT)
        assert f"Today's date is {datetime.now(timezone.utc).date().isoformat()}" in prompt
        assert "Action log context" not in prompt

    def test_conversation_history_is_carried_between_turns(self, chat, unbound):
        history = [{"role": "user", "content": [{"text": "earlier"}]}]
        seed_pending(chat.table, GARDEN_1, GARDEN_THREAD, turn_id="g1", messages=history)
        with patch.object(ar, "Agent", return_value=make_agent()) as MockAgent:
            ar.run_garden_chat_turn(GARDEN_1, "g1")
        assert MockAgent.call_args.kwargs["messages"] == history

    def test_agent_failure_records_a_safe_error_and_resets_context(self, chat, unbound):
        seed_pending(chat.table, GARDEN_1, GARDEN_THREAD, turn_id="g1")
        with patch.object(ar, "Agent", return_value=make_agent(raises=RuntimeError("secret detail"))):
            ar.run_garden_chat_turn(GARDEN_1, "g1")
        thread = chat.table.thread(GARDEN_1, GARDEN_THREAD)
        assert (thread["turn_status"], thread["turn_error"]) == ("error", ar.CHAT_TURN_ERROR_MESSAGE)
        assert ar._current_garden_id() is None

    def test_stale_turn_id_does_nothing(self, chat, unbound):
        seed_pending(chat.table, GARDEN_1, GARDEN_THREAD, turn_id="current")
        with patch.object(ar, "Agent") as MockAgent:
            ar.run_garden_chat_turn(GARDEN_1, "old")
        MockAgent.assert_not_called()

    def test_only_the_garden_thread_is_touched(self, chat, unbound):
        seed_pending(chat.table, GARDEN_1, GARDEN_THREAD, turn_id="g1")
        seed_done(chat.table, GARDEN_1, LOG_A, turn_id="ta")
        chat.table.calls.clear()
        with patch.object(ar, "Agent", return_value=make_agent()):
            ar.run_garden_chat_turn(GARDEN_1, "g1")
        assert chat.table.touched_sort_keys() == {f"CHAT#{GARDEN_THREAD}"}


class TestGardenChatDispatch:
    def test_garden_chat_turn_task_calls_the_garden_runner(self):
        with patch.object(ar, "run_garden_chat_turn") as runner:
            result = handle_async_task(
                {"action": "garden_chat_turn", "garden_id": GARDEN_1, "turn_id": "g1"})
        assert result == {"status": "ok"}
        runner.assert_called_once_with(GARDEN_1, "g1")

    def test_post_then_worker_round_trip(self, chat, api, unbound):
        _, started = api("POST", GARDEN_CHAT, body={"message": "hi"}, sub=SUB_1)
        with patch.object(ar, "Agent", return_value=make_agent(reply="Hello!")):
            handle_async_task(chat.trigger.call_args.args[0])
        assert api("GET", GARDEN_CHAT, query={"turn_id": started["turn_id"]}, sub=SUB_1) == (
            200, {"status": "done", "reply": "Hello!", "diagnosis_card": None})
        assert ar._current_garden_id() is None
