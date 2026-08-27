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
      fileId: 'file-a',
      fileName: 'magnesium.md',
      fileBytes: 2048,
      uploadedBy: 'admin-a',
      chunks: [chunk(0, 'Magnesium glycinate'), chunk(1, 'Magnesium citrate')],
      embeddings: [
        [1.0, 0.0, 0.0],
        [0.9, 0.1, 0.0],
      ],
      ingestedAt: DateTime.utc(2026, 8, 26),
    );
    await store.replaceFile(
      fileId: 'file-b',
      fileName: 'zinc.md',
      fileBytes: 512,
      uploadedBy: 'admin-b',
      chunks: [chunk(0, 'Zinc picolinate')],
      embeddings: [
        [0.0, 1.0, 0.0],
      ],
      ingestedAt: DateTime.utc(2026, 8, 25),
    );
  }

  // Each test seeds from scratch; replaceFile is idempotent per file id.
  setUp(seed);

  test('ping succeeds against a live server', () async {
    await store.ping();
  });

  test('round-trips chunks and their metadata', () async {
    final hits = await store.search(embedding: [1.0, 0.0, 0.0], nResults: 2);

    expect(hits.first.text, 'Magnesium glycinate');
    expect(hits.first.fileName, 'magnesium.md');
    expect(hits.first.fileId, 'file-a');
    expect(hits.first.chunkIndex, 0);
    expect(hits.first.distance, isNotNull);
    expect(hits.first.distance!, lessThanOrEqualTo(hits.last.distance!));
  });

  test('a search spans the whole corpus, whoever uploaded what', () async {
    // Documents are curated, not owned: every signed-in user reaches all of
    // them, which is the point of the shared-corpus model.
    final hits = await store.search(embedding: [0.6, 0.6, 0.0], nResults: 50);

    expect(hits.map((h) => h.fileId).toSet(), {'file-a', 'file-b'});
  });

  test('narrows to the requested fileIds', () async {
    final hits = await store.search(
      embedding: [1.0, 0.0, 0.0],
      nResults: 50,
      fileIds: ['file-b'],
    );

    expect(hits, hasLength(1));
    expect(hits.single.fileId, 'file-b');
  });

  test('re-ingesting a shorter document leaves no stale chunks behind', () async {
    // file-a was seeded with two chunks; rewrite it with one.
    await store.replaceFile(
      fileId: 'file-a',
      fileName: 'magnesium.md',
      fileBytes: 1024,
      uploadedBy: 'admin-a',
      chunks: [chunk(0, 'Only magnesium threonate now')],
      embeddings: [
        [1.0, 0.0, 0.0],
      ],
      ingestedAt: DateTime.utc(2026, 8, 27),
    );

    final hits = await store.search(
      embedding: [1.0, 0.0, 0.0],
      nResults: 50,
      fileIds: ['file-a'],
    );

    expect(hits, hasLength(1));
    expect(hits.single.text, 'Only magnesium threonate now');
  });

  test('rebuilds the file list from chunk metadata', () async {
    final files = await store.listFiles();
    final magnesium = files.firstWhere((f) => f.fileId == 'file-a');

    expect(files, hasLength(2));
    expect(magnesium.fileName, 'magnesium.md');
    expect(magnesium.bytes, 2048);
    expect(magnesium.chunkCount, 2);
    expect(magnesium.uploadedBy, 'admin-a');
    expect(magnesium.status, FileStatus.ready);
    expect(magnesium.createdAt, DateTime.utc(2026, 8, 26));
  });

  test('lists newest first', () async {
    expect([for (final f in await store.listFiles()) f.fileName], ['magnesium.md', 'zinc.md']);
  });

  test('findFile returns null for an id the corpus does not have', () async {
    expect((await store.findFile('file-a'))?.chunkCount, 2);
    expect(await store.findFile('nope'), isNull);
  });

  test('deleteFile removes only that document', () async {
    await store.deleteFile('file-a');

    expect(await store.findFile('file-a'), isNull);
    expect([for (final f in await store.listFiles()) f.fileId], ['file-b']);
    expect(
      await store.search(embedding: [1.0, 0.0, 0.0], nResults: 50, fileIds: ['file-a']),
      isEmpty,
    );
  });
}
