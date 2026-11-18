"""Data access layer for the CareInstructions DynamoDB table."""

import os
import logging

import boto3
from boto3.dynamodb.conditions import Key

logger = logging.getLogger(__name__)

_table = None


def _get_table():
    global _table
    if _table is None:
        table_name = os.environ.get("CARE_INSTRUCTIONS_TABLE_NAME", "CareInstructions-dev")
        _table = boto3.resource("dynamodb").Table(table_name)
    return _table


def list_care_instructions(species_id: str) -> list[dict]:
    """Retrieve all care instructions for a species. (Access Pattern #9, #10)

    Args:
        species_id: The species identifier, e.g. "plant#rose".

    Returns a list of CareInstruction dicts sorted by instruction_id.
    Returns an empty list if none exist.
    """
    table = _get_table()
    resp = table.query(
        KeyConditionExpression=Key("species_id").eq(species_id)
    )
    return resp.get("Items", [])


def put_care_instruction(item: dict) -> None:
    """Write a new care instruction item to the CareInstructions table.

    The item dict must contain at minimum: species_id, instruction_id, title,
    content (body text), source_type, and created_at.
    """
    table = _get_table()
    table.put_item(Item=item)
