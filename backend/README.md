# Gardening Agent backend

The backend for the gardening app: a Cognito-protected REST API on API Gateway, one Python Lambda, five DynamoDB tables and two [Strands](https://strandsagents.com/) agents running on Amazon Bedrock (Nova Pro).

The Flutter app in `../frontend` talks to this API. See `data-model/dynamodb_data_model.md` for the table layouts.

## Architecture

- **One Lambda**, `gardening-api-handler-<env>`, serves every `/api/v1/*` route (Lambda Powertools `APIGatewayRestResolver`, handler `src.api.router.lambda_handler`). It is deployed as a single zip from S3, with its dependencies bundled and no Lambda layer. Runtime is Python 3.12, timeout 300 s, memory 512 MB.
- **Cognito** (`CognitoUserPool` and `CognitoUserPoolClient`) is the only way in. Every non-OPTIONS method uses a `COGNITO_USER_POOLS` authorizer. The Lambda reads the `sub` claim, fetches that user's item from the UserProfiles table (`user_id` = the sub) and uses the `garden_id` stored there. A garden ID is never accepted from the request. A missing sub returns 401 `invalid_sub`, and a user with no profile item returns 401 `no_profile`.
- **Async work by self-invoke.** API Gateway gives a request 29 seconds, so agent runs happen in a second, fire-and-forget invocation of the same Lambda (`{"async_task": {...}}`, sent by `src/api/async_trigger.py`). The tasks are `session_open`, `chat_turn` and `review_care_instruction` (a placeholder that only logs).
- **Session-open agent.** `POST /agent/session-open` returns 202 and triggers `session_open`. The agent reads the garden, plants, species, recent logs and the weather, then saves the dashboard summary (`GET /dashboard/summary`) and today's watering tasks (`GET /watering/due`). `GET /dashboard/summary` also triggers it when no summary exists yet.
- **Action-log chat is asynchronous with polling.** Each action log has its own conversation thread (`CHAT#<action_id>` in GardenData).
  1. `POST /action-logs/{action_id}/chat` with `{"message": "..."}` records a pending turn, triggers `chat_turn` and returns 202 with `turn_id`.
  2. `GET /action-logs/{action_id}/chat?turn_id=<id>` returns `pending`, `done` (with `reply`) or `error`. Poll every 1 to 2 seconds. A turn pending for more than 5 minutes is reported as `error`.
  3. `DELETE /action-logs/{action_id}/chat` resets the thread.
  A second POST while a fresh turn is pending returns 409 `turn_in_progress`.
- **Shared service layer.** REST routes and agent tools both write through `src/api/services/garden_service.py`, so validation and item formats are the same for both.
- **Guardrails.** No agent tool takes `garden_id` or `user_id`. The garden is bound to a `ContextVar` in `src/api/agent_runner.py` before each run and reset afterwards. The weather tool calls one fixed Open-Meteo URL using the garden's stored coordinates. The tests fail if any of this is removed.

```
backend/
├── src/api/
│   ├── router.py            # route registration and async task dispatch
│   ├── middleware.py        # require_garden: Cognito sub -> UserProfiles -> garden_id
│   ├── agent_runner.py      # Strands agents, tools and guardrails
│   ├── async_trigger.py     # Lambda self-invoke helper
│   ├── services/            # garden_service: every write goes through here
│   ├── dal/                 # DynamoDB access (GardenData, species, profiles, watering, care instructions)
│   └── routes/              # plants, action_logs, watering, dashboard, users, care_instructions, agent
├── tests/                   # pytest suite (no AWS needed)
├── scripts/
│   ├── seed_species.py      # species catalogue -> garden_plants table
│   ├── seed_demo_data.py    # demo garden + user profile for one Cognito sub
│   └── smoke_test.sh        # calls every endpoint on a deployed stack
├── cloudformation/
│   ├── infrastructure.yaml
│   └── parameters/dev.json
├── data-model/
├── legacy/                  # retired agent Lambda, layer and old zips (not deployed)
├── requirements.txt         # pinned runtime dependencies
└── requirements-dev.txt     # pinned test dependencies
```

## Prerequisites

- An AWS account and the [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html), configured with credentials that can deploy CloudFormation, Lambda, API Gateway, Cognito, DynamoDB and IAM resources.
- Python 3.12, plus `zip` and `curl`. `jq` is optional (the smoke test falls back to `python3`).
- Amazon Bedrock access to **Nova Pro** (`amazon.nova-pro-v1:0`) in the stack's `BedrockRegion` (default `eu-west-2`). Enable it in the [Bedrock console](https://console.aws.amazon.com/bedrock/home#/modelaccess).

The commands below are for macOS and Linux (bash or zsh). Run everything from the `backend/` directory.

## Running the tests

The tests need no AWS credentials, no environment variables and no network access. Strands is stubbed in `tests/conftest.py`, and DynamoDB calls and the weather API are mocked.

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt -r requirements-dev.txt
.venv/bin/python -m pytest
```

`pytest.ini` limits collection to `tests/`, so the code in `legacy/` isn't run. Some useful variations:

```bash
# Guardrail tests only
.venv/bin/python -m pytest tests/test_garden_tool_guardrails.py -v

# Stop at the first failure
.venv/bin/python -m pytest -x
```

## Configuration

Copy the example file, edit it, and load it. Run `source .env` in every new terminal, because the variables don't persist between sessions. `.env` is git-ignored.

```bash
cp .env.example .env
source .env
```

| Variable | Meaning |
|---|---|
| `AWS_PROFILE` | AWS CLI profile (remove the line to use default credentials) |
| `S3_BUCKET` | Bucket for the Lambda zip. It must be in `AWS_REGION` |
| `AWS_REGION` | Region to deploy into |
| `STACK_NAME` | CloudFormation stack name |
| `ENV` | The template's `Environment` parameter. Allowed values: `dev`, `staging`, `prod` |
| `BASE` | The API URL (the `ApiGatewayUrl` output). Filled in after the first deploy |

The table names are fixed per environment (for example `GardenData-dev`), and so are the IAM role and Lambda names. You can't deploy two stacks with the same `ENV` into one account and region.

## Deploy

### 1. Package the single zip

The function has no `Architectures` setting in the template, so it runs on **x86_64**. The dependencies must be Linux wheels built for that architecture and Python 3.12, even if you package on a Mac. `boto3` is left out because the Lambda runtime provides it.

```bash
rm -rf package function.zip
python3 -m pip install -r requirements.txt -t package/ \
  --platform manylinux2014_x86_64 \
  --python-version 3.12 \
  --implementation cp \
  --only-binary=:all:
cp -r src package/
(cd package && zip -r ../function.zip . -x '*/__pycache__/*')
```

`src/` goes at the root of the zip, because the handler is `src.api.router.lambda_handler`. Only `src/` is bundled, so `legacy/` and `tests/` stay out.

If you add `Architectures: [arm64]` to the function in the template, use `--platform manylinux2014_aarch64` instead.

### 2. Create the S3 bucket and upload the zip

Skip the first command if you already have a bucket in `$AWS_REGION`. Bucket names are globally unique.

```bash
aws s3 mb s3://$S3_BUCKET --region $AWS_REGION
aws s3 cp function.zip s3://$S3_BUCKET/gardening-agent/function.zip --region $AWS_REGION
```

### 3. Deploy the CloudFormation stack

```bash
aws cloudformation deploy \
  --template-file cloudformation/infrastructure.yaml \
  --stack-name $STACK_NAME \
  --capabilities CAPABILITY_NAMED_IAM \
  --region $AWS_REGION \
  --parameter-overrides \
      Environment=$ENV \
      CodeS3Bucket=$S3_BUCKET \
      CodeS3Key=gardening-agent/function.zip
```

`CodeS3Bucket` and `CodeS3Key` are the only required parameters. The others have defaults:

| Parameter | Default | Notes |
|---|---|---|
| `Environment` | `dev` | `dev`, `staging` or `prod`. Becomes the table suffix and the API stage name |
| `PlantDefinitionsTableName` | `garden_plants` | Species table (`garden_plants-<env>`) |
| `GardenDataTableName` | `GardenData` | `GardenData-<env>` |
| `UserProfilesTableName` | `UserProfiles` | `UserProfiles-<env>` |
| `WateringScheduleTableName` | `WateringSchedule` | `WateringSchedule-<env>`, with a TTL on `ttl` |
| `CareInstructionsTableName` | `CareInstructions` | `CareInstructions-<env>` |
| `LambdaFunctionName` | `gardening-agent` | Prefix for the Cognito, API and IAM role names. The function itself is always `gardening-api-handler-<env>` |
| `BedrockRegion` | `eu-west-2` | Region used for Nova Pro. The execution role may only invoke that model |

`cloudformation/parameters/dev.json` holds a dev set of values (`Environment`, the species table, `LambdaFunctionName`, `BedrockRegion`, `CodeS3Bucket`, `CodeS3Key`) if you'd rather use `aws cloudformation create-stack --parameters file://...`. Replace its `CodeS3Bucket` placeholder first.

The stack creates the Cognito user pool and client, the REST API with its stage, the Lambda with its execution role, and the five DynamoDB tables. It has no Function URL, and API Gateway is the only outside caller allowed to invoke the Lambda.

### 4. Read the stack outputs

```bash
stack_output() {
  aws cloudformation describe-stacks --stack-name $STACK_NAME --region $AWS_REGION \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text
}

export BASE=$(stack_output ApiGatewayUrl)           # ends in /api/v1
export POOL_ID=$(stack_output CognitoUserPoolId)
export CLIENT_ID=$(stack_output CognitoUserPoolClientId)
echo $BASE
```

Put the `BASE` value in your `.env` as well. Other outputs: `ApiGatewayId`, `ApiGatewayStageName`, `LambdaFunctionName`, `LambdaFunctionArn`, `PlantDefinitionsTableName`, `PlantDefinitionsTableArn` and `IAMRoleArn`.

## Create a user and seed their garden

A signed-in user can only use the API once a UserProfiles item exists for their Cognito `sub`. The seed script creates it.

### 1. Create the Cognito user

The pool uses the email address as the username. The password must have at least 8 characters, with upper and lower case letters, a number and a symbol. Avoid commas in it, because step 3 passes it as a comma-separated list.

```bash
export USER_EMAIL=you@example.com
export USER_PASSWORD='ChangeMe-123'

aws cognito-idp admin-create-user \
  --user-pool-id $POOL_ID \
  --username $USER_EMAIL \
  --user-attributes Name=email,Value=$USER_EMAIL Name=email_verified,Value=true \
  --message-action SUPPRESS \
  --region $AWS_REGION

aws cognito-idp admin-set-user-password \
  --user-pool-id $POOL_ID \
  --username $USER_EMAIL \
  --password "$USER_PASSWORD" \
  --permanent \
  --region $AWS_REGION
```

`--permanent` skips the `FORCE_CHANGE_PASSWORD` state, so the user can sign in straight away.

### 2. Get the user's `sub`

```bash
export COGNITO_SUB=$(aws cognito-idp admin-get-user \
  --user-pool-id $POOL_ID \
  --username $USER_EMAIL \
  --region $AWS_REGION \
  --query "UserAttributes[?Name=='sub'].Value | [0]" --output text)
echo $COGNITO_SUB
```

### 3. Get an ID token

The app client allows `USER_PASSWORD_AUTH`, so a plain `initiate-auth` works. Use the **ID token**, not the access token. Tokens last about an hour, so run this again when calls start returning 401.

```bash
export ID_TOKEN=$(aws cognito-idp initiate-auth \
  --auth-flow USER_PASSWORD_AUTH \
  --client-id $CLIENT_ID \
  --auth-parameters "USERNAME=$USER_EMAIL,PASSWORD=$USER_PASSWORD" \
  --region $AWS_REGION \
  --query 'AuthenticationResult.IdToken' --output text)
```

### 4. Seed the species and the demo garden

The seed scripts use `boto3`, which is in the test virtualenv (see [Running the tests](#running-the-tests)). Seed the species first, because the demo plants refer to `plant#<name>` species IDs.

```bash
.venv/bin/python scripts/seed_species.py \
  --table-name garden_plants-$ENV --region $AWS_REGION

.venv/bin/python scripts/seed_demo_data.py \
  --cognito-sub $COGNITO_SUB \
  --email $USER_EMAIL \
  --garden-table-name GardenData-$ENV \
  --user-profiles-table-name UserProfiles-$ENV \
  --region $AWS_REGION
```

`seed_demo_data.py` writes the Garden_Record (with a location), eight plants, action logs, and a UserProfiles item whose `user_id` is the sub. The garden ID defaults to `garden-<sub>`. The default location is London. Change it with `--city`, `--latitude` and `--longitude`, and the display name with `--display-name`. Add `--dry-run` to either script to print what it would write. Re-running the scripts overwrites the same items.

### 5. Try it

```bash
curl -H "Authorization: Bearer $ID_TOKEN" "$BASE/plants"

# Refresh the dashboard summary and today's watering tasks (returns 202)
curl -X POST -H "Authorization: Bearer $ID_TOKEN" "$BASE/agent/session-open"
curl -H "Authorization: Bearer $ID_TOKEN" "$BASE/dashboard/summary"
```

## Smoke test

`scripts/smoke_test.sh` calls every endpoint with your ID token. It covers the 401 cases, plants, action logs, watering, the dashboard, care instructions and the full chat flow (POST, poll, DELETE).

```bash
BASE=$BASE ID_TOKEN=$ID_TOKEN ./scripts/smoke_test.sh
```

Run it against a dev stack. It leaves a few records behind, all marked `smoke-test`, and it prints their IDs at the end. The chat step waits for a real Bedrock reply, up to `CHAT_TIMEOUT` seconds (default 120). `SPECIES_ID` (default `plant#rose`) must exist in the species table. The script exits with 0 if every check passed.

## API endpoints

All routes are under `$BASE` (which ends in `/api/v1`) and need the `Authorization` header.

| Method and path | Purpose |
|---|---|
| `GET /plants`, `POST /plants`, `GET /plants/{instance_id}` | List, add and read plants |
| `GET /plants/{instance_id}/action-logs`, `POST /plants/{instance_id}/action-logs` | A plant's action logs |
| `GET /action-logs`, `PATCH /action-logs/{action_id}` | All logs (filter by `type`, `resolved`, `date`), and update `is_draft` or `image_refs` |
| `POST`, `GET`, `DELETE /action-logs/{action_id}/chat` | Async chat: start a turn, poll it with `?turn_id=`, reset the thread |
| `GET /watering/due`, `POST /watering/bulk-log` | Today's and overdue watering, and ticking plants off in bulk |
| `GET /dashboard/summary`, `POST /agent/session-open` | The AI summary, and a refresh of it |
| `GET /users/me`, `PATCH /users/me`, `GET /users/me/stats` | Profile (`name`, `location`) and garden statistics |
| `GET /plants/{instance_id}/care-instructions`, `POST /care-instructions` | Read and submit care instructions |

## Redeploying

### Code-only changes (under `src/`)

Repackage, upload and update the function. There's no need to touch the stack.

```bash
rm -rf package/src function.zip
cp -r src package/
(cd package && zip -r ../function.zip . -x '*/__pycache__/*')
aws s3 cp function.zip s3://$S3_BUCKET/gardening-agent/function.zip --region $AWS_REGION
aws lambda update-function-code \
  --function-name gardening-api-handler-$ENV \
  --s3-bucket $S3_BUCKET \
  --s3-key gardening-agent/function.zip \
  --region $AWS_REGION
aws lambda wait function-updated --function-name gardening-api-handler-$ENV --region $AWS_REGION
```

If you changed `requirements.txt`, run the full [packaging step](#1-package-the-single-zip) instead of the first three lines.

Re-running `aws cloudformation deploy` with the same `CodeS3Key` doesn't update the code, because CloudFormation sees no change. To deploy code through the stack, upload the zip under a new key (for example `gardening-agent/function-<version>.zip`) and pass that as `CodeS3Key`.

### Template changes

Re-run the [deploy command](#3-deploy-the-cloudformation-stack). If you added or changed API Gateway methods, also create a new API deployment, because CloudFormation doesn't redeploy the stage when only the methods changed:

```bash
aws apigateway create-deployment \
  --rest-api-id $(stack_output ApiGatewayId) \
  --stage-name $ENV \
  --region $AWS_REGION
```

### If you changed a tool's parameters

Saved chat threads contain tool calls in the old format, and Bedrock rejects them with an `invalid sequence as part of ToolUse` error. Reset each affected thread after deploying:

```bash
curl -X DELETE -H "Authorization: Bearer $ID_TOKEN" "$BASE/action-logs/<action_id>/chat"
```

## Teardown

Delete the stack. This removes the Lambda, the API, the Cognito user pool **and its users**, the IAM role and all five DynamoDB tables **with their data**. The template sets no `DeletionPolicy` on the tables and has no retention or backup settings, so nothing is kept. Export anything you need first.

```bash
aws cloudformation delete-stack --stack-name $STACK_NAME --region $AWS_REGION
aws cloudformation wait stack-delete-complete --stack-name $STACK_NAME --region $AWS_REGION
```

Some things sit outside the stack. Delete the Lambda's CloudWatch log group, and the code zip and bucket if you created the bucket only for this:

```bash
aws logs delete-log-group --log-group-name /aws/lambda/gardening-api-handler-$ENV --region $AWS_REGION
aws s3 rm s3://$S3_BUCKET/gardening-agent/ --recursive
aws s3 rb s3://$S3_BUCKET
```

## Out of scope

This backend doesn't include:

- Photo functionality: the S3 photo bucket, `POST /uploads/presign`, the photo endpoints, `POST /agent/analyse-photo`, and `diagnosis_card` content (chat replies return `"diagnosis_card": null`). The chat endpoint accepts `image_refs` and ignores it.
- The nightly EventBridge watering job.
- AI review of care instructions. `review_care_instruction` is a placeholder that only logs.
- A garden-wide chat endpoint (`/agent/chat`). Chat is per action log.
- The retired `/advice` endpoint, the old agent Lambda and the Lambda layer. They are kept in `legacy/` for reference only and aren't deployed.
