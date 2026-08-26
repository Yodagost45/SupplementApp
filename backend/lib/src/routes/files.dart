import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../middleware/auth.dart';
import '../responses.dart';
import '../storage/vector_store.dart';

/// `GET /files` — everything the caller has ingested, newest first.
Handler listFilesHandler({required VectorStore store}) {
  return (Request request) async {
    final files = await store.listFiles(request.uid);
    return jsonResponse(200, FileListResponse(files: files).toJson());
  };
}

/// `DELETE /files/<fileId>` — removes a file and every chunk of it.
///
/// Returns the route handler shape shelf_router uses for a path parameter:
/// the captured segment arrives as a second argument.
Future<Response> Function(Request, String) deleteFileHandler({required VectorStore store}) {
  return (Request request, String fileId) async {
    final userId = request.uid;

    if (fileId.trim().isEmpty) {
      throw const ApiError(
        code: 'invalid_file_id',
        message: 'A file id is required.',
        status: 400,
      );
    }

    // Look before deleting so a wrong id is a 404 rather than a silent success.
    // This also means a file belonging to someone else reads as "not found",
    // which is both true from the caller's perspective and the right amount to
    // reveal.
    final existing = await store.findFile(userId: userId, fileId: fileId);
    if (existing == null) {
      throw ApiError(
        code: 'file_not_found',
        message: 'No file "$fileId" belongs to you.',
        status: 404,
      );
    }

    await store.deleteFile(userId: userId, fileId: fileId);

    return jsonResponse(200, {
      'fileId': fileId,
      'fileName': existing.fileName,
      'deletedChunks': existing.chunkCount,
    });
  };
}
