/// A pointer back into the corpus, so a claim can be traced to its source.
class Citation {
  const Citation({
    required this.fileId,
    required this.fileName,
    required this.chunkIndex,
    this.snippet = '',
    this.distance,
  });

  final String fileId;
  final String fileName;
  final int chunkIndex;

  /// Short excerpt for a citation chip — not the whole chunk.
  final String snippet;

  /// Vector distance; lower is closer. Null when the citation came from the
  /// model rather than directly from a search result.
  final double? distance;

  factory Citation.fromJson(Map<String, dynamic> json) => Citation(
        fileId: json['fileId'] as String? ?? '',
        fileName: json['fileName'] as String? ?? 'unknown',
        chunkIndex: (json['chunkIndex'] as num?)?.toInt() ?? 0,
        snippet: json['snippet'] as String? ?? '',
        distance: (json['distance'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'fileId': fileId,
        'fileName': fileName,
        'chunkIndex': chunkIndex,
        if (snippet.isNotEmpty) 'snippet': snippet,
        if (distance != null) 'distance': distance,
      };
}
