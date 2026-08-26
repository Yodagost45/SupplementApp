@Tags(['integration'])
library;

import 'package:chromadb/chromadb.dart';
import 'package:http/http.dart' as http;
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

/// Exercises the real Chroma wire protocol against a running server.
///
/// Needs Chroma on localhost:8000:
///
///     chroma run --host 127.0.0.1 --port 8000 --path ./chroma-data
///
/// Run without it via `dart test --exclude-tags integration`.
void main() {
  final baseUrl = Uri.parse('http://localhost:8000');

  // A per-run collection keeps repeated runs from seeing each other's data.
  final collectionName = 'test_${DateTime.now().microsecondsSinceEpoch}';
  final store = ChromaStore(baseUrl: baseUrl, collectionName: collectionName);

  setUpAll(() async {
    try {
      final response = await http
          .get(baseUrl.resolve('/api/v2/heartbeat'))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) {
        fail('Chroma at $baseUrl returned HTTP ${response.statusCode}.');
      }
    } catch (e) {
      fail(
        'No Chroma server on $baseUrl ($e).\n'
        'Start one with: chroma run --host 127.0.0.1 --port 8000 --path ./chroma-data\n'
        'Or skip these with: dart test --exclude-tags integration',
      );
    }
  });

  tearDownAll(() async {
    try {
      await ChromaClient(config: ChromaConfig(baseUrl: baseUrl.toString()))
          .deleteCollection(name: collectionName);
    } catch (_) {
      // Best effort — a leftover test collection is harmless.
    }
  });

  Chunk chunk(int index, String text) =>
      Chunk(text: text, index: index, startChar: index * 100, endChar: index * 100 + text.length);

  Future<void> seed() async {
    await store.replaceFile(
      userId: 'alice',
      fileId: 'file-a',
      fileName: 'magnesium.md',
      fileBytes: 2048,
      chunks: [chunk(0, 'Magnesium glycinate'), chunk(1, 'Magnesium citrate')],
      embeddings: [
        [1.0, 0.0, 0.0],
        [0.9, 0.1, 0.0],
      ],
      ingestedAt: DateTime.utc(2026, 8, 26),
    );
    await store.replaceFile(
      userId: 'bob',
      fileId: 'file-b',
      fileName: 'secret.md',
      fileBytes: 512,
      chunks: [chunk(0, "Bob's private note")],
      embeddings: [
        [1.0, 0.0, 0.0],
      ],
      ingestedAt: DateTime.utc(2026, 8, 26),
    );
  }

  // Each test seeds from scratch; replaceFile is idempotent per file id.
  setUp(seed);

  test('ping succeeds against a live server', () async {
    await store.ping();
  });

  test('round-trips chunks and their metadata', () async {
    final hits = await store.search(userId: 'alice', embedding: [1.0, 0.0, 0.0]);

    expect(hits, hasLength(2));
    expect(hits.first.text, 'Magnesium glycinate');
    expect(hits.first.fileName, 'magnesium.md');
    expect(hits.first.fileId, 'file-a');
    expect(hits.first.chunkIndex, 0);
    expect(hits.first.distance, isNotNull);
    expect(hits.first.distance!, lessThanOrEqualTo(hits.last.distance!));
  });

  test("a search never returns another user's chunks", () async {
    // Bob's chunk carries an embedding identical to Alice's nearest, so only
    // the metadata filter can keep it out of her results. If tenant isolation
    // ever regresses, this is the test that catches it.
    final hits = await store.search(userId: 'alice', embedding: [1.0, 0.0, 0.0], nResults: 50);

    expect(hits, isNotEmpty);
    expect(hits.map((h) => h.fileId), everyElement('file-a'));
    expect(hits.map((h) => h.text), isNot(contains("Bob's private note")));
  });

  test('narrows to the requested fileIds', () async {
    await store.replaceFile(
      userId: 'alice',
      fileId: 'file-c',
      fileName: 'zinc.md',
      fileBytes: 256,
      chunks: [chunk(0, 'Zinc picolinate')],
      embeddings: [
        [1.0, 0.0, 0.0],
      ],
      ingestedAt: DateTime.utc(2026, 8, 26),
    );

    final hits = await store.search(
      userId: 'alice',
      embedding: [1.0, 0.0, 0.0],
      nResults: 50,
      fileIds: ['file-c'],
    );

    expect(hits, hasLength(1));
    expect(hits.single.fileId, 'file-c');

    await store.deleteFile(userId: 'alice', fileId: 'file-c');
  });

  test('re-ingesting a shorter document leaves no stale chunks behind', () async {
    // file-a was seeded with two chunks; rewrite it with one.
    await store.replaceFile(
      userId: 'alice',
      fileId: 'file-a',
      fileName: 'magnesium.md',
      fileBytes: 1024,
      chunks: [chunk(0, 'Only magnesium threonate now')],
      embeddings: [
        [1.0, 0.0, 0.0],
      ],
      ingestedAt: DateTime.utc(2026, 8, 27),
    );

    final hits = await store.search(userId: 'alice', embedding: [1.0, 0.0, 0.0], nResults: 50);

    expect(hits, hasLength(1));
    expect(hits.single.text, 'Only magnesium threonate now');
  });

  test('rebuilds the file list from chunk metadata', () async {
    final files = await store.listFiles('alice');

    expect(files, hasLength(1));
    expect(files.single.fileId, 'file-a');
    expect(files.single.fileName, 'magnesium.md');
    expect(files.single.bytes, 2048);
    expect(files.single.chunkCount, 2);
    expect(files.single.status, FileStatus.ready);
    expect(files.single.createdAt, DateTime.utc(2026, 8, 26));
  });

  test('the file list is scoped to its owner', () async {
    expect([for (final f in await store.listFiles('bob')) f.fileName], ['secret.md']);
    expect(await store.listFiles('nobody'), isEmpty);
  });

  test('lists newest first', () async {
    await store.replaceFile(
      userId: 'alice',
      fileId: 'file-new',
      fileName: 'newer.md',
      fileBytes: 10,
      chunks: [chunk(0, 'Newer note')],
      embeddings: [
        [0.5, 0.5, 0.0],
      ],
      ingestedAt: DateTime.utc(2026, 9, 1),
    );

    expect([for (final f in await store.listFiles('alice')) f.fileName],
        ['newer.md', 'magnesium.md']);

    await store.deleteFile(userId: 'alice', fileId: 'file-new');
  });

  test('findFile returns null across users', () async {
    expect((await store.findFile(userId: 'alice', fileId: 'file-a'))?.chunkCount, 2);
    // Bob's file exists, but not for Alice.
    expect(await store.findFile(userId: 'alice', fileId: 'file-b'), isNull);
    expect(await store.findFile(userId: 'alice', fileId: 'nope'), isNull);
  });

  test('a deleted file disappears from the listing', () async {
    await store.deleteFile(userId: 'alice', fileId: 'file-a');

    expect(await store.listFiles('alice'), isEmpty);
    expect(await store.findFile(userId: 'alice', fileId: 'file-a'), isNull);
  });

  test('deleteFile removes only that file', () async {
    await store.deleteFile(userId: 'alice', fileId: 'file-a');

    expect(await store.search(userId: 'alice', embedding: [1.0, 0.0, 0.0]), isEmpty);
    expect(await store.search(userId: 'bob', embedding: [1.0, 0.0, 0.0]), hasLength(1));
  });
}
