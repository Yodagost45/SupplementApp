import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:rag_contracts/rag_contracts.dart';

/// Loads a questionnaire's display title.
///
/// Injectable so screens can be tested without Firestore; production passes
/// [fetchQuestionnaireTitle].
typedef QuestionnaireTitleLoader = Future<String?> Function(String questionnaireId);

/// Reads `title` from `Questionaire/{id}`.
///
/// Returns null rather than throwing when the document or the field is
/// missing: a questionnaire without a title is still answerable, so the caller
/// falls back to generic wording instead of blocking on it.
Future<String?> fetchQuestionnaireTitle(String questionnaireId) async {
  final snapshot = await FirebaseFirestore.instance
      .collection('Questionaire')
      .doc(questionnaireId)
      .get();

  if (!snapshot.exists) return null;

  final title = snapshot.data()?['title'];
  if (title is! String) return null;

  final trimmed = title.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Loads every questionnaire a user can take.
typedef QuestionnaireListLoader = Future<List<QuestionnaireSummary>> Function();

/// Reads every `Questionaire` document, ordered by title.
///
/// Read straight from Firestore rather than through the backend: the list is
/// for every signed-in user, while the backend's `/questionnaires` is the
/// admin-only editing API.
Future<List<QuestionnaireSummary>> fetchQuestionnaires() async {
  final snapshot = await FirebaseFirestore.instance.collection('Questionaire').get();

  final questionnaires = [
    for (final doc in snapshot.docs)
      QuestionnaireSummary(
        id: doc.id,
        title: switch (doc.data()['title']) {
          final String title => title.trim(),
          _ => '',
        },
        questionCount: switch (doc.data()['questions']) {
          final List<dynamic> questions => questions.length,
          _ => 0,
        },
      ),
  ];
  questionnaires.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  return questionnaires;
}
