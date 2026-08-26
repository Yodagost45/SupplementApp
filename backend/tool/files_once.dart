// Dev smoke test for the phase 4 file routes.
//
// Drives the real /files handlers against the real Chroma, using the corpus
// ingest_files.dart stored. Skips only the auth middleware.
//
//   dart run tool/files_once.dart                 # list
//   dart run tool/files_once.dart --delete <id>   # list, delete, list again
import 'dart:convert';
import 'dart:io';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

const devUserId = 'dev-smoke-test';

Future<void> main(List<String> args) async {
  final config = AppConfig.fromEnv(Env.load(path: '.env'));
  final store = ChromaStore(
    baseUrl: config.chromaUrl,
    token: config.chromaToken,
    collectionName: config.chromaCollection,
  );

  final list = listFilesHandler(store: store);
  final remove = deleteFileHandler(store: store);

  Request request(String method, String path) => Request(
        method,
        Uri.parse('http://localhost$path'),
        context: {'uid': devUserId},
      );

  Future<FileListResponse> show(String label) async {
    final response = await list(request('GET', '/files'));
    final parsed = FileListResponse.fromJson(
      jsonDecode(await response.readAsString()) as Map<String, dynamic>,
    );

    stdout.writeln('\n$label  (${parsed.files.length} files)');
    for (final file in parsed.files) {
      stdout.writeln('  ${file.fileName.padRight(26)} '
          '${file.chunkCount.toString().padLeft(3)} chunks  '
          '${file.bytes.toString().padLeft(6)} B  '
          '${file.createdAt.toIso8601String()}  ${file.fileId}');
    }
    return parsed;
  }

  await show('GET /files');

  // Prove the tenant filter on the read path too.
  final other = await list(request('GET', '/files').change(context: {'uid': 'someone-else'}));
  final otherFiles = FileListResponse.fromJson(
    jsonDecode(await other.readAsString()) as Map<String, dynamic>,
  );
  stdout.writeln('\nanother uid sees ${otherFiles.files.length} files '
      '(${otherFiles.files.isEmpty ? 'correct' : 'LEAK'})');

  final deleteIndex = args.indexOf('--delete');
  if (deleteIndex < 0 || deleteIndex + 1 >= args.length) {
    stdout.writeln('\nPass --delete <fileId> to exercise DELETE too.');
    return;
  }
  final fileId = args[deleteIndex + 1];

  try {
    final response = await remove(request('DELETE', '/files/$fileId'), fileId);
    stdout.writeln('\nDELETE /files/$fileId -> ${response.statusCode} '
        '${await response.readAsString()}');
  } on ApiError catch (e) {
    stdout.writeln('\nDELETE /files/$fileId -> ${e.status} ${e.code}: ${e.message}');
  }

  await show('after delete');
}
