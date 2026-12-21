import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:rag_contracts/rag_contracts.dart';

import '../models/question_response.dart';
import 'streaming_http_client.dart';

/// Where the backend lives. Override at build time:
///
///     flutter run --dart-define=API_BASE_URL=https://api.example.com
const apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://localhost:8080',
);

/// Talks to the RAG backend on behalf of the signed-in user.
///
/// Every request carries the Firebase ID token; the backend verifies it and
/// decides what the caller may do. Nothing here decides authorisation — the
/// app only asks [me] what it is allowed to show.
class RagApiClient {
  RagApiClient({
    Uri? baseUrl,
    http.Client? httpClient,
    Future<String?> Function()? idTokenProvider,
  })  : baseUrl = baseUrl ?? Uri.parse(apiBaseUrl),
        _http = httpClient ?? createStreamingHttpClient(),
        _idToken = idTokenProvider ?? _firebaseIdToken;

  final Uri baseUrl;
  final http.Client _http;
  final Future<String?> Function() _idToken;

  static Future<String?> _firebaseIdToken() async {
    final user = FirebaseAuth.instance.currentUser;
    // Cached until roughly five minutes before expiry, then refreshed, so
    // calling this per request is cheap.
    return user?.getIdToken();
  }

  Future<Map<String, String>> _headers({bool json = false}) async {
    final token = await _idToken();
    if (token == null) {
      throw const ApiError(
        code: 'not_signed_in',
        message: 'You need to be signed in to do that.',
        status: 401,
      );
    }
    return {
      'authorization': 'Bearer $token',
      if (json) 'content-type': 'application/json',
    };
  }

  /// Who the backend thinks we are, and whether we may curate the corpus.
  Future<MeResponse> me() async {
    final response = await _http.get(baseUrl.resolve('/me'), headers: await _headers());
    return MeResponse.fromJson(_decode(response));
  }

  /// The shared corpus. Admin only — a normal user gets `not_admin`.
  Future<FileListResponse> listFiles() async {
    final response = await _http.get(baseUrl.resolve('/files'), headers: await _headers());
    return FileListResponse.fromJson(_decode(response));
  }

  /// Adds a document to the corpus. Admin only.
  Future<IngestResponse> uploadFile({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final request = http.MultipartRequest('POST', baseUrl.resolve('/ingest'))
      ..headers.addAll(await _headers())
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));

    final response = await http.Response.fromStream(await _http.send(request));
    return IngestResponse.fromJson(_decode(response));
  }

  /// Removes a document from the corpus. Admin only.
  Future<void> deleteFile(String fileId) async {
    final response = await _http.delete(
      baseUrl.resolve('/files/$fileId'),
      headers: await _headers(),
    );
    _decode(response);
  }

  /// Every questionnaire, by title. Admin only.
  Future<QuestionnaireListResponse> listQuestionnaires() async {
    final response = await _http.get(
      baseUrl.resolve('/questionnaires'),
      headers: await _headers(),
    );
    return QuestionnaireListResponse.fromJson(_decode(response));
  }

  /// One questionnaire with every question, ready to edit. Admin only.
  Future<QuestionnaireDetail> getQuestionnaire(String id) async {
    final response = await _http.get(
      baseUrl.resolve('/questionnaires/${Uri.encodeComponent(id)}'),
      headers: await _headers(),
    );
    return QuestionnaireDetail.fromJson(_decode(response));
  }

  /// Creates a questionnaire. Admin only.
  Future<QuestionnaireDetail> createQuestionnaire(QuestionnaireDraft draft) async {
    final response = await _http.post(
      baseUrl.resolve('/questionnaires'),
      headers: await _headers(json: true),
      body: jsonEncode(draft.toJson()),
    );
    return QuestionnaireDetail.fromJson(_decode(response));
  }

  /// Replaces a questionnaire's title and questions. Admin only.
  Future<QuestionnaireDetail> updateQuestionnaire(
    String id,
    QuestionnaireDraft draft,
  ) async {
    final response = await _http.put(
      baseUrl.resolve('/questionnaires/${Uri.encodeComponent(id)}'),
      headers: await _headers(json: true),
      body: jsonEncode(draft.toJson()),
    );
    return QuestionnaireDetail.fromJson(_decode(response));
  }

  /// Removes a questionnaire. Answers already given to it are kept. Admin only.
  Future<void> deleteQuestionnaire(String id) async {
    final response = await _http.delete(
      baseUrl.resolve('/questionnaires/${Uri.encodeComponent(id)}'),
      headers: await _headers(),
    );
    _decode(response);
  }

  /// Every news article, drafts included, newest edit first. Admin only.
  Future<NewsListResponse> listNews() async {
    final response = await _http.get(
      baseUrl.resolve('/news'),
      headers: await _headers(),
    );
    return NewsListResponse.fromJson(_decode(response));
  }

  /// One article with its CSS and body, ready to edit. Admin only.
  Future<NewsArticle> getNews(String id) async {
    final response = await _http.get(
      baseUrl.resolve('/news/${Uri.encodeComponent(id)}'),
      headers: await _headers(),
    );
    return NewsArticle.fromJson(_decode(response));
  }

  /// Creates an article. Admin only.
  Future<NewsArticle> createNews(NewsArticleDraft draft) async {
    final response = await _http.post(
      baseUrl.resolve('/news'),
      headers: await _headers(json: true),
      body: jsonEncode(draft.toJson()),
    );
    return NewsArticle.fromJson(_decode(response));
  }

  /// Replaces an article's title, CSS, body and published flag. Admin only.
  Future<NewsArticle> updateNews(String id, NewsArticleDraft draft) async {
    final response = await _http.put(
      baseUrl.resolve('/news/${Uri.encodeComponent(id)}'),
      headers: await _headers(json: true),
      body: jsonEncode(draft.toJson()),
    );
    return NewsArticle.fromJson(_decode(response));
  }

  /// Removes an article. Admin only.
  Future<void> deleteNews(String id) async {
    final response = await _http.delete(
      baseUrl.resolve('/news/${Uri.encodeComponent(id)}'),
      headers: await _headers(),
    );
    _decode(response);
  }

  /// Streams the analysis of a completed questionnaire.
  ///
  /// Runs for tens of seconds and emits progress along the way, so the caller
  /// should render [ToolStartEvent] rather than a bare spinner. Cancelling the
  /// subscription aborts the request, which tells the backend to stop.
  Stream<AgentEvent> recommend(RecommendationRequest request) async* {
    final httpRequest = http.Request('POST', baseUrl.resolve('/recommend'))
      ..headers.addAll(await _headers(json: true))
      ..body = jsonEncode(request.toJson());

    final response = await _http.send(httpRequest);

    if (response.statusCode != 200) {
      // Validation failures happen before the stream opens, so they arrive as
      // a normal JSON error body.
      final body = await response.stream.bytesToString();
      throw _errorFrom(body, response.statusCode);
    }

    await for (final line
        in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      // Keepalive comments start with ':' and carry nothing.
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty) continue;

      yield AgentEvent.fromJson(jsonDecode(payload) as Map<String, dynamic>);
    }
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return const {};
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw _errorFrom(response.body, response.statusCode);
  }

  /// Every non-2xx body from the backend shares the [ApiError] shape, but a
  /// proxy or a crash might not — fall back to something readable rather than
  /// throwing a decode error over the top of the real failure.
  ApiError _errorFrom(String body, int status) {
    try {
      return ApiError.fromJson(jsonDecode(body) as Map<String, dynamic>, status: status);
    } catch (_) {
      return ApiError(
        code: 'unexpected_response',
        message: 'The server returned HTTP $status.',
        status: status,
      );
    }
  }

  void close() => _http.close();
}

/// Turns a questionnaire question and its answer into the wire type.
///
/// Each question type has context that is stored separately from the answer
/// and is needed to read it: a slider's scale ends (`left_text`/`right_text`),
/// a ranking's order, a number's unit. All of it has to travel, or the model
/// receives something ambiguous — see [QuestionAnswer.describeAnswer].
QuestionAnswer toQuestionAnswer(Map<String, dynamic> question, QuestionResponse response) {
  final order = response.order;
  return QuestionAnswer(
    question: question['question'] as String? ?? '',
    questionType: question['question_type'] as String? ?? 'Text input',
    answer: response.asText,
    scaleLow: question['left_text'] as String?,
    scaleHigh: question['right_text'] as String?,
    rankedAnswers: order == null ? null : List<String>.from(order),
    unit: response.unit,
  );
}
