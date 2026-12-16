import 'dart:convert';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// An in-memory [VectorStore] that models the real ownership rules: a file is
/// only visible to the uid that wrote it.
class MemoryStore implements VectorStore {
  final List<FileSummary> corpus = [];
  final List<String> deleted = [];

  void seed(List<FileSummary> files) => corpus
    ..clear()
    ..addAll(files);

  @override
  Future<List<FileSummary>> listFiles() async {
    final files = [...corpus];
    files.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return files;
  }

  @override
  Future<FileSummary?> findFile(String fileId) async {
    for (final file in corpus) {
      if (file.fileId == fileId) return file;
    }
    return null;
  }

  @override
  Future<void> deleteFile(String fileId) async {
    deleted.add(fileId);
    corpus.removeWhere((f) => f.fileId == fileId);
  }

  @override
  Future<void> replaceFile({
    required String fileId,
    required String fileName,
    required int fileBytes,
    required String uploadedBy,
    required List<Chunk> chunks,
    required List<List<double>> embeddings,
    required DateTime ingestedAt,
  }) async {}

  @override
  Future<List<RetrievedChunk>> search({
    required List<double> embedding,
    int nResults = 8,
    List<String>? fileIds,
  }) async =>
      const [];

  @override
  Future<void> ping() async {}
}

FileSummary summary(String id, String name, {required DateTime at, int chunks = 3}) =>
    FileSummary(
      fileId: id,
      fileName: name,
      bytes: 1024,
      chunkCount: chunks,
      status: FileStatus.ready,
      createdAt: at,
    );

Request req(String method, String path, {String uid = 'user-1'}) => Request(
      method,
      Uri.parse('http://localhost$path'),
      context: {'uid': uid},
    );

Future<Map<String, dynamic>> bodyOf(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

void main() {
  late MemoryStore store;

  setUp(() {
    store = MemoryStore()
      ..seed([
        summary('f1', 'Magnesium.txt', at: DateTime.utc(2026, 8, 20), chunks: 11),
        summary('f2', 'Vitamin D.txt', at: DateTime.utc(2026, 8, 26), chunks: 15),
      ]);
  });

  group('GET /files', () {
    test('returns the corpus, newest first', () async {
      final response = await listFilesHandler(store: store)(req('GET', '/files'));
      final parsed = FileListResponse.fromJson(await bodyOf(response));

      expect(response.statusCode, 200);
      expect([for (final f in parsed.files) f.fileName], ['Vitamin D.txt', 'Magnesium.txt']);
      expect(parsed.files.first.chunkCount, 15);
      expect(parsed.files.first.status, FileStatus.ready);
    });

    test('every admin sees the same corpus', () async {
      // Documents are curated, not owned: the caller does not narrow the list.
      final a = FileListResponse.fromJson(
        await bodyOf(await listFilesHandler(store: store)(req('GET', '/files', uid: 'admin-a'))),
      );
      final b = FileListResponse.fromJson(
        await bodyOf(await listFilesHandler(store: store)(req('GET', '/files', uid: 'admin-b'))),
      );

      expect([for (final f in a.files) f.fileId], [for (final f in b.files) f.fileId]);
    });

    test('an empty corpus is a list, not an error', () async {
      store.seed([]);
      final response = await listFilesHandler(store: store)(req('GET', '/files'));

      expect(response.statusCode, 200);
      expect(FileListResponse.fromJson(await bodyOf(response)).files, isEmpty);
    });

    test('round-trips through the wire contract', () async {
      final response = await listFilesHandler(store: store)(req('GET', '/files'));
      final json = await bodyOf(response);

      final parsed =
          FileListResponse.fromJson(jsonDecode(jsonEncode(json)) as Map<String, dynamic>);
      expect(parsed.files.first.createdAt, DateTime.utc(2026, 8, 26));
      expect(parsed.files.first.bytes, 1024);
    });
  });

  group('DELETE /files/<fileId>', () {
    test('deletes a document and reports what went', () async {
      final response = await deleteFileHandler(store: store)(req('DELETE', '/files/f1'), 'f1');
      final body = await bodyOf(response);

      expect(response.statusCode, 200);
      expect(body['fileName'], 'Magnesium.txt');
      expect(body['deletedChunks'], 11);
      expect(store.deleted, ['f1']);
      expect(await store.listFiles(), hasLength(1));
    });

    test('404s for an unknown id, and deletes nothing', () async {
      await expectLater(
        deleteFileHandler(store: store)(req('DELETE', '/files/nope'), 'nope'),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'file_not_found')
            .having((e) => e.status, 'status', 404)),
      );
      expect(store.deleted, isEmpty);
      expect(await store.listFiles(), hasLength(2));
    });

    test('rejects a blank id', () async {
      await expectLater(
        deleteFileHandler(store: store)(req('DELETE', '/files/%20'), '  '),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'invalid_file_id')),
      );
    });
  });
}
