/// Wire types shared by the Flutter app and the Dart RAG backend.
///
/// This package is a path dependency of both sides so the JSON shape of
/// `/ingest`, `/files`, `/me`, `/recommend`, `/questionnaires` and `/news` cannot drift between them. It is
/// pure Dart with no dependencies — do not import `dart:io`, Flutter, or
/// Firebase here.
library;

export 'src/agent.dart';
export 'src/api_error.dart';
export 'src/citation.dart';
export 'src/files.dart';
export 'src/news.dart';
export 'src/questionnaire.dart';
export 'src/recommendation.dart';
export 'src/user.dart';
