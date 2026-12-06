#!/usr/bin/env python3
"""Seed the species catalogue into the garden_plants DynamoDB table.

Usage:
    python scripts/seed_species.py [--table-name garden_plants-dev] [--region eu-west-2] [--dry-run]

The table name defaults to $SPECIES_TABLE_NAME (the variable the Lambda reads),
then to "garden_plants-dev". The region defaults to $AWS_REGION / $AWS_DEFAULT_REGION.

Items are keyed by `plant_id` in the format `plant#<name>` (e.g. `plant#rose`). The
fields match what the code reads:
  - dal/species.list_species projects `plant_id` and `common_name`.
  - agent_runner.get_plant_species returns common_name, scientific_name, type,
    sunlight_requirement, watering_frequency_days, min_temp_c, max_temp_c,
    frost_hardy, description and common_issues.
  - garden_service uses `watering_frequency_days` to set `next_watering_date`.

`plant_type` repeats `type` because data-model/dynamodb_data_model.md names the
column that way. Numbers are written as Decimal (boto3 rejects floats). Writes are
idempotent: re-running overwrites the same `plant_id` items.

Requirements: 2.2, 2.6
"""
import argparse
import os
import re
from decimal import Decimal

SPECIES_ID_RE = re.compile(r"^plant#\S+$")
DEFAULT_TABLE_NAME = "garden_plants-dev"

# name -> species data. `name` becomes the `plant#<name>` ID (lowercase, underscores).
_SPECIES = [
    {
        "name": "rose",
        "common_name": "Rose",
        "scientific_name": "Rosa spp.",
        "type": "shrub",
        "sunlight_requirement": "full sun",
        "watering_frequency_days": 3,
        "min_temp_c": -15,
        "max_temp_c": 35,
        "frost_hardy": True,
        "description": "Flowering shrub that likes rich, well-drained soil and good air flow.",
        "common_issues": ["aphids", "black spot", "powdery mildew", "rose rust"],
    },
    {
        "name": "grapevine",
        "common_name": "Grapevine",
        "scientific_name": "Vitis vinifera",
        "type": "vine",
        "sunlight_requirement": "full sun",
        "watering_frequency_days": 7,
        "min_temp_c": -10,
        "max_temp_c": 40,
        "frost_hardy": True,
        "description": "Climbing vine that needs a trellis, annual pruning and deep, infrequent watering.",
        "common_issues": ["powdery mildew", "downy mildew", "birds", "grape berry moth"],
    },
    {
        "name": "basil",
        "common_name": "Basil",
        "scientific_name": "Ocimum basilicum",
        "type": "herb",
        "sunlight_requirement": "full sun",
        "watering_frequency_days": 2,
        "min_temp_c": 10,
        "max_temp_c": 35,
        "frost_hardy": False,
        "description": "Tender annual herb. Pinch out flower buds to keep the leaves coming.",
        "common_issues": ["downy mildew", "slugs", "bolting", "root rot from overwatering"],
    },
    {
        "name": "mint",
        "common_name": "Mint",
        "scientific_name": "Mentha spp.",
        "type": "herb",
        "sunlight_requirement": "partial shade",
        "watering_frequency_days": 2,
        "min_temp_c": -20,
        "max_temp_c": 35,
        "frost_hardy": True,
        "description": "Vigorous perennial herb that spreads fast. Best grown in a pot.",
        "common_issues": ["mint rust", "spider mites", "aphids", "spreading too aggressively"],
    },
    {
        "name": "cherry_tomato",
        "common_name": "Cherry Tomato",
        "scientific_name": "Solanum lycopersicum var. cerasiforme",
        "type": "vegetable",
        "sunlight_requirement": "full sun",
        "watering_frequency_days": 2,
        "min_temp_c": 8,
        "max_temp_c": 35,
        "frost_hardy": False,
        "description": "Productive tomato that needs support, regular feeding and even watering.",
        "common_issues": ["blossom end rot", "blight", "aphids", "split fruit from uneven watering"],
    },
    {
        "name": "lavender",
        "common_name": "Lavender",
        "scientific_name": "Lavandula angustifolia",
        "type": "shrub",
        "sunlight_requirement": "full sun",
        "watering_frequency_days": 10,
        "min_temp_c": -15,
        "max_temp_c": 38,
        "frost_hardy": True,
        "description": "Drought-tolerant aromatic shrub that needs sharp drainage and a light trim after flowering.",
        "common_issues": ["root rot from wet soil", "leggy growth", "rosemary beetle"],
    },
    {
        "name": "hydrangea",
        "common_name": "Hydrangea",
        "scientific_name": "Hydrangea macrophylla",
        "type": "shrub",
        "sunlight_requirement": "partial shade",
        "watering_frequency_days": 3,
        "min_temp_c": -15,
        "max_temp_c": 32,
        "frost_hardy": True,
        "description": "Flowering shrub that likes moist soil and shelter from hot afternoon sun.",
        "common_issues": ["wilting in heat", "leaf spot", "powdery mildew", "late frost damage"],
    },
    {
        "name": "strawberry",
        "common_name": "Strawberry",
        "scientific_name": "Fragaria x ananassa",
        "type": "fruit",
        "sunlight_requirement": "full sun",
        "watering_frequency_days": 2,
        "min_temp_c": -10,
        "max_temp_c": 32,
        "frost_hardy": True,
        "description": "Low-growing fruit plant. Keep fruit off wet soil and water at the base.",
        "common_issues": ["slugs", "grey mould", "birds", "vine weevil"],
    },
]


def _to_decimal(value):
    """Convert numbers to Decimal (via str, so floats don't pick up binary noise)."""
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float)):
        return Decimal(str(value))
    return value


def build_species_items(species: list = None) -> list:
    """Build the garden_plants items. Pure function: no AWS access.

    Returns a list of dicts keyed by `plant_id` (`plant#<name>`), with numbers as
    Decimal and `common_issues` as a list of strings.
    """
    items = []
    for spec in species if species is not None else _SPECIES:
        spec = dict(spec)
        name = spec.pop("name")
        plant_id = f"plant#{name}"
        if not SPECIES_ID_RE.match(plant_id):
            raise ValueError(f"Invalid species ID: {plant_id!r}")
        item = {"plant_id": plant_id}
        item.update({key: _to_decimal(value) for key, value in spec.items()})
        item["plant_type"] = item["type"]
        items.append(item)
    return items


def seed_species(table_name: str, region: str = None, dry_run: bool = False) -> int:
    """Write the species catalogue to `table_name`. Returns the number of items."""
    items = build_species_items()
    print(f"Table  : {table_name}")
    print(f"Region : {region or '(default)'}")
    print(f"Species: {len(items)}")
    if dry_run:
        for item in items:
            print(f"  [dry-run] {item['plant_id']}")
        return len(items)

    import boto3  # imported here so build_species_items works without boto3 configured

    table = boto3.resource("dynamodb", region_name=region).Table(table_name)
    with table.batch_writer(overwrite_by_pkeys=["plant_id"]) as batch:
        for item in items:
            batch.put_item(Item=item)
            print(f"  wrote {item['plant_id']}")
    return len(items)


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="Seed the garden_plants species table.")
    parser.add_argument(
        "--table-name",
        default=os.environ.get("SPECIES_TABLE_NAME", DEFAULT_TABLE_NAME),
        help=f"Species table (default: $SPECIES_TABLE_NAME or {DEFAULT_TABLE_NAME})",
    )
    parser.add_argument(
        "--region",
        default=os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION"),
        help="AWS region (default: $AWS_REGION / $AWS_DEFAULT_REGION)",
    )
    parser.add_argument("--dry-run", action="store_true", help="Print what would be written")
    args = parser.parse_args(argv)
    seed_species(args.table_name, args.region, args.dry_run)


if __name__ == "__main__":
    main()
