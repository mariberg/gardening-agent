"""Data access layer for the UserProfiles DynamoDB table."""

import os
import logging
from typing import Optional

import boto3
from botocore.exceptions import ClientError

logger = logging.getLogger(__name__)

_table = None


def _get_table():
    global _table
    if _table is None:
        table_name = os.environ.get("USER_PROFILES_TABLE_NAME", "UserProfiles-dev")
        _table = boto3.resource("dynamodb").Table(table_name)
    return _table


def get_profile(user_id: str) -> Optional[dict]:
    """Retrieve a UserProfile by user_id (primary key = Cognito sub).

    Single GetItem; used by the auth middleware and /users/me routes.
    Returns the profile dict, or None if not found.

    Requirements: 4.2, 4.3
    """
    table = _get_table()
    resp = table.get_item(Key={"user_id": user_id})
    return resp.get("Item")


def update_profile(user_id: str, fields: dict) -> None:
    """Update specific fields on a UserProfile using UpdateItem.

    Only the keys present in *fields* are written; all other attributes
    are left unchanged (satisfies Req 14.2, 14.3 partial-update semantics).

    Uses ExpressionAttributeNames to avoid reserved-word conflicts.
    """
    if not fields:
        return

    table = _get_table()
    update_expr = "SET " + ", ".join(f"#f_{k} = :v_{k}" for k in fields)
    expr_names = {f"#f_{k}": k for k in fields}
    expr_vals = {f":v_{k}": v for k, v in fields.items()}

    table.update_item(
        Key={"user_id": user_id},
        UpdateExpression=update_expr,
        ExpressionAttributeNames=expr_names,
        ExpressionAttributeValues=expr_vals,
    )


def create_profile(item: dict) -> bool:
    """Create a UserProfile only if none exists for its ``user_id``.

    Returns True if it was created, False if a profile already existed (for
    example another request created it first). Never overwrites.
    """
    try:
        _get_table().put_item(
            Item=item,
            ConditionExpression="attribute_not_exists(user_id)",
        )
    except ClientError as exc:
        if exc.response.get("Error", {}).get("Code") == "ConditionalCheckFailedException":
            return False
        raise
    return True
