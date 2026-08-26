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

/// Storage for embedded document chunks.
///
/// Every method takes a `userId` and no method accepts a filter expression.
/// That is deliberate: the backing store has no row-level security, so tenant
/// isolation is a filter the implementation builds itself and a caller cannot
/// forget, weaken, or omit.
abstract interface class VectorStore {
  /// Replaces every stored chunk of [fileId] with [chunks].
  Future<void> replaceFile({
    required String userId,
    required String fileId,
    required String fileName,
    required int fileBytes,
    required List<Chunk> chunks,
    required List<List<double>> embeddings,
    required DateTime ingestedAt,
  });

  /// Removes every chunk of [fileId] owned by [userId].
  Future<void> deleteFile({required String userId, required String fileId});

  /// Every file [userId] has ingested, newest first.
  ///
  /// Reconstructed from chunk metadata — there is no separate file table, so
  /// a file exists exactly as long as its chunks do and the two can never
  /// disagree.
  Future<List<FileSummary>> listFiles(String userId);

  /// One file, or null if [userId] does not have a file with that id.
  Future<FileSummary?> findFile({required String userId, required String fileId});

  /// Nearest chunks to [embedding] among documents owned by [userId],
  /// optionally narrowed to [fileIds].
  Future<List<RetrievedChunk>> search({
    required String userId,
    required List<double> embedding,
    int nResults,
    List<String>? fileIds,
  });

  /// Throws if the store is unreachable.
  Future<void> ping();
}
