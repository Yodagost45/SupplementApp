import 'dart:convert';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// An in-memory [VectorStore] that models the real ownership rules: a file is
/// only visible to the uid that wrote it.
class MemoryStore implements VectorStore {
  final Map<String, List<FileSummary>> byUser = {};
  final List<String> deleted = [];

  void seed(String userId, List<FileSummary> files) => byUser[userId] = files;

  @override
  Future<List<FileSummary>> listFiles(String userId) async {
    final files = [...?byUser[userId]];
    files.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return files;
  }

  @override
  Future<FileSummary?> findFile({required String userId, required String fileId}) async {
    for (final file in byUser[userId] ?? const <FileSummary>[]) {
      if (file.fileId == fileId) return file;
    }
    return null;
  }

  @override
  Future<void> deleteFile({required String userId, required String fileId}) async {
    deleted.add('$userId/$fileId');
    byUser[userId]?.removeWhere((f) => f.fileId == fileId);
  }

  @override
  Future<void> replaceFile({
    required String userId,
    required String fileId,
    required String fileName,
    required int fileBytes,
    required List<Chunk> chunks,
    required List<List<double>> embeddings,
    required DateTime ingestedAt,
  }) async {}

  @override
  Future<List<RetrievedChunk>> search({
    required String userId,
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
      ..seed('user-1', [
        summary('f1', 'Magnesium.txt', at: DateTime.utc(2026, 8, 20), chunks: 11),
        summary('f2', 'Vitamin D.txt', at: DateTime.utc(2026, 8, 26), chunks: 15),
      ])
      ..seed('user-2', [
        summary('f9', 'Private.txt', at: DateTime.utc(2026, 8, 25)),
      ]);
  });

  group('GET /files', () {
    test('returns the caller\'s files, newest first', () async {
      final response = await listFilesHandler(store: store)(req('GET', '/files'));
      final parsed = FileListResponse.fromJson(await bodyOf(response));

      expect(response.statusCode, 200);
      expect([for (final f in parsed.files) f.fileName], ['Vitamin D.txt', 'Magnesium.txt']);
      expect(parsed.files.first.chunkCount, 15);
      expect(parsed.files.first.status, FileStatus.ready);
    });

    test('never returns another user\'s files', () async {
      final response = await listFilesHandler(store: store)(req('GET', '/files', uid: 'user-2'));
      final parsed = FileListResponse.fromJson(await bodyOf(response));

      expect([for (final f in parsed.files) f.fileName], ['Private.txt']);
    });

    test('returns an empty list, not an error, for a user with nothing', () async {
      final response = await listFilesHandler(store: store)(req('GET', '/files', uid: 'newbie'));
      final parsed = FileListResponse.fromJson(await bodyOf(response));

      expect(response.statusCode, 200);
      expect(parsed.files, isEmpty);
    });

    test('round-trips through the wire contract', () async {
      final response = await listFilesHandler(store: store)(req('GET', '/files'));
      final json = await bodyOf(response);

      // What the Flutter client will actually parse.
      final parsed = FileListResponse.fromJson(jsonDecode(jsonEncode(json)) as Map<String, dynamic>);
      expect(parsed.files.first.createdAt, DateTime.utc(2026, 8, 26));
      expect(parsed.files.first.bytes, 1024);
    });
  });

  group('DELETE /files/<fileId>', () {
    test('deletes a file the caller owns and reports what went', () async {
      final response = await deleteFileHandler(store: store)(req('DELETE', '/files/f1'), 'f1');
      final body = await bodyOf(response);

      expect(response.statusCode, 200);
      expect(body['fileName'], 'Magnesium.txt');
      expect(body['deletedChunks'], 11);
      expect(store.deleted, ['user-1/f1']);
      expect(await store.listFiles('user-1'), hasLength(1));
    });

    test('404s for an unknown id', () async {
      await expectLater(
        deleteFileHandler(store: store)(req('DELETE', '/files/nope'), 'nope'),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'file_not_found')
            .having((e) => e.status, 'status', 404)),
      );
      expect(store.deleted, isEmpty);
    });

    test('another user\'s file reads as not found, and is not deleted', () async {
      // The important half is the second assertion: a 404 that still deleted
      // the file would be a cross-tenant delete with a polite error message.
      await expectLater(
        deleteFileHandler(store: store)(req('DELETE', '/files/f9'), 'f9'),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)),
      );
      expect(store.deleted, isEmpty);
      expect(await store.listFiles('user-2'), hasLength(1));
    });

    test('rejects a blank id', () async {
      await expectLater(
        deleteFileHandler(store: store)(req('DELETE', '/files/%20'), '  '),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'invalid_file_id')),
      );
    });
  });
}
