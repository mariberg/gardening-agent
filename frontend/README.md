# garden_app

A Flutter gardening app with AWS Cognito authentication.

## Setup

1. Copy `.env.example` to `.env` and fill in your Cognito values:

```sh
cp .env.example .env
```

```
COGNITO_POOL_ID=us-east-1_XXXXXXXXX
COGNITO_CLIENT_ID=XXXXXXXXXXXXXXXXXXXXXXXXXX
```

Find these in the AWS Console under **Cognito → User Pools → your pool**.

## Running

Always pass the env file so Cognito credentials are injected at build time:

```sh
flutter run --dart-define-from-file=.env
```

## Building

```sh
flutter build apk --dart-define-from-file=.env
flutter build ios --dart-define-from-file=.env
```

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
