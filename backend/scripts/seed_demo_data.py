#!/usr/bin/env python3
"""Seed a demo garden for one Cognito user into G's DynamoDB tables.

Usage:
    python scripts/seed_demo_data.py --cognito-sub <sub> [--email you@example.com]
        [--display-name "Demo Gardener"] [--garden-id garden-<sub>]
        [--city London --latitude 51.5074 --longitude -0.1278]
        [--garden-table-name GardenData-dev] [--user-profiles-table-name UserProfiles-dev]
        [--region eu-west-2] [--dry-run]

Run scripts/seed_species.py first: the plants point at its `plant#<name>` species.

`--cognito-sub` is the `sub` claim of the user's Cognito ID token (find it in the
user pool, or decode the token). It becomes the `user_id` partition key of the
UserProfiles item, which is how the API resolves the caller's garden.

What gets written
  GardenData (garden_id / sort_key)
    GARDEN                                         the Garden_Record, with latitude,
                                                   longitude and city
    PLANT#<instance_id>                            eight plants, with last_watered_at
                                                   and next_watering_date
    LOG#<instance_id>#<occurred_at>#<action_id>    action logs
  UserProfiles (user_id)
    <cognito sub>   garden_id, display_name, email, created_at. No latitude or
                    longitude: the location lives on the Garden_Record.

Item formats match what the app writes (dal/garden_data.py plus
services/garden_service.create_plant / create_action_log). Numbers are Decimal
because boto3 rejects floats. Instance and action IDs are derived from the garden
ID, so re-running on the same day overwrites the same items. Logs are dated
relative to today, so a re-run on a later day adds a fresh set of logs.

Requirements: 2.6, 3.1, 4.2
"""
import argparse
import os
import sys
import uuid
from datetime import datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
from pathlib import Path
from typing import Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
import seed_species  # noqa: E402  (sibling script: the source of the species IDs)

DEFAULT_GARDEN_TABLE = "GardenData-dev"
DEFAULT_USER_PROFILES_TABLE = "UserProfiles-dev"
DEFAULT_DISPLAY_NAME = "Demo Gardener"
DEFAULT_EMAIL = "demo@example.com"
DEFAULT_CITY = "London"
DEFAULT_LATITUDE = "51.5074"
DEFAULT_LONGITUDE = "-0.1278"

# Namespace for deterministic instance/action IDs (uuid5), so re-runs overwrite.
_ID_NAMESPACE = uuid.UUID("6f1c2d6e-3a54-4b8e-9d0c-5a1f7e2b9c10")

# species name -> demo plant. `days_since_watered` drives last_watered_at and
# next_watering_date (= last watered + the species' watering_frequency_days), so a
# few plants are overdue and the watering list has something to show.
_PLANTS = [
    {"species": "rose", "nickname": "Rosie", "emoji": "🌹", "location": "Front bed",
     "planted_days_ago": 400, "status": "thriving", "days_since_watered": 4},
    {"species": "basil", "nickname": "Basil Fawlty", "emoji": "🌿", "location": "Kitchen windowsill",
     "planted_days_ago": 45, "status": "thriving", "days_since_watered": 1},
    {"species": "grapevine", "nickname": "Backyard Vine", "emoji": "🍇", "location": "South fence",
     "planted_days_ago": 700, "status": "needs_attention", "days_since_watered": 6},
    {"species": "mint", "nickname": "Minty", "emoji": "🌱", "location": "Patio pot",
     "planted_days_ago": 120, "status": "thriving", "days_since_watered": 3},
    {"species": "cherry_tomato", "nickname": "Tommy", "emoji": "🍅", "location": "Greenhouse",
     "planted_days_ago": 60, "status": "thriving", "days_since_watered": 2},
    {"species": "lavender", "nickname": "Lavender Lane", "emoji": "💜", "location": "Gravel border",
     "planted_days_ago": 300, "status": "thriving", "days_since_watered": 5},
    {"species": "hydrangea", "nickname": "Blue Belle", "emoji": "💠", "location": "Shady corner",
     "planted_days_ago": 500, "status": "alert", "days_since_watered": 4},
    {"species": "strawberry", "nickname": "Berry Patch", "emoji": "🍓", "location": "Raised bed",
     "planted_days_ago": 90, "status": "thriving", "days_since_watered": 2},
]

# Extra action logs besides each plant's `watered` log.
# (species, days_ago, hour, action_type, title, notes, severity, resolved)
_EXTRA_LOGS = [
    ("rose", 10, 9, "pruned", "Deadheaded", "Removed spent blooms and trimmed crossing stems.", None, False),
    ("rose", 6, 18, "issue_found", "Aphids on new growth", "Clusters of aphids on the buds.", "moderate", False),
    ("grapevine", 14, 10, "pruned", "Summer prune", "Trimmed back long shoots and thinned the leaves.", None, False),
    ("grapevine", 3, 17, "issue_found", "White powder on leaves", "Looks like powdery mildew on lower leaves.", "mild", False),
    ("cherry_tomato", 8, 8, "fertilised", "Tomato feed", "Liquid tomato feed at half strength.", None, False),
    ("hydrangea", 5, 12, "issue_found", "Wilting in afternoon sun", "Leaves droop by mid-afternoon even when watered.", "moderate", False),
    ("basil", 20, 9, "repotted", "Moved to a bigger pot", "Roots were filling the old pot.", None, False),
    ("mint", 12, 11, "issue_found", "Spider mites", "Fine webbing under the leaves. Treated with a soap spray.", "mild", True),
    ("lavender", 25, 10, "pruned", "Light trim", "Trimmed spent flower spikes after flowering.", None, False),
]


def _instance_id(garden_id: str, species_name: str) -> str:
    return str(uuid.uuid5(_ID_NAMESPACE, f"{garden_id}/plant/{species_name}"))


def _action_id(garden_id: str, species_name: str, action_type: str, days_ago: int) -> str:
    return str(uuid.uuid5(_ID_NAMESPACE, f"{garden_id}/log/{species_name}/{action_type}/{days_ago}"))


def _coordinate(name: str, value, limit: int) -> Decimal:
    try:
        number = Decimal(str(value))
    except InvalidOperation:
        raise ValueError(f"{name} must be a number, got {value!r}.") from None
    if not number.is_finite() or abs(number) > limit:
        raise ValueError(f"{name} must be between -{limit} and {limit}, got {value!r}.")
    return number


def _utc(now: Optional[datetime]) -> datetime:
    now = now or datetime.now(timezone.utc)
    if now.tzinfo is None:
        now = now.replace(tzinfo=timezone.utc)
    return now.astimezone(timezone.utc)


def _timestamp(now: datetime, days_ago: int, hour: int) -> str:
    """ISO 8601 UTC timestamp `days_ago` days before `now`, at `hour`:00:00.

    Same format as garden_service._now_iso (`datetime.isoformat()` in UTC).
    """
    moment = (now - timedelta(days=days_ago)).replace(hour=hour, minute=0, second=0, microsecond=0)
    return moment.isoformat()


def _without_none(item: dict) -> dict:
    return {k: v for k, v in item.items() if v is not None}


def _log_item(garden_id: str, instance_id: str, action_id: str, occurred_at: str, *,
              action_type: str, title=None, notes=None, severity=None, resolved=False) -> dict:
    """An action log item: garden_service._build_log_item fields plus garden_data.put_log keys."""
    return {
        "garden_id": garden_id,
        "sort_key": f"LOG#{instance_id}#{occurred_at}#{action_id}",
        "entity_type": "log",
        "instance_id": instance_id,
        "action_id": action_id,
        "occurred_at": occurred_at,
        **_without_none({
            "action_type": action_type,
            "title": title,
            "notes": notes,
            "severity": severity,
            "logged_by": "user",
            "is_draft": False,
            "image_refs": [],
            "resolved": resolved,
        }),
    }


def build_demo_items(
    cognito_sub: str,
    garden_id: Optional[str] = None,
    display_name: str = DEFAULT_DISPLAY_NAME,
    email: str = DEFAULT_EMAIL,
    city: Optional[str] = DEFAULT_CITY,
    latitude=DEFAULT_LATITUDE,
    longitude=DEFAULT_LONGITUDE,
    now: Optional[datetime] = None,
) -> dict:
    """Build every item to seed. Pure function: no AWS access.

    Returns {"garden_items": [...GardenData items...], "user_profile": {...}}.
    Numbers are Decimal. The user profile has no latitude/longitude.
    """
    if not isinstance(cognito_sub, str) or not cognito_sub.strip() or any(c.isspace() for c in cognito_sub):
        raise ValueError("cognito_sub must be a non-blank string without whitespace.")
    garden_id = garden_id or f"garden-{cognito_sub}"
    now = _utc(now)
    created_at = now.isoformat()

    species_by_name = {
        item["plant_id"].removeprefix("plant#"): item for item in seed_species.build_species_items()
    }

    garden_record = _without_none({
        "garden_id": garden_id,
        "sort_key": "GARDEN",
        "entity_type": "garden",
        "garden_name": f"{display_name}'s Garden",
        "owner_user_id": cognito_sub,
        "created_at": created_at,
        "latitude": _coordinate("latitude", latitude, 90),
        "longitude": _coordinate("longitude", longitude, 180),
        "city": city or None,
    })

    plant_items, log_items, instance_ids = [], [], {}
    for plant in _PLANTS:
        name = plant["species"]
        species = species_by_name[name]  # KeyError if the species isn't seeded
        instance_id = instance_ids[name] = _instance_id(garden_id, name)

        watered_at = _timestamp(now, plant["days_since_watered"], 8)
        next_due = (
            datetime.fromisoformat(watered_at).date()
            + timedelta(days=int(species["watering_frequency_days"]))
        ).isoformat()
        plant_items.append({
            "garden_id": garden_id,
            "sort_key": f"PLANT#{instance_id}",
            "entity_type": "plant",
            "instance_id": instance_id,
            "species_id": species["plant_id"],
            "nickname": plant["nickname"],
            "emoji": plant["emoji"],
            "garden_location": plant["location"],
            "planted_at": _timestamp(now, plant["planted_days_ago"], 9),
            "status": plant["status"],
            "updated_at": watered_at,
            "last_watered_at": watered_at,
            "next_watering_date": next_due,
        })
        log_items.append(_log_item(
            garden_id, instance_id,
            _action_id(garden_id, name, "watered", plant["days_since_watered"]), watered_at,
            action_type="watered",
        ))

    for name, days_ago, hour, action_type, title, notes, severity, resolved in _EXTRA_LOGS:
        occurred_at = _timestamp(now, days_ago, hour)
        log_items.append(_log_item(
            garden_id, instance_ids[name], _action_id(garden_id, name, action_type, days_ago), occurred_at,
            action_type=action_type, title=title, notes=notes, severity=severity, resolved=resolved,
        ))

    user_profile = {
        "user_id": cognito_sub,
        "garden_id": garden_id,
        "display_name": display_name,
        "email": email,
        "created_at": created_at,
    }
    return {"garden_items": [garden_record, *plant_items, *log_items], "user_profile": user_profile}


def seed_demo_data(
    cognito_sub: str,
    garden_table_name: str = DEFAULT_GARDEN_TABLE,
    user_profiles_table_name: str = DEFAULT_USER_PROFILES_TABLE,
    region: Optional[str] = None,
    dry_run: bool = False,
    **build_kwargs,
) -> dict:
    """Write the demo garden and user profile. Returns the built items."""
    data = build_demo_items(cognito_sub, **build_kwargs)
    garden_items, profile = data["garden_items"], data["user_profile"]
    print(f"Cognito sub    : {cognito_sub}")
    print(f"Garden id      : {profile['garden_id']}")
    print(f"GardenData     : {garden_table_name} ({len(garden_items)} items)")
    print(f"UserProfiles   : {user_profiles_table_name} (1 item)")
    print(f"Region         : {region or '(default)'}")
    if dry_run:
        for item in garden_items:
            print(f"  [dry-run] {item['sort_key']}")
        print(f"  [dry-run] user {profile['user_id']}")
        return data

    import boto3  # imported here so build_demo_items works without boto3 configured

    dynamodb = boto3.resource("dynamodb", region_name=region)
    with dynamodb.Table(garden_table_name).batch_writer(
        overwrite_by_pkeys=["garden_id", "sort_key"]
    ) as batch:
        for item in garden_items:
            batch.put_item(Item=item)
    dynamodb.Table(user_profiles_table_name).put_item(Item=profile)
    print("Done.")
    return data


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="Seed a demo garden and user profile.")
    parser.add_argument("--cognito-sub", required=True,
                        help="The user's Cognito `sub` (becomes the UserProfiles user_id)")
    parser.add_argument("--garden-id", help="Garden ID (default: garden-<cognito-sub>)")
    parser.add_argument("--display-name", default=DEFAULT_DISPLAY_NAME)
    parser.add_argument("--email", default=DEFAULT_EMAIL)
    parser.add_argument("--city", default=DEFAULT_CITY)
    parser.add_argument("--latitude", default=DEFAULT_LATITUDE)
    parser.add_argument("--longitude", default=DEFAULT_LONGITUDE)
    parser.add_argument(
        "--garden-table-name",
        default=os.environ.get("GARDEN_DATA_TABLE_NAME", DEFAULT_GARDEN_TABLE),
        help=f"GardenData table (default: $GARDEN_DATA_TABLE_NAME or {DEFAULT_GARDEN_TABLE})",
    )
    parser.add_argument(
        "--user-profiles-table-name",
        default=os.environ.get("USER_PROFILES_TABLE_NAME", DEFAULT_USER_PROFILES_TABLE),
        help=f"UserProfiles table (default: $USER_PROFILES_TABLE_NAME or {DEFAULT_USER_PROFILES_TABLE})",
    )
    parser.add_argument(
        "--region",
        default=os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION"),
        help="AWS region (default: $AWS_REGION / $AWS_DEFAULT_REGION)",
    )
    parser.add_argument("--dry-run", action="store_true", help="Print what would be written")
    args = parser.parse_args(argv)

    try:
        seed_demo_data(
            args.cognito_sub,
            garden_table_name=args.garden_table_name,
            user_profiles_table_name=args.user_profiles_table_name,
            region=args.region,
            dry_run=args.dry_run,
            garden_id=args.garden_id,
            display_name=args.display_name,
            email=args.email,
            city=args.city,
            latitude=args.latitude,
            longitude=args.longitude,
        )
    except ValueError as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
