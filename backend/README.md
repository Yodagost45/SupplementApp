# rag_backend

Dart backend for the supplement app's RAG features. It exists so the Anthropic
and Voyage API keys live on a server instead of inside the Flutter bundle,
where anyone can extract them.

```
Flutter app ──HTTPS──► rag_backend ──► Claude (agent loop)
                            ├────────► Voyage (embeddings)
                            └────────► Chroma (vectors)
```

## Status

| Route                   | Phase | State |
| ----------------------- | ----- | ----- |
| `GET /health`           | 1     | done — public, also reports Chroma |
| `POST /ingest`          | 2     | done — chunk, embed, store |
| `POST /chat`            | 3     | done — SSE, Claude + search tool |
| `GET /files`            | 4     | done — derived from chunk metadata |
| `DELETE /files/<id>`    | 4     | done — removes file and chunks |

## Running it

Chroma first — `/health` reports `degraded` without it and `/ingest` returns
503:

```bash
chroma run --host 127.0.0.1 --port 8000 --path ./chroma-data
```

Then:

```bash
cp backend/.env.example backend/.env
```

`FIREBASE_PROJECT_ID` must be real, since it decides whose ID tokens are
trusted, and `VOYAGE_API_KEY` must be real for `/ingest` to work. A placeholder
`ANTHROPIC_API_KEY` must be real — and its account needs a credit balance —
for `/chat`.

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

## Checking auth end to end

`/health` needs no token:

```bash
curl -s http://localhost:8080/health
```

Everything else does. Get a real token from the running Flutter app —
`await FirebaseAuth.instance.currentUser!.getIdToken()` — and:

```bash
curl -s http://localhost:8080/files -H "Authorization: Bearer $ID_TOKEN"
```

A `501 not_implemented` whose message reads `Authenticated as <your-uid>` means
the whole auth path works: signature checked against Google's live keys, issuer
and audience matched to the project, uid extracted. Anything else is a real
failure, and the `code` says which:

| Code | Meaning |
| ---- | ------- |
| `missing_token` | No `Authorization` header |
| `malformed_authorization_header` | Not `Bearer <token>` |
| `malformed_token` | Not a well-formed JWT |
| `invalid_signature` | Not signed by Google, or an unknown key id |
| `token_expired` | Call `getIdToken()` again |
| `invalid_claims` | Valid token, wrong Firebase project |
| `key_fetch_failed` | Google's key endpoint is unreachable — 503, our fault |

## How auth works

There is no maintained Firebase Admin SDK for Dart, so
`FirebaseTokenVerifier` does it directly: fetch Google's public keys from the
[securetoken JWKS endpoint][jwks], verify the RS256 signature, then check
`iss`, `aud` and `exp`. The claim checks are not optional — without them a
valid ID token *from any other Firebase project* would authenticate here.

Keys are cached for as long as `Cache-Control: max-age` says (roughly a day),
concurrent requests share a single fetch, and if Google is briefly unreachable
the last known key set is used rather than logging everyone out.

[jwks]: https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com

## Ingesting a document

```bash
curl -X POST http://localhost:8080/ingest -H "Authorization: Bearer $ID_TOKEN" -F "file=@notes.md"
```

`{"fileId":"…","status":"ready","chunkCount":7}` means the document is
searchable. Only UTF-8 `.txt` and `.md` are accepted; anything else gets a
`415` naming what works. PDF is not implemented — Dart has no lightweight
extractor, so it needs a deliberate decision rather than a quiet dependency.

The pipeline, in order:

1. **Extract** — decode UTF-8, strip a BOM, normalise CRLF ([text_extractor.dart](lib/src/ingest/text_extractor.dart))
2. **Chunk** — ~1200 chars with 150 overlap, splitting on paragraph → line →
   sentence → word ([chunker.dart](lib/src/ingest/chunker.dart))
3. **Embed** — Voyage `voyage-4`, batched ([voyage_client.dart](lib/src/embeddings/voyage_client.dart))
4. **Store** — delete-then-upsert into Chroma ([chroma_store.dart](lib/src/storage/chroma_store.dart))

### Things that will bite if changed carelessly

- **`input_type` is not cosmetic.** Voyage embeds documents and queries into
  different regions of the space. Indexing as `query`, or searching as
  `document`, still returns results — just measurably worse ones, with nothing
  in the logs to explain it. `VoyageClient` has no method that takes an input
  type; `embedDocuments` and `embedQuery` each hard-code their own so the two
  cannot be mismatched.
- **Tenant isolation is one metadata filter.** Chroma has no row-level
  security. `VectorStore` therefore accepts a `userId` on every method and a
  `where` clause on none — the filter is built inside the implementation where
  a caller cannot omit it. There is an integration test that stores two users'
  chunks with *identical* embeddings and asserts the search still separates
  them; if isolation regresses, that is what fails.
- **File ids are `sha256(uid + fileName)`, not random.** Re-uploading
  `notes.md` replaces the previous `notes.md` instead of competing with it in
  search results. Making these random reintroduces duplicates.
- **Replace means delete-then-upsert.** Upsert alone would leave the surplus
  tail of a previous, longer version in the index, where it keeps surfacing as
  text the document no longer contains.
- **`EMBEDDING_DIMENSION` is fixed per collection.** Chroma pins
  dimensionality on a collection's first write. Changing the dimension or the
  Voyage model means changing `CHROMA_COLLECTION` too.

## Chatting

`POST /chat` takes a `ChatRequest` and answers with Server-Sent Events, one
JSON [`ChatEvent`](../rag_contracts/lib/src/chat.dart) per `data:` line:
`token`, `thinking`, `tool_start`, `tool_end`, and exactly one terminal `done`
or `error`.

```bash
curl -N -X POST http://localhost:8080/chat -H "Authorization: Bearer $ID_TOKEN" -H 'content-type: application/json' -d '{"messages":[{"role":"user","content":"How much creatine should I take?"}]}'
```

The tool loop runs server-side: Claude asks for `search_documents`, the backend
embeds the query, searches Chroma, feeds the excerpts back, and repeats until
Claude answers or hits `maxToolIterations`. The app sends flat text and never
sees an Anthropic content block, so the model and the retrieval strategy can
change without a client release.

### Things that will bite if changed carelessly

- **The request shape is specific to the Claude 4.6+ family.** `budget_tokens`
  is rejected outright; `thinking: {type: "adaptive"}` is the only on-mode, and
  `display: "summarized"` must be explicit or reasoning streams back empty and
  looks like a long stall. `temperature` is not accepted at all. Changing
  `ANTHROPIC_MODEL` to an older model means revisiting all of this.
- **Assistant turns must be echoed back verbatim.** Thinking blocks carry a
  signature that is validated on replay, which is why `StreamedMessage.content`
  holds raw maps rather than parsed objects — a typed model that quietly
  dropped an unrecognised field would break the next turn.
- **Parallel tool results go in one user message.** Splitting them across
  several teaches the model to stop requesting parallel calls at all.
- **`stop_reason` is checked before the content is treated as an answer.** A
  refusal arrives as a normal HTTP 200 with an empty-looking body.
- **Errors after the first byte cannot be HTTP statuses.** The 200 and the SSE
  headers are already sent, so anything that fails mid-stream becomes a
  terminal `error` event instead. Validation therefore happens *before* the
  stream opens, where it can still be a 400.
- **`server.autoCompress` is off.** gzip buffers chunks, which defeats
  streaming.

## Listing and deleting files

```bash
curl -s http://localhost:8080/files -H "Authorization: Bearer $ID_TOKEN"
curl -s -X DELETE http://localhost:8080/files/<fileId> -H "Authorization: Bearer $ID_TOKEN"
```

**There is no file table.** `/files` is reconstructed by folding over the
`userId`, `fileId`, `fileName`, `fileBytes` and `ingestedAt` metadata that
`/ingest` writes onto every chunk. The original plan put this in Firestore;
that needed a service-account key, and the only thing it bought was a
`status: failed` row for a failed ingest — which cannot happen, because ingest
is synchronous and a failure returns an HTTP error having written nothing.
Deriving from Chroma removes a credential and makes the two impossible to
disagree: a file exists exactly as long as its chunks do.

### Things that will bite if changed carelessly

- **The cost of `/files` scales with chunks, not files.** It pages through
  chunk metadata (`scanPageSize` at a time, `include: [metadatas]` so document
  text is never fetched) up to `maxScannedChunks`. That ceiling is a guard, not
  a tuning knob — if a real account hits it, the answer is a file table, not a
  bigger number.
- **`DELETE` looks before it deletes** so a wrong id is a 404 rather than a
  silent success. A file belonging to someone else is reported as not found,
  which is both true from the caller's side and the right amount to reveal.
  There is a test asserting the cross-tenant case does not delete anything —
  a 404 that still deleted would be the real bug.
- **`fileBytes` is repeated on every chunk.** Chroma metadata is flat
  key-value with nowhere per-file to put it. Chunks written before this field
  existed list as `0 B` until the file is re-ingested.

## Notes for the next phase

- **Middleware order is load-bearing.** CORS runs outside auth so preflight
  `OPTIONS` — which browsers send without an `Authorization` header — gets a
  204 instead of a 401. Reordering these silently breaks Flutter web only.
- **Unknown paths return 401, not 404,** when unauthenticated. `/health` is
  matched first; everything else falls through to the authenticated router,
  which checks the token before it checks the route.
- **`Request.uid` throws** if read outside an authenticated route, so a handler
  can never silently operate on an empty user id.
- **`cloud_firestore` will not work here** — it is a Flutter plugin. Server-side
  Firestore access needs `googleapis_auth` plus the Firestore REST API and a
  service account.
- **Firestore is not used by the backend at all.** Phase 4 settled this by
  deriving `/files` from Chroma metadata, so the server needs no service
  account and no Google credentials beyond the public keys it fetches to
  verify ID tokens. The app still uses Firestore directly for questionnaires;
  that is unaffected.
