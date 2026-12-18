import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:rag_contracts/rag_contracts.dart';

import 'firestore_questionnaire_store.dart' show FirestoreException;
import 'news_store.dart';

/// [NewsStore] over the Firestore REST API, written with a service account
/// like `FirestoreQuestionnaireStore`, which is what lets it write a
/// collection the app may only read.
///
/// Documents use snake_case field names, as the rest of the project's
/// Firestore data does:
///
/// ```
/// news_articles/{id}
///   title: string
///   css: string
///   blocks: [{tag, class_name?, text?, src?}]
///   published: bool
///   created_at, updated_at: timestamp
/// ```
class FirestoreNewsStore implements NewsStore {
  FirestoreNewsStore({
    required http.Client client,
    required String projectId,
    DateTime Function()? clock,
    Random? random,
  })  : _http = client,
        _documents = 'projects/$projectId/databases/(default)/documents',
        _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure();

  static const collection = 'news_articles';

  /// Everything an edit replaces. `created_at` is deliberately absent, so an
  /// update keeps it, and any field this editor does not know is left alone.
  static const editedFields = ['title', 'css', 'blocks', 'published', 'updated_at'];

  final http.Client _http;
  final String _documents;
  final DateTime Function() _clock;
  final Random _random;

  Uri _url(String suffix, [Map<String, dynamic>? query]) =>
      Uri.https('firestore.googleapis.com', '/v1/$suffix', query);

  String _name(String id) => '$_documents/$collection/$id';

  @override
  Future<List<NewsArticleSummary>> list() async {
    final summaries = <NewsArticleSummary>[];
    String? pageToken;
    do {
      final url = _url('$_documents/$collection', {
        'pageSize': '300',
        // Only what the list shows: the CSS and body can be tens of KB each.
        'mask.fieldPaths': ['title', 'published', 'updated_at'],
        'pageToken': ?pageToken,
      });
      final body = await _send(() => _http.get(url)) as Map<String, dynamic>;

      for (final doc in (body['documents'] as List<dynamic>? ?? const [])) {
        final article = _article(doc as Map<String, dynamic>);
        summaries.add(NewsArticleSummary(
          id: article.id,
          title: article.title,
          published: article.published,
          updatedAt: article.updatedAt,
        ));
      }
      pageToken = body['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);

    // Newest edit first; articles with no date sink to the bottom.
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    summaries.sort((a, b) => (b.updatedAt ?? epoch).compareTo(a.updatedAt ?? epoch));
    return summaries;
  }

  @override
  Future<NewsArticle?> get(String id) async {
    final response = await _http.get(_url(_name(id)));
    if (response.statusCode == 404) return null;
    return _article(_decode(response) as Map<String, dynamic>);
  }

  @override
  Future<NewsArticle> create(NewsArticleDraft draft) async {
    final id = newDocumentId();
    final now = _clock().toUtc();
    await _commit({
      'update': {
        'name': _name(id),
        'fields': {
          ..._draftFields(draft),
          'created_at': {'timestampValue': now.toIso8601String()},
          'updated_at': {'timestampValue': now.toIso8601String()},
        },
      },
      // Never overwrite an existing article, however unlikely the id clash.
      'currentDocument': {'exists': false},
    });
    return _saved(id, draft, createdAt: now, updatedAt: now);
  }

  @override
  Future<NewsArticle> update(String id, NewsArticleDraft draft) async {
    final now = _clock().toUtc();
    await _commit({
      'update': {
        'name': _name(id),
        'fields': {
          ..._draftFields(draft),
          'updated_at': {'timestampValue': now.toIso8601String()},
        },
      },
      'updateMask': {'fieldPaths': editedFields},
      // Must not bring back an article deleted since the editor loaded it.
      'currentDocument': {'exists': true},
    });
    // Read back for created_at, which this write leaves untouched.
    final saved = await get(id);
    return saved ?? _saved(id, draft, updatedAt: now);
  }

  @override
  Future<void> delete(String id) => _commit({'delete': _name(id)});

  /// 20 characters of `[A-Za-z0-9]`, the same form the Firestore SDKs use.
  String newDocumentId() {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    return String.fromCharCodes(
      List.generate(20, (_) => alphabet.codeUnitAt(_random.nextInt(alphabet.length))),
    );
  }

  NewsArticle _saved(
    String id,
    NewsArticleDraft draft, {
    DateTime? createdAt,
    DateTime? updatedAt,
  }) =>
      NewsArticle(
        id: id,
        title: draft.title.trim(),
        css: draft.css,
        blocks: draft.blocks,
        published: draft.published,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

  static Map<String, dynamic> _draftFields(NewsArticleDraft draft) => {
        'title': {'stringValue': draft.title.trim()},
        'css': {'stringValue': draft.css},
        'blocks': {
          'arrayValue': {
            'values': [for (final block in draft.blocks) encodeBlock(block)],
          },
        },
        'published': {'booleanValue': draft.published},
      };

  /// A block as a Firestore map value. Only the fields it has are written.
  static Map<String, dynamic> encodeBlock(NewsBlock block) => {
        'mapValue': {
          'fields': {
            'tag': {'stringValue': block.tag},
            if (block.className case final className?)
              'class_name': {'stringValue': className},
            if (!block.isImage) 'text': {'stringValue': block.text},
            if (block.src case final src?) 'src': {'stringValue': src},
          },
        },
      };

  NewsArticle _article(Map<String, dynamic> doc) {
    final fields = doc['fields'] as Map<String, dynamic>? ?? const {};
    final rawBlocks = _array(fields['blocks']);
    return NewsArticle(
      id: (doc['name'] as String).split('/').last,
      title: _string(fields['title']) ?? '',
      css: _string(fields['css']) ?? '',
      blocks: [
        for (final value in rawBlocks)
          if (_map(value) case final block?)
            NewsBlock(
              tag: _string(block['tag']) ?? '',
              className: _string(block['class_name']),
              text: _string(block['text']) ?? '',
              src: _string(block['src']),
            ),
      ],
      published: _bool(fields['published']),
      createdAt: _timestamp(fields['created_at']),
      updatedAt: _timestamp(fields['updated_at']),
    );
  }

  Future<void> _commit(Map<String, dynamic> write) async {
    await _send(() => _http.post(
          _url('$_documents:commit'),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({
            'writes': [write],
          }),
        ));
  }

  Future<Object?> _send(Future<http.Response> Function() request) async =>
      _decode(await request());

  Object? _decode(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.body.isEmpty ? null : jsonDecode(response.body);
    }
    if (response.statusCode == 404) {
      // From a commit, the update precondition failed: the article was
      // deleted between loading it and saving it.
      throw const ApiError(
        code: 'news_not_found',
        message: 'That article no longer exists.',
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

  // Firestore typed values. Anything of the wrong type reads as missing, so a
  // hand-edited document still opens in the editor.

  static String? _string(Object? value) {
    final s = value is Map ? value['stringValue'] : null;
    return s is String && s.isNotEmpty ? s : null;
  }

  static bool _bool(Object? value) => value is Map && value['booleanValue'] == true;

  static DateTime? _timestamp(Object? value) {
    final s = value is Map ? value['timestampValue'] : null;
    return s is String ? DateTime.tryParse(s) : null;
  }

  static List<dynamic> _array(Object? value) {
    final array = value is Map ? value['arrayValue'] : null;
    final values = array is Map ? array['values'] : null;
    return values is List ? values : const [];
  }

  static Map<String, dynamic>? _map(Object? value) {
    final map = value is Map ? value['mapValue'] : null;
    final fields = map is Map ? map['fields'] : null;
    return fields is Map<String, dynamic> ? fields : null;
  }
}
