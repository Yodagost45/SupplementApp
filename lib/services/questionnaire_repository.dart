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

/// Loads a questionnaire's questions, in order.
///
/// Each question map carries its id under `_question_id`: the referenced
/// document's id, or `inline_<index>` for a question stored inline. Saved
/// answers are keyed by that id, so anything that matches answers back to
/// questions must load them through here.
typedef QuestionnaireQuestionsLoader = Future<List<Map<String, dynamic>>> Function(
    String questionnaireId);

Future<List<Map<String, dynamic>>> fetchQuestionnaireQuestions(String questionaire_ID) async {
  print('[_questions] Fetching questionaire: $questionaire_ID');
  try {
    final data = await FirebaseFirestore.instance
        .collection('Questionaire')
        .doc(questionaire_ID)
        .get();
    print('[_questions] Firestore .get() succeeded. exists=${data.exists}');

    if (!data.exists) {
      print(
          '[_questions] WARNING: document does not exist for id "$questionaire_ID"');
      return <Map<String, dynamic>>[];
    }

    final raw = data['questions'];
    print('[_questions] raw "questions" field runtimeType=${raw.runtimeType}');
    print('[_questions] raw value: $raw');

    if (raw == null) {
      print('[_questions] WARNING: "questions" field is null');
      return <Map<String, dynamic>>[];
    }
    if (raw is! List) {
      print(
          '[_questions] ERROR: "questions" is not a List, it is ${raw.runtimeType}');
      return <Map<String, dynamic>>[];
    }

    final results = <Map<String, dynamic>>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      print(
          '[_questions] item[$i] runtimeType=${item.runtimeType}');

      if (item is DocumentReference) {
        print('[_questions] item[$i] is a DocumentReference -> ${item.path}');
        final refSnap = await item.get();
        if (!refSnap.exists) {
          print(
              '[_questions] WARNING: referenced doc ${item.path} does not exist, skipping');
          continue;
        }
        final refData = refSnap.data();
        if (refData is Map) {
          final map = Map<String, dynamic>.from(refData);
          map['_question_id'] = refSnap.id;
          results.add(map);
        } else {
          print(
              '[_questions] WARNING: referenced doc ${item.path} data is not a Map (got ${refData.runtimeType}), skipping');
        }
      } else if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        map['_question_id'] ??= 'inline_$i';
        results.add(map);
      } else {
        print(
            '[_questions] WARNING: unexpected item type ${item.runtimeType} at index $i, skipping');
      }
    }

    print('[_questions] Loaded ${results.length} question(s) successfully');
    return results;
  } catch (e, st) {
    print('[_questions] FAILED: $e');
    print(st);
    rethrow;
  }
}

