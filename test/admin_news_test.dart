import 'dart:convert';

import 'package:firebase_auth_flutterfire_ui/news/default_css.dart';
import 'package:firebase_auth_flutterfire_ui/screens/admin_news_screen.dart';
import 'package:firebase_auth_flutterfire_ui/services/rag_api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_contracts/rag_contracts.dart';

/// A fake backend holding articles in memory and recording every request.
class FakeNewsBackend {
  FakeNewsBackend(List<NewsArticle> articles) {
    for (final a in articles) {
      saved[a.id] = a;
    }
  }

  final Map<String, NewsArticle> saved = {};
  final List<String> requests = [];
  ApiError? failWith;
  var _next = 0;

  late final api = RagApiClient(
    baseUrl: Uri.parse('http://backend.test'),
    httpClient: MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (failWith case final error?) {
        return http.Response(jsonEncode(error.toJson()), error.status ?? 500);
      }
      final segments = request.url.pathSegments;
      final id = segments.length > 1 ? segments[1] : null;
      switch (request.method) {
        case 'GET' when id == null:
          return _json(NewsListResponse(articles: [
            for (final a in saved.values)
              NewsArticleSummary(
                id: a.id,
                title: a.title,
                published: a.published,
                updatedAt: a.updatedAt,
              ),
          ]).toJson());
        case 'GET':
          final article = saved[id];
          return article == null
              ? http.Response('{"code":"news_not_found","message":"Gone."}', 404)
              : _json(article.toJson());
        case 'POST':
          final draft = NewsArticleDraft.fromJson(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          final article = NewsArticle(
            id: 'new${_next++}',
            title: draft.title,
            css: draft.css,
            blocks: draft.blocks,
          );
          saved[article.id] = article;
          return _json(article.toJson(), 201);
        case 'DELETE':
          final article = saved.remove(id)!;
          return _json({'id': id, 'title': article.title});
      }
      return http.Response('{}', 500);
    }),
    idTokenProvider: () async => 'token',
  );

  http.Response _json(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
}

final now = DateTime(2026, 12, 18, 20);

Future<void> pumpList(WidgetTester tester, FakeNewsBackend backend) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: AdminNewsScreen(api: backend.api, now: () => now),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists every article with its status and last edit', (tester) async {
    final backend = FakeNewsBackend([
      NewsArticle(id: 'a', title: 'Vitamin D in winter', published: true, updatedAt: now),
      NewsArticle(
        id: 'b',
        title: 'Magnesium myths',
        updatedAt: DateTime(2026, 12, 1, 9),
      ),
    ]);

    await pumpList(tester, backend);

    expect(find.text('Vitamin D in winter'), findsOneWidget);
    expect(find.text('Magnesium myths'), findsOneWidget);
    expect(find.text('Published'), findsOneWidget);
    expect(find.text('Draft'), findsOneWidget);
    expect(find.text('Edited today'), findsOneWidget);
    expect(find.text('Edited 1 Dec 2026'), findsOneWidget);
  });

  testWidgets('says so when there are no articles yet', (tester) async {
    await pumpList(tester, FakeNewsBackend([]));

    expect(find.textContaining('No articles yet'), findsOneWidget);
  });

  testWidgets('shows a refusal from the backend with a retry', (tester) async {
    final backend = FakeNewsBackend([])
      ..failWith = const ApiError(
        code: 'not_admin',
        message: 'This action is restricted to administrators.',
        status: 403,
      );

    await pumpList(tester, backend);

    expect(find.text('This action is restricted to administrators.'), findsOneWidget);
    backend.failWith = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No articles yet'), findsOneWidget);
  });

  testWidgets('New article asks for a title, creates it with the default CSS, then opens it',
      (tester) async {
    final backend = FakeNewsBackend([]);
    await pumpList(tester, backend);

    await tester.tap(find.text('New article'));
    await tester.pumpAndSettle();
    final create = find.widgetWithText(FilledButton, 'Create');
    expect(tester.widget<FilledButton>(create).onPressed, isNull, reason: 'no title yet');

    await tester.enterText(find.byType(TextField), '  Omega-3 basics  ');
    await tester.pump();
    await tester.tap(create);
    await tester.pumpAndSettle();

    expect(backend.saved.values.single.title, 'Omega-3 basics');
    expect(backend.saved.values.single.css, kDefaultNewsCss);
    // The editor stub opened on the new article.
    expect(find.textContaining('The editor is coming next.'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Omega-3 basics'), findsOneWidget, reason: 'list reloads on return');
  });

  testWidgets('cancelling New article creates nothing', (tester) async {
    final backend = FakeNewsBackend([]);
    await pumpList(tester, backend);

    await tester.tap(find.text('New article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(backend.requests.where((r) => r.startsWith('POST')), isEmpty);
  });

  testWidgets('tapping an article opens it in the editor', (tester) async {
    final backend = FakeNewsBackend([const NewsArticle(id: 'a', title: 'Vitamin D')]);
    await pumpList(tester, backend);

    await tester.tap(find.text('Vitamin D'));
    await tester.pumpAndSettle();

    expect(backend.requests, contains('GET /news/a'));
    expect(find.textContaining('The editor is coming next.'), findsOneWidget);
  });

  testWidgets('delete asks first, and only deletes on confirm', (tester) async {
    final backend = FakeNewsBackend([
      const NewsArticle(id: 'a', title: 'Vitamin D', published: true),
    ]);
    await pumpList(tester, backend);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete "Vitamin D"?'), findsOneWidget);
    expect(find.textContaining('Readers will no longer see'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(backend.saved, isNotEmpty);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(backend.saved, isEmpty);
    expect(find.text('"Vitamin D" deleted.'), findsOneWidget);
    expect(find.textContaining('No articles yet'), findsOneWidget);
  });

  test('describeEditDate', () {
    expect(describeEditDate(DateTime(2026, 12, 18, 1), now), 'today');
    expect(describeEditDate(DateTime(2026, 12, 17, 23), now), 'yesterday');
    expect(describeEditDate(DateTime(2025, 3, 4), now), '4 Mar 2025');
  });
}
