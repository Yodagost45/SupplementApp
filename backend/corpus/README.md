# Seed corpus

The reference documents the recommendation engine is grounded in. Every claim
the app makes about a supplement — dose, evidence tier, caution, citation —
comes from one of these files and nowhere else.

They live here rather than in the app because they are backend input, not app
content: the app never reads them. An admin uploads them through
`POST /ingest`, which chunks and embeds them into Chroma.

## Loading them

```bash
cd backend && dart run tool/ingest_files.dart
```

With no arguments it ingests every `.txt`/`.md` in this folder — this README
excluded, since documentation about the corpus is not corpus content. It paces
itself for Voyage's free tier; add `--pace 0` once billing is set up, and
`--clean` to remove the documents again afterwards.

In the app, an admin can upload the same files through **Manage documents**,
which is the path real users of the admin screen take. The tool exists so the
corpus can be rebuilt without signing in.

## Editing them

Re-ingesting a file **replaces** it: file ids are `sha256(fileName)`, so an
edited `Magnesium.txt` overwrites the previous version rather than competing
with it in search results. Renaming a file, though, creates a second document —
delete the old one through `DELETE /files/<fileId>` or the admin screen.

## What makes a good document here

The four originals share a structure the model reads well, and it is worth
keeping:

- Stated evidence tiers per *outcome*, not per supplement — a supplement can be
  Tier 1 for one use and Tier 3 for another, and the recommendation quotes the
  tier matching the user's concern.
- Doses written with units and ranges intact, including upper limits.
- Explicit contraindications, interactions, and pregnancy/breastfeeding notes.
- Named flags that map to questionnaire answers ("low sun exposure", "high
  exercise load"), which is what lets an answer connect to a document.

Only UTF-8 `.txt` and `.md` are accepted. PDF is not supported.
