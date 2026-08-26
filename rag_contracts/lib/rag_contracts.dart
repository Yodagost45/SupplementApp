/// Wire types shared by the Flutter app and the Dart RAG backend.
///
/// This package is a path dependency of both sides so the JSON shape of
/// `/ingest`, `/chat` and `/files` cannot drift between them. It is pure Dart
/// with no dependencies — do not import `dart:io`, Flutter, or Firebase here.
library;

export 'src/api_error.dart';
export 'src/chat.dart';
export 'src/files.dart';
