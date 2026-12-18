import 'package:rag_contracts/rag_contracts.dart';

/// Where news articles live: `news_articles/{id}` documents.
///
/// Readers load published articles straight from Firestore; only admin writes
/// come through here, so this is the one place they can be validated.
abstract interface class NewsStore {
  /// Every article, drafts included, most recently edited first.
  Future<List<NewsArticleSummary>> list();

  /// Null when no article has [id].
  Future<NewsArticle?> get(String id);

  /// Saves a new article and stamps its created and updated times.
  Future<NewsArticle> create(NewsArticleDraft draft);

  /// Replaces everything the admin edits and stamps the updated time. The
  /// created time is kept.
  Future<NewsArticle> update(String id, NewsArticleDraft draft);

  Future<void> delete(String id);
}

/// Stands in when the backend has no Firestore credentials, like
/// `UnconfiguredQuestionnaireStore`: every call is a 503 that says what to
/// configure, and the rest of the server keeps working.
class UnconfiguredNewsStore implements NewsStore {
  const UnconfiguredNewsStore();

  static const error = ApiError(
    code: 'news_unavailable',
    message: 'News editing is not set up on the server. Set '
        'GOOGLE_APPLICATION_CREDENTIALS in backend/.env to a Firebase '
        'service-account key file and restart the backend.',
    status: 503,
  );

  @override
  Future<List<NewsArticleSummary>> list() => throw error;

  @override
  Future<NewsArticle?> get(String id) => throw error;

  @override
  Future<NewsArticle> create(NewsArticleDraft draft) => throw error;

  @override
  Future<NewsArticle> update(String id, NewsArticleDraft draft) => throw error;

  @override
  Future<void> delete(String id) => throw error;
}
