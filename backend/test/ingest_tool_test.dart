@Tags(['integration'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../tool/ingest_files.dart' show defaultCorpusDir, resolveInputs;

String basename(String path) => path.split(RegExp(r'[/\\]')).last;

/// Guards how the seed corpus is discovered. Tagged integration because it
/// reads the real corpus/ directory rather than a fixture — that is the point,
/// since the bug being guarded against was about what is actually on disk.
void main() {
  test('no arguments resolves to the seed corpus', () {
    final resolved = resolveInputs(const []);

    expect(resolved, isNotEmpty);
    expect(
      resolved.map(basename),
      containsAll(['Magnesium.txt', 'Vitamin D.txt']),
    );
  });

  test('a directory scan excludes its own README', () {
    // Documentation about the corpus is prose about file ids and ingest
    // commands. Indexed, it becomes retrievable material the model could cite
    // in a supplement recommendation.
    expect(
      File('$defaultCorpusDir/README.md').existsSync(),
      isTrue,
      reason: 'the exclusion is only meaningful while the README exists',
    );

    final names = resolveInputs(const []).map(basename).toList();

    expect(names.any((n) => n.toLowerCase().startsWith('readme.')), isFalse);
  });

  test('an explicitly named README is still honoured', () {
    // The exclusion is a directory-scan heuristic, not a ban.
    final resolved = resolveInputs(['$defaultCorpusDir/README.md']);

    expect(resolved.single, '$defaultCorpusDir/README.md');
  });

  test('a glob is expanded without help from the shell', () {
    // bash expands corpus/*.txt before Dart sees it; PowerShell passes the
    // literal string through. Expanding here makes the documented command
    // behave the same on both.
    final resolved = resolveInputs(['$defaultCorpusDir/*.txt']);

    expect(resolved, isNotEmpty);
    expect(resolved.every((p) => p.toLowerCase().endsWith('.txt')), isTrue);
  });

  test('a plain path is passed through untouched', () {
    expect(resolveInputs(const ['some/file.md']).single, 'some/file.md');
  });
}
