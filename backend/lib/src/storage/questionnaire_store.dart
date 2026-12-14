import 'package:rag_contracts/rag_contracts.dart';

/// Where questionnaires live: `Questionaire/{id}` documents whose `questions`
/// array references one document per question.
///
/// The app reads questionnaires straight from Firestore; only admin writes
/// come through here, so this is the one place they can be validated.
abstract interface class QuestionnaireStore {
  /// Every questionnaire, ordered by title.
  Future<List<QuestionnaireSummary>> list();

  /// Null when no questionnaire has [id].
  Future<QuestionnaireDetail?> get(String id);

  /// Writes the questionnaire and a new document for each question in one
  /// atomic commit, so a failure never leaves half a questionnaire behind.
  Future<QuestionnaireDetail> create(QuestionnaireDraft draft);

  /// Replaces the title and question list, rewriting each question in place.
  ///
  /// A question with a `path` keeps its document, so answers already given to
  /// it still point at the right question. A question without one gets a new
  /// document. A question dropped from the list keeps its document too: past
  /// answers refer to it by id, and without it they cannot be read.
  Future<QuestionnaireDetail> update(String id, QuestionnaireDraft draft);

  /// Removes the questionnaire document. Its question documents are kept, for
  /// the same reason [update] keeps dropped ones.
  Future<void> delete(String id);
}

/// Stands in when the backend has no Firestore credentials.
///
/// Every call fails with a 503 that says what to configure, rather than the
/// server refusing to boot: corpus curation and recommendations do not need
/// Firestore, and should keep working while this is being set up.
class UnconfiguredQuestionnaireStore implements QuestionnaireStore {
  const UnconfiguredQuestionnaireStore();

  static const error = ApiError(
    code: 'questionnaires_unavailable',
    message: 'Questionnaire editing is not set up on the server. Set '
        'GOOGLE_APPLICATION_CREDENTIALS in backend/.env to a Firebase '
        'service-account key file and restart the backend.',
    status: 503,
  );

  @override
  Future<List<QuestionnaireSummary>> list() => throw error;

  @override
  Future<QuestionnaireDetail?> get(String id) => throw error;

  @override
  Future<QuestionnaireDetail> create(QuestionnaireDraft draft) => throw error;

  @override
  Future<QuestionnaireDetail> update(String id, QuestionnaireDraft draft) => throw error;

  @override
  Future<void> delete(String id) => throw error;
}
