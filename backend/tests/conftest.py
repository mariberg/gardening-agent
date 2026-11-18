"""
Pytest configuration and Hypothesis settings for the Gardening App API test suite.
"""
import sys
import os

# Ensure src/ is on the path for imports like `from src.api...`
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

# Pre-load src.api.router (and its dependencies, including src.api.errors) so
# all real module objects are fully registered in sys.modules before any test
# file injects stubs. This prevents test_enums.py's stub injection for
# sys.modules["src.api.errors"] from clobbering the already-loaded real module,
# and ensures patch("src.api.router.app") works when tests run together.
import src.api.errors  # noqa: F401, E402
import src.api.router  # noqa: F401, E402

from hypothesis import settings, HealthCheck

# Register Hypothesis profiles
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
