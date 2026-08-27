/// Lifecycle of an uploaded file.
///
/// Ingestion is synchronous today, but the states exist so `/ingest` can move
/// to a poll-for-status flow without a wire change.
enum FileStatus {
  processing,
  ready,
  failed;

  static FileStatus parse(String? value) => FileStatus.values.firstWhere(
        (s) => s.name == value,
        orElse: () => FileStatus.processing,
      );
}

/// One row in the file-picker UI. Mirrors a `rag_files/{fileId}` document.
class FileSummary {
  const FileSummary({
    required this.fileId,
    required this.fileName,
    required this.bytes,
    required this.chunkCount,
    required this.status,
    required this.createdAt,
    this.uploadedBy = '',
    this.error,
  });

  final String fileId;
  final String fileName;
  final int bytes;
  final int chunkCount;
  final FileStatus status;
  final DateTime createdAt;

  /// Uid of the admin who uploaded this. Provenance only — the corpus is
  /// shared, so this never gates who may read the file.
  final String uploadedBy;

  /// Populated only when [status] is [FileStatus.failed].
  final String? error;

  factory FileSummary.fromJson(Map<String, dynamic> json) => FileSummary(
        fileId: json['fileId'] as String,
        fileName: json['fileName'] as String,
        bytes: (json['bytes'] as num?)?.toInt() ?? 0,
        chunkCount: (json['chunkCount'] as num?)?.toInt() ?? 0,
        status: FileStatus.parse(json['status'] as String?),
        createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
        uploadedBy: json['uploadedBy'] as String? ?? '',
        error: json['error'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'fileId': fileId,
        'fileName': fileName,
        'bytes': bytes,
        'chunkCount': chunkCount,
        'status': status.name,
        'createdAt': createdAt.toUtc().toIso8601String(),
        if (uploadedBy.isNotEmpty) 'uploadedBy': uploadedBy,
        if (error != null) 'error': error,
      };
}

/// Response body of `POST /ingest`.
class IngestResponse {
  const IngestResponse({required this.fileId, required this.status, required this.chunkCount});

  final String fileId;
  final FileStatus status;
  final int chunkCount;

  factory IngestResponse.fromJson(Map<String, dynamic> json) => IngestResponse(
        fileId: json['fileId'] as String,
        status: FileStatus.parse(json['status'] as String?),
        chunkCount: (json['chunkCount'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'fileId': fileId,
        'status': status.name,
        'chunkCount': chunkCount,
      };
}

/// Response body of `GET /files`.
class FileListResponse {
  const FileListResponse({required this.files});

  final List<FileSummary> files;

  factory FileListResponse.fromJson(Map<String, dynamic> json) => FileListResponse(
        files: (json['files'] as List<dynamic>? ?? const [])
            .map((e) => FileSummary.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
      );

  Map<String, dynamic> toJson() => {'files': [for (final f in files) f.toJson()]};
}
