"""Upload route handlers for POST /api/v1/uploads/presign to generate S3 pre-signed PUT URLs."""

import os
import uuid
from datetime import datetime, timedelta, timezone

import boto3
from aws_lambda_powertools.event_handler.api_gateway import Router

from src.api.errors import ApiError
from src.api.middleware import require_garden
from src.api.dal import garden_data
from src.api.router import _get_request_id

router = Router()

_ALLOWED_CONTENT_TYPES = {"image/jpeg", "image/png", "image/webp"}

_CONTENT_TYPE_TO_EXT = {
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
}


@router.post("/uploads/presign")
@require_garden
def presign_upload(garden_id: str, user_id: str) -> dict:
    """POST /api/v1/uploads/presign — generate a pre-signed S3 PUT URL for a photo upload.

    Requirements: 15.1, 15.2, 15.3, 15.4, 15.5, 15.6
    """
    from src.api.router import app  # noqa: PLC0415

    body = app.current_event.json_body or {}

    instance_id = body.get("instance_id")
    content_type = body.get("content_type")

    if not instance_id:
        raise ApiError(400, "missing_field", "'instance_id' is required.")
    if not content_type:
        raise ApiError(400, "missing_field", "'content_type' is required.")

    # Validate plant exists in this garden (Req 15.3)
    plant = garden_data.get_plant(garden_id, instance_id)
    if not plant:
        raise ApiError(
            400,
            "not_found",
            f"Plant instance '{instance_id}' not found in this garden.",
        )

    # Validate content type (Req 15.4)
    if content_type not in _ALLOWED_CONTENT_TYPES:
        raise ApiError(
            400,
            "invalid_content_type",
            f"'content_type' must be one of {sorted(_ALLOWED_CONTENT_TYPES)}, got '{content_type}'.",
        )

    ext = _CONTENT_TYPE_TO_EXT[content_type]
    photo_id = str(uuid.uuid4())
    s3_key = f"photos/{garden_id}/{instance_id}/{photo_id}.{ext}"

    bucket_name = os.environ.get("PHOTO_BUCKET_NAME", "")
    s3_client = boto3.client("s3")
    upload_url = s3_client.generate_presigned_url(
        "put_object",
        Params={
            "Bucket": bucket_name,
            "Key": s3_key,
            "ContentType": content_type,
        },
        ExpiresIn=900,
    )

    expires_at = (datetime.now(timezone.utc) + timedelta(seconds=900)).isoformat()

    return {
        "upload_url": upload_url,
        "s3_key": s3_key,
        "expires_at": expires_at,
    }
