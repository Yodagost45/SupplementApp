import 'package:rag_backend/rag_backend.dart';
import 'package:test/test.dart';

void main() {
  group('chunkText', () {
    test('returns nothing for empty or whitespace-only input', () {
      expect(chunkText(''), isEmpty);
      expect(chunkText('   \n\n\t  '), isEmpty);
    });

    test('leaves short text as a single chunk', () {
      final chunks = chunkText('Magnesium glycinate is well absorbed.');

      expect(chunks, hasLength(1));
      expect(chunks.single.text, 'Magnesium glycinate is well absorbed.');
      expect(chunks.single.index, 0);
    });

    test('offsets bracket the chunk text exactly', () {
      // The invariant citations depend on: a chunk must be findable in the
      // source by its own recorded offsets.
      final source = List.generate(400, (i) => 'Sentence number $i about dosage.').join(' ');
      final chunks = chunkText(source);

      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(source.substring(chunk.startChar, chunk.endChar), chunk.text);
      }
    });

    test('indices are sequential from zero', () {
      final chunks = chunkText(List.generate(300, (i) => 'line $i').join('\n'));

      expect([for (final c in chunks) c.index], List.generate(chunks.length, (i) => i));
    });

    test('respects the target size', () {
      final source = List.generate(500, (i) => 'word$i').join(' ');
      final chunks = chunkText(source, targetSize: 200, overlap: 40);

      for (final chunk in chunks) {
        expect(chunk.text.length, lessThanOrEqualTo(200));
      }
    });

    test('consecutive chunks overlap', () {
      final source = List.generate(200, (i) => 'token$i').join(' ');
      final chunks = chunkText(source, targetSize: 300, overlap: 80);

      expect(chunks.length, greaterThan(2));
      for (var i = 1; i < chunks.length; i++) {
        // Overlap means the next chunk starts before the previous one ended.
        expect(chunks[i].startChar, lessThan(chunks[i - 1].endChar));
      }
    });

    test('prefers paragraph boundaries over splitting mid-paragraph', () {
      final paragraphs = [
        'A' * 500,
        'B' * 500,
        'C' * 500,
      ].join('\n\n');

      final chunks = chunkText(paragraphs, targetSize: 600, overlap: 0);

      // Each chunk should be a whole paragraph, not a blend of two letters.
      for (final chunk in chunks) {
        final letters = chunk.text.replaceAll(RegExp(r'\s'), '').split('').toSet();
        expect(letters, hasLength(1), reason: 'chunk mixed paragraphs: ${chunk.text.length} chars');
      }
    });

    test('hard-cuts a run with no separator at all', () {
      final blob = 'x' * 5000;
      final chunks = chunkText(blob, targetSize: 1000, overlap: 0);

      expect(chunks, hasLength(5));
      for (final chunk in chunks) {
        expect(chunk.text.length, 1000);
      }
    });

    test('covers every non-whitespace character of the source', () {
      final source = 'Vitamin D3.\n\nZinc picolinate.\n\nOmega 3 fatty acids.';
      final chunks = chunkText(source, targetSize: 20, overlap: 0);

      final covered = List.filled(source.length, false);
      for (final chunk in chunks) {
        for (var i = chunk.startChar; i < chunk.endChar; i++) {
          covered[i] = true;
        }
      }

      for (var i = 0; i < source.length; i++) {
        if (source[i].trim().isEmpty) continue;
        expect(covered[i], isTrue, reason: 'dropped "${source[i]}" at $i');
      }
    });

    test('rejects an overlap that would not make progress', () {
      expect(() => chunkText('abc', targetSize: 100, overlap: 100), throwsArgumentError);
      expect(() => chunkText('abc', targetSize: 0), throwsArgumentError);
    });
  });
}
