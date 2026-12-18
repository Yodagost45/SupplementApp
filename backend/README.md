# rag_backend

Dart backend for the supplement app. It exists so the Anthropic and Voyage API
keys live on a server instead of inside the Flutter bundle, where anyone can
extract them.

```
Flutter app ──HTTPS──► rag_backend ──► Claude (agent loop, structured output)
                            ├────────► Voyage (embeddings)
                            └────────► Chroma (shared corpus)
```

Admins curate one shared corpus of reference documents. Users never see that
corpus directly — they answer a questionnaire, and the backend turns their
answers into supplement recommendations grounded in those documents.

## Status

| Route                   | Tier      | State |
| ----------------------- | --------- | ----- |
| `GET /health`           | public    | done — also reports Chroma |
| `GET /me`               | signed-in | done — returns `{uid, isAdmin}` |
| `POST /recommend`       | signed-in | done — SSE, structured result |
| `POST /ingest`          | **admin** | done — chunk, embed, store |
| `GET /files`            | **admin** | done — the shared corpus |
| `DELETE /files/<id>`    | **admin** | done — removes file and chunks |
| `GET /questionnaires`   | **admin** | done — every questionnaire, by title |
| `POST /questionnaires`  | **admin** | done — create, one atomic commit |
| `GET\|PUT\|DELETE /questionnaires/<id>` | **admin** | done — load, replace, remove |
| `GET /news`             | **admin** | done — every article, drafts too, newest edit first |
| `POST /news`            | **admin** | done — create an article |
| `GET\|PUT\|DELETE /news/<id>` | **admin** | done — load, replace, remove |

## Running it

Chroma first — `/health` reports `degraded` without it and writes return 503:

```bash
chroma run --host 127.0.0.1 --port 8000 --path ./chroma-data
```

Then:

```bash
cp backend/.env.example backend/.env
```

`FIREBASE_PROJECT_ID` decides whose ID tokens are trusted. `VOYAGE_API_KEY` and
`ANTHROPIC_API_KEY` must both be real, and the Anthropic account needs a credit
balance. Who may write to the corpus or generate results is each user's
`account_type` in Firestore (see Authorisation).

```bash
cd backend && dart run bin/server.dart
```

The server refuses to start if configuration is incomplete, printing every
problem at once and exiting 78 (`EX_CONFIG`).

```bash
cd backend && dart test
```

Tests tagged `integration` talk to a real Chroma on `localhost:8000`. Without
one running, use `dart test --exclude-tags integration`.

## Authorisation

Three tiers, and which tier a route lands in is the main security decision in
this codebase:

- **public** — `/health` only.
- **signed-in** — any valid Firebase ID token. `/me` only, which reports the
  caller's `accountType`.
- **subscriber** — `account_type` is `subscriber` or `admin`. Reads the corpus
  indirectly by asking for recommendations (`POST /recommend`); anyone else
  gets 403 `not_subscriber`.
- **admin** — `account_type` is `admin`. Writes the corpus, questionnaires and news articles.

`account_type` lives on `users/{uid}` in Firestore: `basic` (every new
account), `subscriber` or `admin`. A missing document or unknown value is
`basic`. The backend reads it with the **caller's own ID token** through the
Firestore REST API, so no service account is involved, and caches each answer
for 30 seconds. If the lookup fails the request gets 503, never a guess.

The security rules (`firestore.rules`) are what make this safe: a user can
create their own document only as `basic` and can never change
`account_type`. Deploy them before relying on this.

`requireAuth` is applied **once in front of the whole cascade**, not per tier,
so a route added to the wrong tier still cannot end up unauthenticated. Only
`requireAdmin` and `requireSubscriber` are per-tier.

### Making someone an admin or a subscriber

Get the uid from the Firebase console's Authentication tab, then either set
`account_type` on `users/{uid}` by hand in the Firestore console, or run:

```bash
cd backend
dart run tool/set_account_type.dart admin uid-one uid-two
dart run tool/set_account_type.dart subscriber uid-three
# Once, to carry over everyone in the old ADMIN_UIDS setting:
dart run tool/set_account_type.dart admin --from-admin-uids
```

The tool needs `GOOGLE_APPLICATION_CREDENTIALS`, since only a service account
can get past the rules. No restart needed: the change applies within 30
seconds.

Admin status is **not** in the ID token: Firebase custom claims can only be set
through the Firebase Admin SDK, which has no Dart port. That is why the app
asks `/me` rather than reading its own token.

### Checking auth end to end

`/health` needs no token:

```bash
curl -s http://localhost:8080/health
```

Everything else does. Get a token from the running app —
`await FirebaseAuth.instance.currentUser!.getIdToken()` — and:

```bash
curl -s http://localhost:8080/me -H "Authorization: Bearer $ID_TOKEN"
```

`{"uid":"…","isAdmin":true}` means the whole auth path works: signature checked
against Google's live keys, issuer and audience matched to the project, uid
extracted, admin roster consulted. Anything else is a real failure, and the
`code` says which:

| Code | Meaning |
| ---- | ------- |
| `missing_token` | No `Authorization` header |
| `malformed_authorization_header` | Not `Bearer <token>` |
| `malformed_token` | Not a well-formed JWT |
| `invalid_signature` | Not signed by Google, or an unknown key id |
| `token_expired` | Call `getIdToken()` again |
| `invalid_claims` | Valid token, wrong Firebase project |
| `not_admin` | Valid user, not on the admin roster |
| `key_fetch_failed` | Google's key endpoint is unreachable — 503, our fault |

### How token verification works

There is no maintained Firebase Admin SDK for Dart, so `FirebaseTokenVerifier`
does it directly: fetch Google's public keys from the [securetoken JWKS
endpoint][jwks], verify the RS256 signature, then check `iss`, `aud` and `exp`.
The claim checks are not optional — without them a valid ID token *from any
other Firebase project* would authenticate here.

Keys are cached for as long as `Cache-Control: max-age` says (roughly a day),
concurrent requests share a single fetch, and if Google is briefly unreachable
the last known key set is used rather than logging everyone out.

[jwks]: https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com

## The corpus

One shared, admin-curated set of documents. Every signed-in user's
recommendations are grounded in all of it.

```bash
curl -X POST http://localhost:8080/ingest -H "Authorization: Bearer $ID_TOKEN" -F "file=@Magnesium.txt"
curl -s http://localhost:8080/files -H "Authorization: Bearer $ID_TOKEN"
curl -s -X DELETE http://localhost:8080/files/<fileId> -H "Authorization: Bearer $ID_TOKEN"
```

The documents themselves live in [corpus/](corpus/) — see the note there for
how to load them and what makes a document work well.

Only UTF-8 `.txt` and `.md` are accepted; anything else gets a `415` naming
what works. PDF is not implemented — Dart has no lightweight extractor, so it
needs a deliberate decision rather than a quiet dependency.

The pipeline: **extract** ([text_extractor.dart](lib/src/ingest/text_extractor.dart))
→ **chunk** at ~1200 chars with 150 overlap ([chunker.dart](lib/src/ingest/chunker.dart))
→ **embed** with Voyage ([voyage_client.dart](lib/src/embeddings/voyage_client.dart))
→ **store** delete-then-upsert ([chroma_store.dart](lib/src/storage/chroma_store.dart)).

There is no file table. `/files` is rebuilt by folding over the `fileId`,
`fileName`, `fileBytes`, `uploadedBy` and `ingestedAt` metadata written onto
every chunk, so a file exists exactly as long as its chunks do and the two
cannot disagree.

### Things that will bite if changed carelessly

- **Write authorisation is the whole security model.** Reads are unfiltered by
  design — there is one corpus and everyone sees all of it. That means
  `requireAdmin` on `/ingest` and `/files` is the only thing standing between
  an ordinary account and rewriting what every user's recommendations rest on.
  `VectorStore` takes no caller identity precisely so nobody adds a read filter
  and mistakes it for access control. This replaced an earlier per-user model;
  do not reintroduce half of it.
- **`input_type` is not cosmetic.** Voyage embeds documents and queries into
  different regions of the space. Indexing as `query`, or searching as
  `document`, still returns results — just measurably worse ones, with nothing
  in the logs to explain it. `VoyageClient` has no method taking an input type;
  `embedDocuments` and `embedQuery` each hard-code their own.
- **File ids are `sha256(fileName)`.** Re-uploading `Magnesium.txt` replaces
  the previous one rather than forking it. No uid in the hash: the corpus is
  shared, so `Magnesium.txt` is one canonical document whichever admin uploaded
  it. `uploadedBy` is provenance only and never gates a read.
- **Replace means delete-then-upsert.** Upsert alone would leave the surplus
  tail of a previous, longer version in the index, surfacing as text the
  document no longer contains.
- **`/files` cost scales with chunks, not files.** It pages metadata
  `scanPageSize` at a time with `include: [metadatas]` so document text is
  never fetched, capped at `maxScannedChunks`. That cap is a guard, not a
  tuning knob — if a real corpus hits it, the answer is a file table.
- **`EMBEDDING_DIMENSION` is fixed per collection.** Chroma pins
  dimensionality on first write. Changing the dimension or the Voyage model
  means changing `CHROMA_COLLECTION` too.
- **Changing the chunking or the file-id scheme orphans existing data.** Wipe
  the collection and re-ingest rather than leaving two generations side by
  side.

## Questionnaires

The app *reads* `Questionaire/{id}` and the question documents it references
straight from Firestore. Every *write* comes through the admin routes above, so
that only admins can change what users are asked. The backend writes with a
service account (`GOOGLE_APPLICATION_CREDENTIALS`, see `.env.example`). Service
accounts bypass security rules, which is how it writes collections that
[`firestore.rules`](../firestore.rules) makes read-only for the app.

Without the key the routes answer `503 questionnaires_unavailable`, and
everything else works.

Bodies are a [`QuestionnaireDraft`](../rag_contracts/lib/src/questionnaire.dart);
its `problems()` is the validation, shared with the editor screen.

### Things that will bite if changed carelessly (questionnaires)

- **Question documents are never deleted.** `questionaire_results` refers to a
  question by its document id. Removing a question from a questionnaire, or
  deleting the questionnaire, only drops the reference. Deleting the document
  would leave those answers unreadable.
- **A question keeps its `path` across edits** for the same reason. `PUT`
  accepts a path only if the questionnaire already references it. Otherwise
  one edit could overwrite another questionnaire's question.
- **Question writes use an update mask of every known question field.** Fields
  the new type does not use are deleted rather than left stale (a Slider that
  used to be a Radio has no `answer_array`). Fields the editor does not know
  about are left alone.
- **Questions are written to `questionaire_questions`**, where the existing
  ones live. The deployed rules let the app read that collection and no other
  question collection: a question written elsewhere saves fine and then fails
  to load with `permission-denied`.
- **`firestore.rules` mirrors the deployed rules** but nothing here deploys
  it. Change both together (`firebase deploy --only firestore:rules`).

## News articles

Articles live in `news_articles/{id}` with `title`, `css`, `blocks` (a list of
`{tag, class_name?, text?, src?}`), `published`, `created_at` and
`updated_at`. As with questionnaires, the admin routes are the only writer, with
the same service account, and answer `503 news_unavailable` without it.

Bodies are a [`NewsArticleDraft`](../rag_contracts/lib/src/news.dart); its
`problems()` limits tags to a fixed set, class names to plain identifiers and
image sources to `https`, so a saved article never carries a script.

Readers load published articles straight from Firestore.
[`firestore.rules`](../firestore.rules) lets anyone, guests included, read a
document whose `published` is true. A list query must filter on
`published == true` itself, or Firestore refuses the whole query.

## Recommending

`POST /recommend` takes a [`RecommendationRequest`](../rag_contracts/lib/src/recommendation.dart)
and answers with Server-Sent Events, one JSON [`AgentEvent`](../rag_contracts/lib/src/agent.dart)
per `data:` line: `thinking`, `tool_start`, `tool_end`, then one terminal
`recommendations` plus `done`, or a single `error`.

```bash
curl -N -X POST http://localhost:8080/recommend -H "Authorization: Bearer $ID_TOKEN" -H 'content-type: application/json' -d '{"questionnaireId":"q1","answers":[{"question":"How is your sleep?","questionType":"Slider","answer":"2","scaleLow":"Very poor","scaleHigh":"Excellent"}]}'
```

The app reads the questionnaire and its answers from Firestore, posts the
pairs, and renders the structured result. The tool loop runs server-side, so
the model and the retrieval strategy can change without a client release.

### Things that will bite if changed carelessly

- **A slider answer without its scale is meaningless.** "7" for *sleep quality*
  and "7" for *trouble sleeping* point in opposite directions, and a model
  handed a bare number will guess, confidently and invisibly. Answers must
  carry `questionType` and `scaleLow`/`scaleHigh`, and everything reading an
  answer goes through `QuestionAnswer.describeAnswer()` rather than touching
  `answer` directly.
- **The schema enums are derived from the Dart enums**, not typed out
  alongside them. If they drift, the model returns values the parser silently
  downgrades to `low`/`unclear`. There is a test asserting they match.
- **The JSON Schema subset is restricted.** No `minimum`/`maximum`, no string
  lengths, no recursion. Bounded values have to be enums. Structured outputs
  and `strict: true` tool use compose fine — they constrain different things.
- **The request shape is specific to the Claude 4.6+ family.**
  `budget_tokens` is rejected; `thinking: {type: "adaptive"}` is the only
  on-mode, and `display: "summarized"` must be explicit or reasoning streams
  back empty and looks like a stall. `temperature` is not accepted at all.
- **Assistant turns are echoed back verbatim.** Thinking blocks carry a
  signature validated on replay, which is why `StreamedMessage.content` holds
  raw maps rather than parsed objects.
- **Parallel tool results go in one user message.** Splitting them teaches the
  model to stop requesting parallel calls.
- **`stop_reason` is checked before the content is treated as an answer.** A
  refusal arrives as a normal HTTP 200.
- **Errors after the first byte cannot be HTTP statuses.** The 200 and SSE
  headers are already sent, so a mid-stream failure becomes a terminal `error`
  event. Validation therefore runs *before* the stream opens, where a 400 is
  still possible.
- **`server.autoCompress` is off.** gzip buffers chunks, which defeats
  streaming.

### Cost and latency

A five-round run over the four-document corpus measured **~39k input tokens,
~5k output, 302 seconds**. Most of that wall time was Voyage rate limiting, not
model thinking: the free tier without a payment method allows 3 requests and
10k tokens per minute, and every search is one embedding request. Adding a
payment method removes the stall. Failing that, lowering `maxToolIterations`
trades thoroughness for speed.

## Dev harnesses

These drive the real handlers against real services with a synthetic uid, so
they need no Firebase ID token. Auth is the only layer they skip.

```bash
dart run tool/ingest_files.dart               # ingest corpus/, then probe retrieval
dart run tool/files_once.dart              # list the corpus; --delete <id>
dart run tool/recommend_once.dart          # one questionnaire, end to end
```

`ingest_files.dart` paces itself at 21s between files for the Voyage free tier;
`--pace 0` disables that once billing is set up.

## Notes for the next phase

- **Middleware order is load-bearing.** CORS runs outside auth so preflight
  `OPTIONS` — which browsers send without an `Authorization` header — gets a
  204 instead of a 401. Reordering silently breaks Flutter web only.
- **Unknown paths return 401, not 404,** when unauthenticated. `/health` is
  matched first; everything else falls through to the authenticated tiers,
  which check the token before the route.
- **`Request.uid` throws** if read outside an authenticated route, so a handler
  can never silently operate on an empty user id.
- **`cloud_firestore` will not work here** — it is a Flutter plugin, and this
  backend uses no Firestore at all. The app talks to Firestore directly for
  questionnaires and posts the answers here.
- **`notCovered` is `{concern, detail}`, not a flat string.** The model was
  returning paragraphs where a label was wanted, but the paragraphs carried
  real safety reasoning — "the effective dose exceeds the upper limit, see a
  doctor" — so the fix was to split it rather than truncate. The schema subset
  has no `maxLength`, so "a few words" can only be stated in the field's
  description; if concerns start coming back long again, that description is
  the lever. `NotCoveredItem.parse` still accepts a bare string, so a newer app
  does not crash against an older backend.
