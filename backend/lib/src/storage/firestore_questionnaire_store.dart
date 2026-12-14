import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:rag_contracts/rag_contracts.dart';

import 'questionnaire_store.dart';

/// A failed Firestore REST call. Carries Firestore's own message for the log;
/// the error handler keeps it away from the client.
class FirestoreException implements Exception {
  FirestoreException(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => 'FirestoreException($status): $message';
}

/// [QuestionnaireStore] over the Firestore REST API.
///
/// REST rather than a client library because there is no Firestore SDK for
/// server-side Dart; the API is small enough that the handful of calls used
/// here are clearer written out than wrapped.
///
/// [client] must attach a service-account access token (see
/// `clientViaServiceAccount`). Service accounts bypass security rules, which is
/// what lets this write collections the app itself may only read.
class FirestoreQuestionnaireStore implements QuestionnaireStore {
  FirestoreQuestionnaireStore({
    required http.Client client,
    required String projectId,
    Random? random,
  })  : _http = client,
        _database = 'projects/$projectId/databases/(default)',
        _random = random ?? Random.secure();

  /// The OAuth scope the access token needs.
  static const scope = 'https://www.googleapis.com/auth/datastore';

  /// Both spelled as they are in the existing data. The deployed security
  /// rules let the app read exactly these two, so a question written anywhere
  /// else fails to load with permission-denied.
  static const questionnaireCollection = 'Questionaire';
  static const questionCollection = 'questionaire_questions';

  /// Every field a question document can carry. Used as the update mask, so
  /// fields the current type does not use are deleted rather than left stale,
  /// while any field this editor does not know about is left alone.
  static const questionFields = [
    'question',
    'question_type',
    'answer_array',
    'left_text',
    'right_text',
    'options',
    'unit_types',
  ];

  final http.Client _http;
  final String _database;
  final Random _random;

  String get _documents => '$_database/documents';

  Uri _url(String suffix) => Uri.https('firestore.googleapis.com', '/v1/$suffix');

  String _name(String path) => '$_documents/$path';

  String _relative(String name) =>
      name.startsWith('$_documents/') ? name.substring(_documents.length + 1) : name;

  @override
  Future<List<QuestionnaireSummary>> list() async {
    final summaries = <QuestionnaireSummary>[];
    String? pageToken;
    do {
      final url = _url('$_documents/$questionnaireCollection').replace(queryParameters: {
        'pageSize': '300',
        'pageToken': ?pageToken,
      });
      final body = await _send(() => _http.get(url)) as Map<String, dynamic>;

      for (final doc in (body['documents'] as List<dynamic>? ?? const [])) {
        final name = (doc as Map<String, dynamic>)['name'] as String;
        final fields = decodeFields(doc['fields'] as Map<String, dynamic>?);
        final questions = fields['questions'];
        summaries.add(QuestionnaireSummary(
          id: name.split('/').last,
          title: _string(fields['title']),
          questionCount: questions is List ? questions.length : 0,
        ));
      }
      pageToken = body['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);

    summaries.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return summaries;
  }

  @override
  Future<QuestionnaireDetail?> get(String id) async {
    final response = await _http.get(_url(_name('$questionnaireCollection/$id')));
    if (response.statusCode == 404) return null;
    final doc = _decode(response) as Map<String, dynamic>;
    final fields = decodeFields(doc['fields'] as Map<String, dynamic>?);

    final raw = fields['questions'];
    final items = raw is List ? raw : const [];

    // One round trip for every referenced question, rather than one each.
    final refs = [for (final item in items) if (item is FirestoreRef) item.path];
    final loaded = await _batchGet(refs);

    final questions = <QuestionDefinition>[];
    for (final item in items) {
      if (item is FirestoreRef) {
        final questionFields = loaded[item.path];
        // A dangling reference is skipped, as the questionnaire screen does.
        // Saving from the editor then drops it from the list.
        if (questionFields == null) continue;
        questions.add(_question(questionFields, path: item.path));
      } else if (item is Map<String, dynamic>) {
        // Inline questions predate per-question documents. They load without
        // a path, so saving gives each one a document of its own.
        questions.add(_question(item));
      }
    }

    return QuestionnaireDetail(id: id, title: _string(fields['title']), questions: questions);
  }

  @override
  Future<QuestionnaireDetail> create(QuestionnaireDraft draft) async {
    final id = newDocumentId();
    final saved = _assignPaths(draft.questions);
    await _commit([
      ..._questionWrites(saved),
      _questionnaireWrite(id, draft.title, saved, mustExist: false),
    ]);
    return QuestionnaireDetail(id: id, title: draft.title.trim(), questions: saved);
  }

  @override
  Future<QuestionnaireDetail> update(String id, QuestionnaireDraft draft) async {
    final saved = _assignPaths(draft.questions);
    await _commit([
      ..._questionWrites(saved),
      _questionnaireWrite(id, draft.title, saved, mustExist: true),
    ]);
    return QuestionnaireDetail(id: id, title: draft.title.trim(), questions: saved);
  }

  @override
  Future<void> delete(String id) async {
    await _commit([
      {'delete': _name('$questionnaireCollection/$id')},
    ]);
  }

  /// A new id in the same form the Firestore SDKs generate: 20 characters of
  /// `[A-Za-z0-9]`, random enough that collisions are not a practical concern.
  String newDocumentId() {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    return String.fromCharCodes(
      List.generate(20, (_) => alphabet.codeUnitAt(_random.nextInt(alphabet.length))),
    );
  }

  List<QuestionDefinition> _assignPaths(List<QuestionDefinition> questions) => [
        for (final q in questions)
          q.path == null ? q.withPath('$questionCollection/${newDocumentId()}') : q,
      ];

  List<Map<String, dynamic>> _questionWrites(List<QuestionDefinition> questions) => [
        for (final q in questions)
          {
            'update': {
              'name': _name(q.path!),
              'fields': encodeFields(q.toDocument()),
            },
            'updateMask': {'fieldPaths': questionFields},
          },
      ];

  Map<String, dynamic> _questionnaireWrite(
    String id,
    String title,
    List<QuestionDefinition> questions, {
    required bool mustExist,
  }) =>
      {
        'update': {
          'name': _name('$questionnaireCollection/$id'),
          'fields': {
            'title': {'stringValue': title.trim()},
            'questions': {
              'arrayValue': {
                'values': [
                  for (final q in questions) {'referenceValue': _name(q.path!)},
                ],
              },
            },
          },
        },
        // Only these two: anything else on the document is left as it was.
        'updateMask': {
          'fieldPaths': ['title', 'questions'],
        },
        // Create must not clobber an existing document, and update must not
        // resurrect one deleted in the meantime.
        'currentDocument': {'exists': mustExist},
      };

  Future<void> _commit(List<Map<String, dynamic>> writes) async {
    await _send(() => _http.post(
          _url('$_documents:commit'),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({'writes': writes}),
        ));
  }

  /// Field maps keyed by relative document path. Missing documents are absent.
  Future<Map<String, Map<String, dynamic>>> _batchGet(List<String> paths) async {
    if (paths.isEmpty) return const {};
    final body = await _send(() => _http.post(
          _url('$_documents:batchGet'),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({
            'documents': [for (final path in paths.toSet()) _name(path)],
          }),
        ));

    final result = <String, Map<String, dynamic>>{};
    for (final entry in body as List<dynamic>) {
      final found = (entry as Map<String, dynamic>)['found'] as Map<String, dynamic>?;
      if (found == null) continue;
      result[_relative(found['name'] as String)] =
          decodeFields(found['fields'] as Map<String, dynamic>?);
    }
    return result;
  }

  QuestionDefinition _question(Map<String, dynamic> fields, {String? path}) {
    try {
      return QuestionDefinition.fromJson({...fields, 'path': ?path});
    } on FormatException catch (e) {
      throw ApiError(
        code: 'unreadable_question',
        message: '${path ?? 'An inline question'} cannot be edited here: ${e.message}',
        status: 422,
      );
    }
  }

  Future<Object?> _send(Future<http.Response> Function() request) async =>
      _decode(await request());

  Object? _decode(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.body.isEmpty ? null : jsonDecode(response.body);
    }
    if (response.statusCode == 404) {
      // From a commit, this is the update precondition: the questionnaire was
      // deleted between loading it and saving it.
      throw const ApiError(
        code: 'questionnaire_not_found',
        message: 'That questionnaire no longer exists.',
        status: 404,
      );
    }
    throw FirestoreException(response.statusCode, _errorMessage(response.body));
  }

  static String _errorMessage(String body) {
    try {
      final error = (jsonDecode(body) as Map<String, dynamic>)['error'];
      return (error as Map<String, dynamic>)['message'] as String;
    } catch (_) {
      return body;
    }
  }

  String _string(Object? value) => value is String ? value : '';

  /// Decodes Firestore's typed values into plain Dart: strings, numbers,
  /// lists, maps, and [FirestoreRef] for references, relative to the database.
  Map<String, dynamic> decodeFields(Map<String, dynamic>? fields) => {
        for (final entry in (fields ?? const <String, dynamic>{}).entries)
          entry.key: _decodeValue(entry.value as Map<String, dynamic>),
      };

  Object? _decodeValue(Map<String, dynamic> value) {
    if (value.containsKey('stringValue')) return value['stringValue'];
    if (value.containsKey('referenceValue')) {
      return FirestoreRef(_relative(value['referenceValue'] as String));
    }
    if (value.containsKey('arrayValue')) {
      final values = (value['arrayValue'] as Map<String, dynamic>)['values'] as List?;
      return [for (final v in values ?? const []) _decodeValue(v as Map<String, dynamic>)];
    }
    if (value.containsKey('mapValue')) {
      return decodeFields(
        (value['mapValue'] as Map<String, dynamic>)['fields'] as Map<String, dynamic>?,
      );
    }
    if (value.containsKey('integerValue')) return int.tryParse('${value['integerValue']}');
    if (value.containsKey('doubleValue')) return (value['doubleValue'] as num).toDouble();
    if (value.containsKey('booleanValue')) return value['booleanValue'];
    if (value.containsKey('timestampValue')) return value['timestampValue'];
    return null;
  }

  /// Encodes the strings and string lists a question document holds.
  static Map<String, dynamic> encodeFields(Map<String, dynamic> fields) => {
        for (final entry in fields.entries) entry.key: _encodeValue(entry.value),
      };

  static Map<String, dynamic> _encodeValue(Object? value) => switch (value) {
        String() => {'stringValue': value},
        List() => {
            'arrayValue': {
              'values': [for (final v in value) _encodeValue(v)],
            },
          },
        null => {'nullValue': null},
        _ => throw ArgumentError('Cannot encode ${value.runtimeType} for Firestore.'),
      };
}

/// A Firestore reference, as a path relative to the database's documents.
class FirestoreRef {
  const FirestoreRef(this.path);

  final String path;

  @override
  bool operator ==(Object other) => other is FirestoreRef && other.path == path;

  @override
  int get hashCode => path.hashCode;

  @override
  String toString() => 'FirestoreRef($path)';
}
