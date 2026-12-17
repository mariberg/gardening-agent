"""
Pytest bootstrap and Hypothesis settings for the Gardening App API test suite.

pytest loads conftest.py before importing any test module, so everything set up
here (sys.path, dummy AWS env, Strands stub) is in place the first time a test
file imports project code such as `src.api.agent_runner`.

The suite must run with no AWS credentials, no network access and Strands
stubbed (Requirement 14.1).
"""
import os
import sys
from unittest.mock import MagicMock

# ---------------------------------------------------------------------------
# sys.path
# ---------------------------------------------------------------------------
# Project root: lets tests import the deployed code as `src.api...`, exactly as
# the Lambda handler (src.api.router.lambda_handler) does.
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

# ---------------------------------------------------------------------------
# Dummy AWS environment
# ---------------------------------------------------------------------------
# Fake credentials and a fixed region so boto3 never reads real credentials or
# config from the developer's machine. The DAL modules create their tables
# lazily, and tests patch every DAL function they touch, so no request is made.
# Values are forced (not setdefault) so a real AWS profile in the shell can't
# leak into the tests.
_TEST_ENV = {
    "AWS_DEFAULT_REGION": "eu-west-2",
    "AWS_REGION": "eu-west-2",
    "AWS_ACCESS_KEY_ID": "testing",
    "AWS_SECRET_ACCESS_KEY": "testing",
    "AWS_SESSION_TOKEN": "testing",
    "AWS_SECURITY_TOKEN": "testing",
    "AWS_EC2_METADATA_DISABLED": "true",
    "BEDROCK_REGION": "eu-west-2",
    "GARDEN_DATA_TABLE_NAME": "GardenData-test",
    "USER_PROFILES_TABLE_NAME": "UserProfiles-test",
    "SPECIES_TABLE_NAME": "garden_plants-test",
    "CARE_INSTRUCTIONS_TABLE_NAME": "CareInstructions-test",
    "WATERING_SCHEDULE_TABLE_NAME": "WateringSchedule-test",
    "PHOTO_BUCKET_NAME": "photos-test",
    "LAMBDA_FUNCTION_NAME": "gardening-api-test",
}
os.environ.update(_TEST_ENV)
os.environ.pop("AWS_PROFILE", None)

# ---------------------------------------------------------------------------
# strands
# ---------------------------------------------------------------------------
# The real strands-agents package is installed (it's a runtime dependency), but
# tests must not depend on it. Force the stub into sys.modules, replacing any
# already-imported real module, before any project code is imported.
#
# @tool is a pass-through decorator so each tool stays a plain function with its
# real signature. That signature is what Strands turns into the JSON schema sent
# to the model, so the schema tests can inspect it directly. Agent and
# BedrockModel are mocks, so nothing ever calls a real model.
for _name in [m for m in sys.modules if m == "strands" or m.startswith("strands.")]:
    del sys.modules[_name]

_strands_stub = MagicMock()
_strands_stub.tool = lambda f: f
sys.modules["strands"] = _strands_stub
sys.modules["strands.models"] = MagicMock()
sys.modules["strands.models.bedrock"] = MagicMock()

# ---------------------------------------------------------------------------
# Pre-load real project modules
# ---------------------------------------------------------------------------
# Pre-load src.api.router (and its dependencies, including src.api.errors) so
# all real module objects are fully registered in sys.modules before any test
# file injects stubs. This prevents test_enums.py's stub injection for
# sys.modules["src.api.errors"] from clobbering the already-loaded real module,
# and ensures patch("src.api.router.app") works when tests run together.
# This must come after the Strands stub, since router may import agent_runner.
import src.api.errors  # noqa: F401, E402
import src.api.router  # noqa: F401, E402

# ---------------------------------------------------------------------------
# Hypothesis profiles
# ---------------------------------------------------------------------------
from hypothesis import settings, HealthCheck  # noqa: E402

settings.register_profile(
    "ci",
    max_examples=100,
    suppress_health_check=[HealthCheck.too_slow],
)
settings.register_profile(
    "dev",
    max_examples=20,
)
# Load CI profile as default (can be overridden with --hypothesis-profile=dev)
settings.load_profile("ci")

# ---------------------------------------------------------------------------
# Route-test fixtures: synthetic API Gateway events through lambda_handler
# ---------------------------------------------------------------------------
import inspect  # noqa: E402
import json  # noqa: E402
from types import SimpleNamespace  # noqa: E402
from unittest.mock import patch  # noqa: E402

import pytest  # noqa: E402

ROUTE_TEST_SUB = "sub-route-test-0001"
ROUTE_TEST_GARDEN = "g-1"


def _dal_modules():
    from src.api.dal import (  # noqa: PLC0415
        care_instructions,
        garden_data,
        species,
        user_profiles,
        watering_schedule,
    )
    return {
        "garden_data": garden_data,
        "species": species,
        "user_profiles": user_profiles,
        "watering_schedule": watering_schedule,
        "care_instructions": care_instructions,
    }


@pytest.fixture
def dal():
    """Replace every public DAL function with a MagicMock, on the real modules.

    Routes and garden_service both call through the module objects, so one
    patch covers both layers. Each module's ``_get_table`` is made to raise, so
    any DAL access that slipped past the mocks fails loudly instead of trying
    to reach AWS.

    Defaults: the caller's profile resolves to ROUTE_TEST_GARDEN, reads return
    "nothing found" (None / []), and ``list_logs_paginated`` returns an empty page.
    """
    patches = []
    mocks = {}
    for mod_name, module in _dal_modules().items():
        ns = {}
        for fn_name, fn in inspect.getmembers(module, inspect.isfunction):
            if fn.__module__ != module.__name__:
                continue
            if fn_name == "_get_table":
                p = patch.object(module, fn_name, side_effect=AssertionError(
                    f"{mod_name}._get_table() called in a route test"))
            elif fn_name.startswith("_"):
                continue
            else:
                p = patch.object(module, fn_name, return_value=None)
            ns[fn_name] = p.start()
            patches.append(p)
        mocks[mod_name] = SimpleNamespace(**ns)

    mocks["user_profiles"].get_profile.return_value = {
        "user_id": ROUTE_TEST_SUB,
        "garden_id": ROUTE_TEST_GARDEN,
        "display_name": "Alice",
        "email": "alice@example.com",
        "created_at": "2024-01-01T00:00:00Z",
    }
    for name in ("list_plants", "list_logs", "list_logs_for_plant"):
        getattr(mocks["garden_data"], name).return_value = []
    mocks["garden_data"].list_logs_paginated.return_value = {"items": [], "total": 0}
    mocks["watering_schedule"].list_due.return_value = []
    mocks["care_instructions"].list_care_instructions.return_value = []
    mocks["species"].list_species.return_value = []

    try:
        yield SimpleNamespace(**mocks)
    finally:
        for p in reversed(patches):
            p.stop()


def build_api_event(method, path, body=None, query=None, sub=ROUTE_TEST_SUB, raw_body=None,
                    extra_claims=None):
    """A minimal API Gateway REST proxy event with Cognito authorizer claims."""
    request_context = {
        "requestId": "req-route-test",
        "stage": "test",
        "httpMethod": method,
        "path": path,
        "resourcePath": path,
    }
    if sub is not None:
        request_context["authorizer"] = {"claims": {"sub": sub, **(extra_claims or {})}}
    if raw_body is None and body is not None:
        raw_body = json.dumps(body)
    return {
        "resource": path,
        "path": path,
        "httpMethod": method,
        "headers": {"Content-Type": "application/json"},
        "multiValueHeaders": {},
        "queryStringParameters": query,
        "multiValueQueryStringParameters": {k: [v] for k, v in query.items()} if query else None,
        "pathParameters": None,
        "stageVariables": None,
        "requestContext": request_context,
        "body": raw_body,
        "isBase64Encoded": False,
    }


@pytest.fixture
def api():
    """Call the real Lambda entry point; returns (status_code, decoded_json_body)."""
    from src.api import router  # noqa: PLC0415

    def call(method, path, body=None, query=None, sub=ROUTE_TEST_SUB, raw_body=None,
             extra_claims=None):
        response = router.lambda_handler(
            build_api_event(method, path, body=body, query=query, sub=sub, raw_body=raw_body,
                            extra_claims=extra_claims),
            None,
        )
        decoded = json.loads(response["body"]) if response.get("body") else None
        return response["statusCode"], decoded

    return call


@pytest.fixture(autouse=True)
def summary_refresh():
    """Stop garden writes from starting summary refreshes during tests.

    Every plant, action-log and watering write calls
    ``garden_service.request_summary_refresh``, which marks the garden changed
    and invokes the Lambda. That must never reach AWS from a test, so it is
    replaced with a mock for every test. Tests that care assert on the mock;
    tests of the real function use ``REAL_REQUEST_SUMMARY_REFRESH`` below.
    """
    with patch("src.api.services.garden_service.request_summary_refresh") as mock:
        yield mock
