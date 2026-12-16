import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../responses.dart';
import '../storage/vector_store.dart';

/// `GET /files` — the shared corpus, newest first.
///
/// Admin-only. Ordinary users never see the document list; they see the
/// recommendations it produces.
Handler listFilesHandler({required VectorStore store}) {
  return (Request request) async {
    final files = await store.listFiles();
    return jsonResponse(200, FileListResponse(files: files).toJson());
  };
}

/// `DELETE /files/<fileId>` — removes a document and every chunk of it.
///
/// Returns the route handler shape shelf_router uses for a path parameter:
/// the captured segment arrives as a second argument.
Future<Response> Function(Request, String) deleteFileHandler({required VectorStore store}) {
  return (Request request, String fileId) async {
    if (fileId.trim().isEmpty) {
      throw const ApiError(
        code: 'invalid_file_id',
        message: 'A file id is required.',
        status: 400,
      );
    }

    // Look before deleting so a wrong id is a 404 rather than a silent success.
    final existing = await store.findFile(fileId);
    if (existing == null) {
      throw ApiError(
        code: 'file_not_found',
        message: 'The corpus has no file "$fileId".',
        status: 404,
      );
    }

    await store.deleteFile(fileId);

    return jsonResponse(200, {
      'fileId': fileId,
      'fileName': existing.fileName,
      'deletedChunks': existing.chunkCount,
    });
  };
}
