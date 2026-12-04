"""Data access layer for the Species (garden_plants) DynamoDB table."""

import os
import logging
from typing import Optional

import boto3

logger = logging.getLogger(__name__)

_table = None


def _get_table():
    global _table
    if _table is None:
        table_name = os.environ.get("SPECIES_TABLE_NAME", "garden_plants-dev")
        _table = boto3.resource("dynamodb").Table(table_name)
    return _table


def get_species(species_id: str) -> Optional[dict]:
    """Retrieve species metadata by plant_id (e.g. 'plant#rose').

    The Species table uses 'plant_id' as its primary key (not 'species_id'),
    so we key on that attribute.

    Returns the species dict with fields including common_name, scientific_name,
    sunlight_requirement, watering_frequency_days, etc. Returns None if not found.
    """
    table = _get_table()
    resp = table.get_item(Key={"plant_id": species_id})
    return resp.get("Item")


def list_species() -> list[dict]:
    """List the species catalogue as [{plant_id, common_name}, ...].

    Uses a Scan with a projection (the catalogue is small reference data) and
    follows LastEvaluatedKey until the whole table has been read.
    """
    table = _get_table()
    kwargs = {
        "ProjectionExpression": "#pid, #cn",
        "ExpressionAttributeNames": {"#pid": "plant_id", "#cn": "common_name"},
    }
    items: list[dict] = []
    while True:
        resp = table.scan(**kwargs)
        items.extend(resp.get("Items", []))
        last_key = resp.get("LastEvaluatedKey")
        if not last_key:
            return items
        kwargs["ExclusiveStartKey"] = last_key
