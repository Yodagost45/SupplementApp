import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../models/question_response.dart';
import 'questionnaire_repository.dart';
import 'rag_api_client.dart';

/// Writes answers to `questionaire_results`, one document per question.
///
/// Injectable so the questionnaire screen can be tested without Firestore.
typedef AnswersSaver =
    Future<void> Function({
      required String userId,
      required String questionnaireId,
      required Map<String, QuestionResponse> answers,
    });

/// The rules allow creating result documents but never updating them, so a
/// second save adds new documents rather than overwriting. Readers take the
/// newest answer per question — see [latestStoredAnswers].
Future<void> saveAnswersToFirestore({
  required String userId,
  required String questionnaireId,
  required Map<String, QuestionResponse> answers,
}) async {
  final db = FirebaseFirestore.instance;
  final batch = db.batch();
  final results = db.collection('questionaire_results');

  for (final MapEntry(key: questionId, value: response) in answers.entries) {
    batch.set(results.doc(), {
      'questionaire_ID': questionnaireId,
      'questionaire_question_ID': questionId,
      'timestamp': FieldValue.serverTimestamp(),
      'user_ID': userId,
      // String, List<String> or num depending on the question type — a
      // ranking is stored as an ordered array so the order survives.
      'user_answer': response.value,
      // Only Number carries a unit, and it is the unit that was on screen
      // when the answer was given. Nothing is converted, so without this the
      // number is ambiguous.
      if (response.unit != null) 'user_answer_unit': response.unit,
    });
  }

  await batch.commit();
}

/// One saved answer as it sits in `questionaire_results`.
class StoredAnswer {
  const StoredAnswer({
    required this.questionnaireId,
    required this.questionId,
    required this.response,
    this.savedAt,
  });

  final String questionnaireId;
  final String questionId;
  final QuestionResponse response;

  /// Null while a server timestamp is still pending, which only happens for
  /// a write made moments ago — so null counts as newest.
  final DateTime? savedAt;

  /// Rebuilds the response from whatever shape was stored. Returns null for a
  /// document whose answer is missing or of a type no question produces.
  static StoredAnswer? fromFirestore(Map<String, dynamic> data) {
    final questionnaireId = data['questionaire_ID'];
    final questionId = data['questionaire_question_ID'];
    if (questionnaireId is! String || questionId is! String) return null;

    final unit = data['user_answer_unit'];
    final response = switch (data['user_answer']) {
      final String text => QuestionResponse.text(text),
      final List<dynamic> order => QuestionResponse.ranking([for (final o in order) '$o']),
      final num number => QuestionResponse.number(number, unit is String ? unit : null),
      _ => null,
    };
    if (response == null || !response.isAnswered) return null;

    final timestamp = data['timestamp'];
    return StoredAnswer(
      questionnaireId: questionnaireId,
      questionId: questionId,
      response: response,
      savedAt: timestamp is Timestamp ? timestamp.toDate() : null,
    );
  }
}

/// Keeps only the newest answer to each question of each questionnaire.
///
/// Returned as questionnaire id → question id → response.
Map<String, Map<String, QuestionResponse>> latestStoredAnswers(Iterable<StoredAnswer> answers) {
  final newest = <(String, String), StoredAnswer>{};
  for (final answer in answers) {
    final key = (answer.questionnaireId, answer.questionId);
    final current = newest[key];
    if (current == null || _isNewer(answer.savedAt, current.savedAt)) {
      newest[key] = answer;
    }
  }

  final grouped = <String, Map<String, QuestionResponse>>{};
  for (final answer in newest.values) {
    (grouped[answer.questionnaireId] ??= {})[answer.questionId] = answer.response;
  }
  return grouped;
}

bool _isNewer(DateTime? candidate, DateTime? current) {
  if (candidate == null) return current != null;
  if (current == null) return false;
  return candidate.isAfter(current);
}

/// Every saved answer of one user, newest per question.
typedef SavedAnswersLoader =
    Future<Map<String, Map<String, QuestionResponse>>> Function(String userId);

Future<Map<String, Map<String, QuestionResponse>>> fetchSavedAnswers(String userId) async {
  // Filtered on user_ID because the rules only let a user read their own
  // results, and a query that could return anyone else's is refused whole.
  // Not ordered server-side: that would need a composite index.
  final snapshot = await FirebaseFirestore.instance
      .collection('questionaire_results')
      .where('user_ID', isEqualTo: userId)
      .get();

  return latestStoredAnswers([
    for (final doc in snapshot.docs) ?StoredAnswer.fromFirestore(doc.data()),
  ]);
}

/// Sent as the questionnaire id of a recommendation built from every active
/// questionnaire. The backend does not look it up.
const combinedQuestionnaireId = 'all-active';

/// The ids of every questionnaire still offered to users.
typedef ActiveQuestionnaireIdsLoader = Future<Set<String>> Function();

/// Active means still listed on the home page — the same list, so results
/// from a deleted questionnaire can never sneak into a recommendation.
Future<Set<String>> fetchActiveQuestionnaireIds() async => {
  for (final q in await fetchQuestionnaires()) q.id,
};

/// Pairs saved answers with their questions, in questionnaire order, ready to
/// send for a recommendation.
///
/// Only questionnaires in [activeIds] count, and within them only questions
/// still attached: an answer to a question that has since been removed is
/// dropped, since it no longer reflects what the questionnaire asks. A
/// questionnaire that fails to load is skipped rather than failing the rest.
Future<List<QuestionAnswer>> buildAnswersForRecommendation(
  Map<String, Map<String, QuestionResponse>> saved, {
  required Set<String> activeIds,
  QuestionnaireQuestionsLoader loadQuestions = fetchQuestionnaireQuestions,
}) async {
  final answers = <QuestionAnswer>[];
  final questionnaireIds = saved.keys.where(activeIds.contains).toList()..sort();
  for (final questionnaireId in questionnaireIds) {
    final List<Map<String, dynamic>> questions;
    try {
      questions = await loadQuestions(questionnaireId);
    } catch (e) {
      print('[SavedAnswers] skipping questionnaire $questionnaireId: $e');
      continue;
    }
    final responses = saved[questionnaireId]!;
    for (final question in questions) {
      final response = responses[question['_question_id']];
      if (response != null) answers.add(toQuestionAnswer(question, response));
    }
  }
  return answers;
}

/// Everything a combined recommendation needs to read, injectable as a unit
/// so screens can be tested without Firestore.
class CombinedAnswerSources {
  const CombinedAnswerSources({
    this.loadSavedAnswers = fetchSavedAnswers,
    this.loadActiveIds = fetchActiveQuestionnaireIds,
    this.loadQuestions = fetchQuestionnaireQuestions,
  });

  final SavedAnswersLoader loadSavedAnswers;
  final ActiveQuestionnaireIdsLoader loadActiveIds;
  final QuestionnaireQuestionsLoader loadQuestions;

  /// The user's most recent answer to every question of every active
  /// questionnaire, as one request.
  ///
  /// [justSaved] holds answers written moments ago for one questionnaire.
  /// They replace what was read back for it, so the result never depends on
  /// whether the read already sees that write.
  Future<RecommendationRequest> build(
    String userId, {
    (String questionnaireId, Map<String, QuestionResponse> answers)? justSaved,
  }) async {
    final (saved, activeIds) = await (loadSavedAnswers(userId), loadActiveIds()).wait;
    if (justSaved case (final id, final answers)) {
      saved[id] = {...?saved[id], ...answers};
    }
    return RecommendationRequest(
      questionnaireId: combinedQuestionnaireId,
      answers: await buildAnswersForRecommendation(
        saved,
        activeIds: activeIds,
        loadQuestions: loadQuestions,
      ),
    );
  }
}
