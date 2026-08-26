import 'package:chromadb/chromadb.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../ingest/chunker.dart';
import 'vector_store.dart';

/// Chroma-backed [VectorStore].
///
/// **Chroma has no row-level security.** Isolation between users is entirely
/// the `userId` metadata filter, which [_where] builds on every call.
class ChromaStore implements VectorStore {
  ChromaStore({
    required Uri baseUrl,
    String? token,
    this.collectionName = defaultCollectionName,
  }) : _client = ChromaClient(
          config: ChromaConfig(
            baseUrl: baseUrl.toString(),
            authProvider: token == null || token.isEmpty
                ? const NoAuthProvider()
                : BearerTokenProvider(token),
          ),
        );

  static const defaultCollectionName = 'documents';

  final ChromaClient _client;
  final String collectionName;

  Future<ChromaCollection>? _collection;

  /// Collections are created on first use and cached for the process lifetime.
  Future<ChromaCollection> collection() =>
      _collection ??= _client.getOrCreateCollection(name: collectionName).catchError(
        (Object e) {
          // Do not cache a failed lookup, or the process never recovers from a
          // Chroma that was merely slow to start.
          _collection = null;
          throw ApiError(
            code: 'vector_store_unavailable',
            message: 'Could not reach Chroma at ${_client.config.baseUrl} ($e).',
            status: 503,
          );
        },
      );

  /// How long `/health` waits before calling Chroma unreachable.
  ///
  /// Short on purpose. The client retries with backoff, which is right for an
  /// ingest but wrong for a health check — an unreachable Chroma would
  /// otherwise take ~12s to report, long enough for a load balancer to give up
  /// on the health check itself.
  static const pingTimeout = Duration(seconds: 2);

  /// Verifies Chroma is reachable. Used by `/health`.
  @override
  Future<void> ping() async {
    await _client.health.heartbeat().timeout(pingTimeout);
  }

  /// Replaces every chunk of [fileId] with [chunks].
  ///
  /// Delete-then-upsert rather than upsert alone: re-ingesting an edited file
  /// that produces *fewer* chunks would otherwise leave the surplus tail of
  /// the previous version in the index, where it keeps showing up in results
  /// as text the document no longer contains.
  @override
  Future<void> replaceFile({
    required String userId,
    required String fileId,
    required String fileName,
    required int fileBytes,
    required List<Chunk> chunks,
    required List<List<double>> embeddings,
    required DateTime ingestedAt,
  }) async {
    if (chunks.length != embeddings.length) {
      throw ArgumentError('Got ${chunks.length} chunks but ${embeddings.length} embeddings.');
    }

    final target = await collection();
    await deleteFile(userId: userId, fileId: fileId);
    if (chunks.isEmpty) return;

    final timestamp = ingestedAt.toUtc().toIso8601String();
    await target.upsert(
      ids: [for (final chunk in chunks) chunkId(fileId, chunk.index)],
      embeddings: embeddings,
      documents: [for (final chunk in chunks) chunk.text],
      metadatas: [
        for (final chunk in chunks)
          {
            'userId': userId,
            'fileId': fileId,
            'fileName': fileName,
            // Repeated on every chunk so /files can be rebuilt from metadata
            // alone. Chroma metadata is flat key-value, so there is nowhere
            // per-file to put it.
            'fileBytes': fileBytes,
            'chunkIndex': chunk.index,
            'startChar': chunk.startChar,
            'endChar': chunk.endChar,
            'ingestedAt': timestamp,
          },
      ],
    );
  }

  @override
  Future<void> deleteFile({required String userId, required String fileId}) async {
    final target = await collection();
    await target.delete(where: _where(userId, fileId: fileId));
  }

  /// Nearest chunks to [embedding] among documents owned by [userId].
  @override
  Future<List<RetrievedChunk>> search({
    required String userId,
    required List<double> embedding,
    int nResults = 8,
    List<String>? fileIds,
  }) async {
    final target = await collection();
    final response = await target.query(
      queryEmbeddings: [embedding],
      nResults: nResults,
      where: _where(userId, fileIds: fileIds),
    );

    // Results are nested one level per query embedding; we always send one.
    final ids = _firstRow(response.ids);
    final documents = _firstRow(response.documents);
    final metadatas = _firstRow(response.metadatas);
    final distances = _firstRow(response.distances);

    return [
      for (var i = 0; i < ids.length; i++)
        RetrievedChunk(
          id: ids[i] as String? ?? '',
          fileId: _string(metadatas, i, 'fileId'),
          fileName: _string(metadatas, i, 'fileName'),
          chunkIndex: _int(metadatas, i, 'chunkIndex'),
          text: i < documents.length ? (documents[i] as String? ?? '') : '',
          distance: i < distances.length ? (distances[i] as num?)?.toDouble() : null,
        ),
    ];
  }

  @override
  Future<List<FileSummary>> listFiles(String userId) async {
    final files = await _scanFiles(_where(userId));
    // Newest first — the order a file picker wants.
    files.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return files;
  }

  @override
  Future<FileSummary?> findFile({required String userId, required String fileId}) async {
    final files = await _scanFiles(_where(userId, fileId: fileId));
    return files.isEmpty ? null : files.first;
  }

  /// Chunks read per request while rebuilding the file list.
  static const scanPageSize = 500;

  /// Ceiling on how many chunks a single listing will read.
  ///
  /// Reconstructing files from chunk metadata means the cost of `/files` grows
  /// with the corpus, not the number of files. That is fine at prototype scale
  /// and this bound keeps a pathological account from stalling the server; if
  /// it is ever hit, the answer is a real file table rather than a bigger
  /// number here.
  static const maxScannedChunks = 20000;

  /// Rebuilds file records by folding over the chunk metadata matching [where].
  Future<List<FileSummary>> _scanFiles(Map<String, dynamic> where) async {
    final target = await collection();
    final accumulators = <String, _FileAccumulator>{};

    for (var offset = 0; offset < maxScannedChunks; offset += scanPageSize) {
      final page = await target.get(
        where: where,
        limit: scanPageSize,
        offset: offset,
        // Documents are the bulk of a chunk and are not needed to list files.
        include: const [Include.metadatas],
      );

      final metadatas = page.metadatas ?? const [];
      if (metadatas.isEmpty) break;

      for (final metadata in metadatas) {
        // Chroma returns a null slot for a record with no metadata at all.
        if (metadata == null) continue;
        final fileId = metadata['fileId']?.toString();
        if (fileId == null || fileId.isEmpty) continue;

        (accumulators[fileId] ??= _FileAccumulator(fileId)).add(metadata);
      }

      if (metadatas.length < scanPageSize) break;
    }

    return [for (final accumulator in accumulators.values) accumulator.build()];
  }

  /// Deterministic chunk id, so re-ingesting the same file overwrites its
  /// chunks in place instead of duplicating them.
  static String chunkId(String fileId, int chunkIndex) => '$fileId#$chunkIndex';

  /// Chroma requires an explicit `$and` once there is more than one condition;
  /// a bare two-key map is not a conjunction to it.
  static Map<String, dynamic> _where(
    String userId, {
    String? fileId,
    List<String>? fileIds,
  }) {
    final conditions = <Map<String, dynamic>>[
      {
        'userId': {r'$eq': userId},
      },
    ];
    if (fileId != null) {
      conditions.add({
        'fileId': {r'$eq': fileId},
      });
    }
    if (fileIds != null && fileIds.isNotEmpty) {
      conditions.add({
        'fileId': {r'$in': fileIds},
      });
    }
    return conditions.length == 1 ? conditions.single : {r'$and': conditions};
  }

  static List<dynamic> _firstRow(Object? nested) {
    if (nested is! List || nested.isEmpty) return const [];
    final first = nested.first;
    return first is List ? first : const [];
  }

  static String _string(List<dynamic> metadatas, int index, String key) {
    if (index >= metadatas.length) return '';
    final entry = metadatas[index];
    return entry is Map ? (entry[key]?.toString() ?? '') : '';
  }

  static int _int(List<dynamic> metadatas, int index, String key) {
    if (index >= metadatas.length) return 0;
    final entry = metadatas[index];
    if (entry is! Map) return 0;
    final value = entry[key];
    return value is num ? value.toInt() : int.tryParse('$value') ?? 0;
  }
}

/// Folds the chunks of one file back into a single [FileSummary].
class _FileAccumulator {
  _FileAccumulator(this.fileId);

  final String fileId;
  String fileName = 'untitled';
  int fileBytes = 0;
  int chunkCount = 0;
  DateTime? ingestedAt;

  void add(Map<String, dynamic> metadata) {
    chunkCount++;

    final name = metadata['fileName']?.toString();
    if (name != null && name.isNotEmpty) fileName = name;

    // Absent on chunks written before fileBytes was recorded; re-ingesting
    // the file fills it in.
    final bytes = metadata['fileBytes'];
    if (bytes is num) fileBytes = bytes.toInt();

    final timestamp = DateTime.tryParse(metadata['ingestedAt']?.toString() ?? '');
    // Every chunk of one write shares a timestamp, but take the newest in case
    // a partial rewrite ever leaves two generations side by side.
    if (timestamp != null && (ingestedAt == null || timestamp.isAfter(ingestedAt!))) {
      ingestedAt = timestamp;
    }
  }

  FileSummary build() => FileSummary(
        fileId: fileId,
        fileName: fileName,
        bytes: fileBytes,
        chunkCount: chunkCount,
        // A file is only ever visible here once its chunks are written, so
        // anything listed is by definition searchable.
        status: FileStatus.ready,
        createdAt: ingestedAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
}
