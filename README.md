# SupplementApp

A Flutter app that asks users a questionnaire and turns their answers into
supplement recommendations grounded in an admin-curated set of reference
documents. [FEATURES.md](FEATURES.md) lists everything the app can do.

```
Flutter app ──► Firebase Auth + Firestore (sign-in, questionnaires, answers)
     │
     └──HTTPS──► backend/ (Dart) ──► Claude    (recommendations)
                                ├──► Voyage    (embeddings)
                                └──► Chroma    (document store)
```

| Folder           | What it is |
| ---------------- | ---------- |
| `lib/`, `test/`  | The Flutter app and its widget tests |
| `backend/`       | The Dart server that holds the API keys. Its [README](backend/README.md) covers routes, auth and design notes in depth |
| `backend/corpus/`| The reference documents recommendations are based on |
| `rag_contracts/` | Request and response types shared by the app and the backend |

## Prerequisites

- **Flutter** with Dart SDK 3.10 or newer (`flutter --version`). The backend
  uses the Dart that ships with Flutter.
- **Chroma**, the vector database: `pip install chromadb` gives you the
  `chroma` command.
- **API keys** for [Anthropic](https://console.anthropic.com) (with a credit
  balance) and [Voyage AI](https://www.voyageai.com).
- Optional: a Firebase **service-account key** if you want admins to edit
  questionnaires from the app.

Fetch dependencies for all three packages once:

```bash
flutter pub get
(cd backend && dart pub get)
(cd rag_contracts && dart pub get)
```

## Running the tests

Each package has its own suite. None of them needs API keys.

```bash
# Flutter app
flutter test

# Shared contracts
cd rag_contracts && dart test

# Backend, without a running Chroma
cd backend && dart test --exclude-tags integration
```

The backend's `integration`-tagged tests talk to a real Chroma on
`localhost:8000`. To include them, start Chroma (below) and run
`cd backend && dart test`.

Static analysis: `flutter analyze` at the root, `dart analyze` in `backend/`
and `rag_contracts/`.

## Launching locally

You need three things running: Chroma, the backend, and the app.

### 1. Start Chroma

From the repository root, in its own terminal:

```bash
chroma run --host 127.0.0.1 --port 8000 --path ./chroma-data
```

`chroma-data/` is git-ignored.

### 2. Configure and start the backend

```bash
cp backend/.env.example backend/.env
```

Edit `backend/.env`:

| Key | Set it to |
| --- | --------- |
| `ANTHROPIC_API_KEY` | Your real Anthropic key |
| `VOYAGE_API_KEY` | Your real Voyage key |
| `GOOGLE_APPLICATION_CREDENTIALS` | Optional. Absolute path to a service-account key **outside** this repo. Without it the questionnaire editor answers 503 and everything else works |

The other values work as they are for local development. Then, in its own
terminal:

```bash
cd backend && dart run bin/server.dart
```

The server listens on port 8080. If configuration is incomplete it lists every
problem and exits. Check it with:

```bash
curl -s http://localhost:8080/health
```

`"status":"ok"` means Chroma is reachable too; `degraded` means it is not.

### Accounts: basic, subscriber, admin

Each user's `account_type` lives on `users/{uid}` in Firestore. New accounts
are `basic`. Subscribers can generate results and see calendar stats; admins
can also manage documents and questionnaires. Deploy the security rules once,
since they stop users from changing their own type:

```bash
firebase deploy --only firestore:rules
```

To make yourself an admin, set `account_type` to `admin` on your `users/{uid}`
document in the Firestore console, or see
[the backend README](backend/README.md#making-someone-an-admin-or-a-subscriber).

### 3. Load the reference documents (first run only)

```bash
cd backend && dart run tool/ingest_files.dart
```

This uploads everything in `backend/corpus/`. It waits about 21 seconds
between files to stay inside Voyage's free tier; add `--pace 0` once billing
is set up. Admins can also upload files from the app under **Manage documents**.

### 4. Run the app

```bash
flutter run -d chrome     # web
flutter run -d macos      # macOS
flutter run               # pick a connected device or emulator
```

The app calls the backend at `http://localhost:8080` by default. Point it
elsewhere at build time:

```bash
flutter run --dart-define=API_BASE_URL=https://your-backend.example.com
```

Sign in with Google or email, answer a questionnaire, and the app streams back
its recommendations.

### Platform notes

- **Web** is the simplest target for local work. `ALLOWED_ORIGINS` in the
  example `.env` already accepts any `localhost` port, which `flutter run -d
  chrome` needs.
- **Android emulator**: `localhost` is the emulator itself. Use
  `--dart-define=API_BASE_URL=http://10.0.2.2:8080`. Android also blocks plain
  `http://` by default, so either serve the backend over HTTPS or allow
  cleartext traffic in a debug-only network security config.
- **iOS** needs `ios/Runner/GoogleService-Info.plist`, which is not in the
  repo. Generate it with `flutterfire configure` or download it from the
  Firebase console. A physical device cannot reach your machine's `localhost`;
  use your machine's LAN address or a deployed backend.
- **macOS** sandboxed apps need the `com.apple.security.network.client`
  entitlement to make outgoing requests. The entitlement files currently only
  grant `network.server`, so add `network.client` to
  `macos/Runner/DebugProfile.entitlements` and `Release.entitlements` if
  requests to Firebase or the backend fail.

## Firestore rules

`firestore.rules` mirrors the rules deployed to the Firebase project. Nothing
deploys it automatically; after changing it run:

```bash
firebase deploy --only firestore:rules
```
