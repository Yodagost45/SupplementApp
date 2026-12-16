import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../responses.dart';
import '../storage/questionnaire_store.dart';

/// Generous for a questionnaire — a hundred questions with long answer lists
/// is a few tens of KB — and small enough that a stray upload cannot tie up
/// the server.
const _maxBodyBytes = 256 * 1024;

/// Firestore auto ids, and anything a person would plausibly type. Rejects
/// `/`, `.` and `..`, which would address a different document entirely.
final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// `GET /questionnaires` — every questionnaire, by title.
Handler listQuestionnairesHandler({required QuestionnaireStore store}) {
  return (Request request) async {
    final questionnaires = await store.list();
    return jsonResponse(
      200,
      QuestionnaireListResponse(questionnaires: questionnaires).toJson(),
    );
  };
}

/// `GET /questionnaires/<id>` — one questionnaire with all its questions.
Future<Response> Function(Request, String) getQuestionnaireHandler({
  required QuestionnaireStore store,
}) {
  return (Request request, String id) async {
    final questionnaire = await _existing(store, id);
    return jsonResponse(200, questionnaire.toJson());
  };
}

/// `POST /questionnaires` — creates a questionnaire and its questions.
Handler createQuestionnaireHandler({required QuestionnaireStore store}) {
  return (Request request) async {
    final draft = await _readDraft(request);

    // A new questionnaire gets new question documents. Accepting a path here
    // would let it adopt — and then rewrite — another questionnaire's question.
    if (draft.questions.any((q) => q.path != null)) {
      throw const ApiError(
        code: 'invalid_questionnaire',
        message: 'Questions in a new questionnaire must not carry a path.',
        status: 400,
      );
    }

    final created = await store.create(draft);
    return jsonResponse(201, created.toJson());
  };
}

/// `PUT /questionnaires/<id>` — replaces the title and question list.
Future<Response> Function(Request, String) updateQuestionnaireHandler({
  required QuestionnaireStore store,
}) {
  return (Request request, String id) async {
    final draft = await _readDraft(request);
    final existing = await _existing(store, id);

    // A path may only name a question this questionnaire already has. That
    // keeps an edit from overwriting some other document, and from silently
    // sharing one question between two questionnaires.
    final own = {for (final q in existing.questions) ?q.path};
    final seen = <String>{};
    for (final q in draft.questions) {
      final path = q.path;
      if (path == null) continue;
      if (!own.contains(path)) {
        throw ApiError(
          code: 'invalid_questionnaire',
          message: '$path is not one of this questionnaire\'s questions.',
          status: 400,
        );
      }
      if (!seen.add(path)) {
        throw ApiError(
          code: 'invalid_questionnaire',
          message: '$path appears more than once.',
          status: 400,
        );
      }
    }

    final updated = await store.update(id, draft);
    return jsonResponse(200, updated.toJson());
  };
}

/// `DELETE /questionnaires/<id>` — removes the questionnaire.
///
/// Its question documents stay, so answers already given remain readable.
Future<Response> Function(Request, String) deleteQuestionnaireHandler({
  required QuestionnaireStore store,
}) {
  return (Request request, String id) async {
    final existing = await _existing(store, id);
    await store.delete(id);
    return jsonResponse(200, {'id': id, 'title': existing.title});
  };
}

/// Looks before acting, so a wrong id is a 404 rather than a silent success
/// (Firestore happily "deletes" a document that was never there).
Future<QuestionnaireDetail> _existing(QuestionnaireStore store, String id) async {
  if (!_idPattern.hasMatch(id)) {
    throw const ApiError(
      code: 'invalid_questionnaire_id',
      message: 'That is not a valid questionnaire id.',
      status: 400,
    );
  }
  final questionnaire = await store.get(id);
  if (questionnaire == null) {
    throw ApiError(
      code: 'questionnaire_not_found',
      message: 'There is no questionnaire "$id".',
      status: 404,
    );
  }
  return questionnaire;
}

Future<QuestionnaireDraft> _readDraft(Request request) async {
  final length = request.contentLength;
  if (length != null && length > _maxBodyBytes) throw _tooLarge;

  final body = await request.readAsString();
  if (utf8.encode(body).length > _maxBodyBytes) throw _tooLarge;

  final QuestionnaireDraft draft;
  try {
    draft = QuestionnaireDraft.fromJson(jsonDecode(body) as Map<String, dynamic>);
  } on FormatException catch (e) {
    throw ApiError(code: 'invalid_body', message: e.message, status: 400);
  } on TypeError {
    throw const ApiError(
      code: 'invalid_body',
      message: 'Expected {"title": String, "questions": [question, …]}.',
      status: 400,
    );
  }

  // The app checks the same rules before sending; this is what holds for a
  // client that does not.
  final problems = draft.problems();
  if (problems.isNotEmpty) {
    throw ApiError(
      code: 'invalid_questionnaire',
      message: problems.join('\n'),
      status: 400,
    );
  }
  return draft;
}

const _tooLarge = ApiError(
  code: 'body_too_large',
  message: 'A questionnaire may be at most $_maxBodyBytes bytes.',
  status: 413,
);
