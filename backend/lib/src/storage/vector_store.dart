import 'package:rag_contracts/rag_contracts.dart';

import '../ingest/chunker.dart';

/// A chunk returned from a similarity search.
class RetrievedChunk {
  const RetrievedChunk({
    required this.id,
    required this.fileId,
    required this.fileName,
    required this.chunkIndex,
    required this.text,
    this.distance,
  });

  final String id;
  final String fileId;
  final String fileName;
  final int chunkIndex;
  final String text;

  /// Lower is closer. Null if the store did not report one.
  final double? distance;

  Citation toCitation({int snippetLength = 240}) => Citation(
        fileId: fileId,
        fileName: fileName,
        chunkIndex: chunkIndex,
        snippet: text.length <= snippetLength ? text : '${text.substring(0, snippetLength)}…',
        distance: distance,
      );
}

/// Storage for the shared corpus of embedded document chunks.
///
/// **There is one corpus, readable by every signed-in user.** Documents are
/// curated by admins, not owned by the people who search them, so no method
/// here takes a caller identity and reads are unfiltered by design.
///
/// That moves the safety property rather than removing it: it used to be
/// "a search cannot see another user's documents", enforced by a metadata
/// filter no caller could omit. It is now "an ordinary user cannot change what
/// everyone's recommendations are grounded in", enforced by `requireAdmin` on
/// every route that reaches [replaceFile] or [deleteFile]. The write path is
/// where the check has to be, because the read path no longer has anything to
/// separate.
abstract interface class VectorStore {
  /// Replaces every stored chunk of [fileId] with [chunks].
  ///
  /// [uploadedBy] is recorded as provenance only — it never affects who may
  /// read the file afterwards.
  Future<void> replaceFile({
    required String fileId,
    required String fileName,
    required int fileBytes,
    required String uploadedBy,
    required List<Chunk> chunks,
    required List<List<double>> embeddings,
    required DateTime ingestedAt,
  });

  /// Removes every chunk of [fileId].
  Future<void> deleteFile(String fileId);

  /// Nearest chunks to [embedding] across the whole corpus, optionally
  /// narrowed to [fileIds].
  Future<List<RetrievedChunk>> search({
    required List<double> embedding,
    int nResults,
    List<String>? fileIds,
  });

  /// Every document in the corpus, newest first.
  ///
  /// Reconstructed from chunk metadata — there is no separate file table, so a
  /// file exists exactly as long as its chunks do and the two cannot disagree.
  Future<List<FileSummary>> listFiles();

  /// One document, or null if the corpus has no file with that id.
  Future<FileSummary?> findFile(String fileId);

  /// Throws if the store is unreachable.
  Future<void> ping();
}
