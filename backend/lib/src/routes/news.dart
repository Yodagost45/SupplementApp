import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../responses.dart';
import '../storage/news_store.dart';

/// Real articles are a few KB. This leaves plenty of room while keeping a
/// stray upload from tying up the server, and stays well under Firestore's
/// 1 MiB document limit.
const _maxBodyBytes = 512 * 1024;

/// Firestore auto ids, and anything a person would plausibly type. Rejects
/// `/`, `.` and `..`, which would address a different document entirely.
final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// `GET /news` — every article, drafts included, newest edit first.
Handler listNewsHandler({required NewsStore store}) {
  return (Request request) async {
    final articles = await store.list();
    return jsonResponse(200, NewsListResponse(articles: articles).toJson());
  };
}

/// `GET /news/<id>` — one article with its CSS and body.
Future<Response> Function(Request, String) getNewsHandler({required NewsStore store}) {
  return (Request request, String id) async {
    final article = await _existing(store, id);
    return jsonResponse(200, article.toJson());
  };
}

/// `POST /news` — creates an article.
Handler createNewsHandler({required NewsStore store}) {
  return (Request request) async {
    final draft = await _readDraft(request);
    final created = await store.create(draft);
    return jsonResponse(201, created.toJson());
  };
}

/// `PUT /news/<id>` — replaces the title, CSS, body and published flag.
Future<Response> Function(Request, String) updateNewsHandler({required NewsStore store}) {
  return (Request request, String id) async {
    final draft = await _readDraft(request);
    await _existing(store, id);
    final updated = await store.update(id, draft);
    return jsonResponse(200, updated.toJson());
  };
}

/// `DELETE /news/<id>` — removes the article.
Future<Response> Function(Request, String) deleteNewsHandler({required NewsStore store}) {
  return (Request request, String id) async {
    final existing = await _existing(store, id);
    await store.delete(id);
    return jsonResponse(200, {'id': id, 'title': existing.title});
  };
}

/// Looks before acting, so a wrong id is a 404 rather than a silent success
/// (Firestore happily "deletes" a document that was never there).
Future<NewsArticle> _existing(NewsStore store, String id) async {
  if (!_idPattern.hasMatch(id)) {
    throw const ApiError(
      code: 'invalid_news_id',
      message: 'That is not a valid article id.',
      status: 400,
    );
  }
  final article = await store.get(id);
  if (article == null) {
    throw ApiError(
      code: 'news_not_found',
      message: 'There is no article "$id".',
      status: 404,
    );
  }
  return article;
}

Future<NewsArticleDraft> _readDraft(Request request) async {
  final length = request.contentLength;
  if (length != null && length > _maxBodyBytes) throw _tooLarge;

  final body = await request.readAsString();
  if (utf8.encode(body).length > _maxBodyBytes) throw _tooLarge;

  final NewsArticleDraft draft;
  try {
    draft = NewsArticleDraft.fromJson(jsonDecode(body) as Map<String, dynamic>);
  } on FormatException catch (e) {
    throw ApiError(code: 'invalid_body', message: e.message, status: 400);
  } on TypeError {
    throw const ApiError(
      code: 'invalid_body',
      message: 'Expected {"title": String, "css": String, "blocks": [block, …], '
          '"published": bool}.',
      status: 400,
    );
  }

  // The app checks the same rules before sending; this is what holds for a
  // client that does not.
  final problems = draft.problems();
  if (problems.isNotEmpty) {
    throw ApiError(
      code: 'invalid_article',
      message: problems.join('\n'),
      status: 400,
    );
  }
  return draft;
}

const _tooLarge = ApiError(
  code: 'body_too_large',
  message: 'An article may be at most $_maxBodyBytes bytes.',
  status: 413,
);
