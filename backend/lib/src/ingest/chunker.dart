import 'dart:math';

/// A slice of a document, sized for embedding.
///
/// [startChar] and [endChar] index into the *extracted* text, not the original
/// file bytes, and always bracket [text] exactly — so a citation can point at
/// the source region without storing a second copy of it.
class Chunk {
  const Chunk({
    required this.text,
    required this.index,
    required this.startChar,
    required this.endChar,
  });

  final String text;
  final int index;
  final int startChar;
  final int endChar;

  @override
  String toString() => 'Chunk($index, $startChar-$endChar, ${text.length} chars)';
}

/// Target chunk length in characters.
///
/// Roughly 300 tokens: small enough that a retrieved chunk is mostly relevant
/// to the query, large enough to carry its own context. Voyage's 32k-token
/// window is not the constraint here — retrieval precision is.
const defaultChunkSize = 1200;

/// How much of the previous chunk to repeat at the start of the next.
///
/// Prevents a sentence that straddles a boundary from being unfindable in
/// either chunk.
const defaultChunkOverlap = 150;

/// Separators tried in order, coarsest first. Each is kept at the end of the
/// piece it terminates, so rejoining pieces reproduces the original text.
const _separators = ['\n\n', '\n', '. ', ' '];

/// Splits [text] into overlapping chunks on the most natural boundary
/// available: paragraph, then line, then sentence, then word, and only as a
/// last resort mid-word.
List<Chunk> chunkText(
  String text, {
  int targetSize = defaultChunkSize,
  int overlap = defaultChunkOverlap,
}) {
  if (targetSize <= 0) throw ArgumentError.value(targetSize, 'targetSize', 'must be positive');
  if (overlap < 0 || overlap >= targetSize) {
    throw ArgumentError.value(overlap, 'overlap', 'must be in [0, targetSize)');
  }
  if (text.trim().isEmpty) return const [];

  final atoms = _split(text, 0, text.length, targetSize);
  final chunks = <Chunk>[];

  var current = <_Span>[];
  var currentLength = 0;

  void flush() {
    if (current.isEmpty) return;
    var start = current.first.start;
    var end = current.last.end;
    // Trim inside the span rather than trimming the substring, so the recorded
    // offsets keep matching the recorded text.
    while (start < end && _isWhitespace(text.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isWhitespace(text.codeUnitAt(end - 1))) {
      end--;
    }
    if (start >= end) return;
    chunks.add(Chunk(
      text: text.substring(start, end),
      index: chunks.length,
      startChar: start,
      endChar: end,
    ));
  }

  for (final atom in atoms) {
    final length = atom.end - atom.start;

    if (currentLength + length > targetSize && current.isNotEmpty) {
      flush();

      // Carry the tail of the chunk just emitted into the next one.
      final tail = <_Span>[];
      var tailLength = 0;
      for (final span in current.reversed) {
        final spanLength = span.end - span.start;
        if (tailLength + spanLength > overlap) break;
        tail.insert(0, span);
        tailLength += spanLength;
      }
      current = tail;
      currentLength = tailLength;
    }

    current.add(atom);
    currentLength += length;
  }
  flush();

  return chunks;
}

class _Span {
  const _Span(this.start, this.end);
  final int start;
  final int end;
}

/// Recursively breaks `[start, end)` into spans no longer than [maxSize],
/// descending through [_separators] and hard-cutting only if none apply.
List<_Span> _split(String text, int start, int end, int maxSize, [int separator = 0]) {
  if (end - start <= maxSize) return [_Span(start, end)];

  if (separator >= _separators.length) {
    // No boundary left — a run of characters longer than a chunk, such as a
    // base64 blob or a language that does not space its words.
    return [
      for (var i = start; i < end; i += maxSize) _Span(i, min(i + maxSize, end)),
    ];
  }

  final token = _separators[separator];
  final pieces = <_Span>[];
  var cursor = start;
  while (cursor < end) {
    final hit = text.indexOf(token, cursor);
    if (hit < 0 || hit >= end) {
      pieces.add(_Span(cursor, end));
      break;
    }
    // Keep the separator with the piece it ends.
    final pieceEnd = min(hit + token.length, end);
    pieces.add(_Span(cursor, pieceEnd));
    cursor = pieceEnd;
  }

  // This separator did not divide the range; try the next one.
  if (pieces.length <= 1) return _split(text, start, end, maxSize, separator + 1);

  return [
    for (final piece in pieces) ..._split(text, piece.start, piece.end, maxSize, separator + 1),
  ];
}

bool _isWhitespace(int codeUnit) =>
    codeUnit == 0x20 || // space
    codeUnit == 0x09 || // tab
    codeUnit == 0x0A || // newline
    codeUnit == 0x0D || // carriage return
    codeUnit == 0x0B ||
    codeUnit == 0x0C ||
    codeUnit == 0xFEFF; // BOM
