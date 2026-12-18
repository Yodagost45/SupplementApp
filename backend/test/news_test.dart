import 'dart:convert';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Keeps articles in memory and records every write.
class MemoryNewsStore implements NewsStore {
  final Map<String, NewsArticle> saved = {};
  final List<String> writes = [];
  var _next = 0;

  @override
  Future<List<NewsArticleSummary>> list() async => [
        for (final a in saved.values)
          NewsArticleSummary(id: a.id, title: a.title, published: a.published),
      ];

  @override
  Future<NewsArticle?> get(String id) async => saved[id];

  @override
  Future<NewsArticle> create(NewsArticleDraft draft) async {
    writes.add('create');
    final id = 'n${_next++}';
    return saved[id] = _article(id, draft);
  }

  @override
  Future<NewsArticle> update(String id, NewsArticleDraft draft) async {
    writes.add('update $id');
    return saved[id] = _article(id, draft);
  }

  @override
  Future<void> delete(String id) async {
    writes.add('delete $id');
    saved.remove(id);
  }

  NewsArticle _article(String id, NewsArticleDraft draft) => NewsArticle(
        id: id,
        title: draft.title.trim(),
        css: draft.css,
        blocks: draft.blocks,
        published: draft.published,
      );
}

/// Treats the bearer token as the uid, so tests can pick who is calling.
class FakeVerifier implements FirebaseTokenVerifier {
  @override
  Future<String> verify(String token) async => token;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const adminUid = 'admin-uid';
const subscriberUid = 'subscriber-uid';

Map<String, dynamic> draftJson({
  String title = 'Vitamin D in winter',
  String css = 'p { color: green; }',
  List<NewsBlock> blocks = const [
    NewsBlock(tag: 'h1', text: 'Vitamin D in winter'),
    NewsBlock(tag: 'div', className: 'callout', text: 'text'),
  ],
  bool published = false,
}) =>
    NewsArticleDraft(title: title, css: css, blocks: blocks, published: published).toJson();

void main() {
  late MemoryNewsStore store;
  late Handler handler;

  setUp(() {
    store = MemoryNewsStore();
    final config = AppConfig.fromEnv(Env({
      'FIREBASE_PROJECT_ID': 'my-project',
      'ANTHROPIC_API_KEY': 'sk-ant-123',
      'VOYAGE_API_KEY': 'pa-123',
      'ALLOWED_ORIGINS': 'http://localhost:3000',
    }));
    handler = createHandler(
      config: config,
      verifier: FakeVerifier(),
      anthropic: AnthropicClient(apiKey: 'sk-ant-123'),
      voyage: VoyageClient(apiKey: 'pa-123'),
      store: ChromaStore(baseUrl: Uri.parse('http://127.0.0.1:9')),
      questionnaires: const UnconfiguredQuestionnaireStore(),
      news: store,
      accountTypes: InMemoryAccountTypeStore({
        adminUid: AccountType.admin,
        subscriberUid: AccountType.subscriber,
      }),
    );
  });

  Future<Response> send(
    String method,
    String path, {
    Object? body,
    String uid = adminUid,
  }) async =>
      handler(Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: {'authorization': 'Bearer $uid'},
        body: body == null ? null : jsonEncode(body),
      ));

  Future<Map<String, dynamic>> bodyOf(Response response) async =>
      jsonDecode(await response.readAsString()) as Map<String, dynamic>;

  group('admin gating', () {
    for (final uid in [subscriberUid, 'basic-uid']) {
      for (final route in [
        ('GET', '/news'),
        ('POST', '/news'),
        ('GET', '/news/n0'),
        ('PUT', '/news/n0'),
        ('DELETE', '/news/n0'),
      ]) {
        test('${route.$1} ${route.$2} is refused to $uid', () async {
          store.saved['n0'] = const NewsArticle(id: 'n0', title: 'Draft');

          final response = await send(
            route.$1,
            route.$2,
            body: route.$1 == 'GET' || route.$1 == 'DELETE' ? null : draftJson(),
            uid: uid,
          );

          expect(response.statusCode, 403);
          expect(store.writes, isEmpty);
          expect(store.saved.keys, ['n0']);
        });
      }
    }
  });

  group('GET /news', () {
    test('lists drafts and published articles', () async {
      store.saved['n0'] = const NewsArticle(id: 'n0', title: 'Draft');
      store.saved['n1'] = const NewsArticle(id: 'n1', title: 'Live', published: true);

      final response = await send('GET', '/news');
      final body = NewsListResponse.fromJson(await bodyOf(response));

      expect(response.statusCode, 200);
      expect([for (final a in body.articles) (a.title, a.published)], [
        ('Draft', false),
        ('Live', true),
      ]);
    });
  });

  group('POST /news', () {
    test('creates the article and returns it', () async {
      final response = await send('POST', '/news', body: draftJson(title: ' Vitamin D '));
      final body = NewsArticle.fromJson(await bodyOf(response));

      expect(response.statusCode, 201);
      expect(body.id, 'n0');
      expect(body.title, 'Vitamin D');
      expect(body.css, 'p { color: green; }');
      expect(body.blocks.last, const NewsBlock(tag: 'div', className: 'callout', text: 'text'));
      expect(store.writes, ['create']);
    });

    test('accepts an empty article, as "New article" creates one', () async {
      final response = await send('POST', '/news', body: {'title': 'Empty'});

      expect(response.statusCode, 201);
      expect(NewsArticle.fromJson(await bodyOf(response)).blocks, isEmpty);
    });

    test('rejects an invalid article and says why', () async {
      final response = await send('POST', '/news', body: draftJson(
        title: ' ',
        blocks: const [NewsBlock(tag: 'script', text: 'alert(1)')],
      ));
      final body = await bodyOf(response);

      expect(response.statusCode, 400);
      expect(body['code'], 'invalid_article');
      expect(body['message'], contains('needs a title'));
      expect(body['message'], contains('Block 1:'));
      expect(store.writes, isEmpty);
    });

    test('rejects an image that is not https', () async {
      final response = await send('POST', '/news', body: draftJson(blocks: const [
        NewsBlock(tag: 'img', src: 'http://example.com/a.png'),
      ]));

      expect(response.statusCode, 400);
      expect((await bodyOf(response))['code'], 'invalid_article');
    });

    test('rejects a body that is not an article', () async {
      for (final body in <Object>[
        ['not', 'a', 'map'],
        {'title': 'x', 'blocks': 'nope'},
        {'title': 'x', 'published': 'yes'},
      ]) {
        final response = await send('POST', '/news', body: body);

        expect(response.statusCode, 400, reason: '$body');
        expect((await bodyOf(response))['code'], 'invalid_body', reason: '$body');
      }
      expect(store.writes, isEmpty);
    });

    test('refuses an oversized body', () async {
      final response = await send('POST', '/news', body: {
        'title': 'Huge',
        'css': 'x' * (600 * 1024),
      });

      expect(response.statusCode, 413);
      expect(store.writes, isEmpty);
    });
  });

  group('GET /news/<id>', () {
    test('returns a draft to an admin', () async {
      store.saved['n0'] = const NewsArticle(
        id: 'n0',
        title: 'Draft',
        css: 'h1 {}',
        blocks: [NewsBlock(tag: 'h1', text: 'text')],
      );

      final response = await send('GET', '/news/n0');
      final body = NewsArticle.fromJson(await bodyOf(response));

      expect(response.statusCode, 200);
      expect(body.css, 'h1 {}');
      expect(body.blocks.single.tag, 'h1');
    });

    test('is a 404 for an unknown id and a 400 for a malformed one', () async {
      expect((await send('GET', '/news/missing')).statusCode, 404);
      expect((await send('GET', '/news/a.b')).statusCode, 400);
    });
  });

  group('PUT /news/<id>', () {
    setUp(() => store.saved['n0'] = const NewsArticle(id: 'n0', title: 'Draft'));

    test('replaces the article and can publish it', () async {
      final response = await send('PUT', '/news/n0', body: draftJson(published: true));
      final body = NewsArticle.fromJson(await bodyOf(response));

      expect(response.statusCode, 200);
      expect(body.published, isTrue);
      expect(body.blocks, hasLength(2));
      expect(store.writes, ['update n0']);
    });

    test('does not create an article that does not exist', () async {
      final response = await send('PUT', '/news/missing', body: draftJson());

      expect(response.statusCode, 404);
      expect(store.writes, isEmpty);
    });

    test('validates before looking the article up', () async {
      final response = await send('PUT', '/news/n0', body: draftJson(title: ''));

      expect(response.statusCode, 400);
      expect(store.writes, isEmpty);
    });
  });

  group('DELETE /news/<id>', () {
    test('removes the article', () async {
      store.saved['n0'] = const NewsArticle(id: 'n0', title: 'Draft');

      final response = await send('DELETE', '/news/n0');

      expect(response.statusCode, 200);
      expect(await bodyOf(response), {'id': 'n0', 'title': 'Draft'});
      expect(store.saved, isEmpty);
    });

    test('is a 404 for an unknown id', () async {
      expect((await send('DELETE', '/news/missing')).statusCode, 404);
      expect(store.writes, isEmpty);
    });
  });

  test('an unconfigured store answers 503 with what to set up', () async {
    final unconfigured = createHandler(
      config: AppConfig.fromEnv(Env({
        'FIREBASE_PROJECT_ID': 'my-project',
        'ANTHROPIC_API_KEY': 'sk-ant-123',
        'VOYAGE_API_KEY': 'pa-123',
        'ALLOWED_ORIGINS': 'http://localhost:3000',
      })),
      verifier: FakeVerifier(),
      anthropic: AnthropicClient(apiKey: 'sk-ant-123'),
      voyage: VoyageClient(apiKey: 'pa-123'),
      store: ChromaStore(baseUrl: Uri.parse('http://127.0.0.1:9')),
      questionnaires: const UnconfiguredQuestionnaireStore(),
      news: const UnconfiguredNewsStore(),
      accountTypes: InMemoryAccountTypeStore({adminUid: AccountType.admin}),
    );

    final response = await unconfigured(Request(
      'GET',
      Uri.parse('http://localhost/news'),
      headers: {'authorization': 'Bearer $adminUid'},
    ));

    expect(response.statusCode, 503);
    expect(await response.readAsString(), contains('GOOGLE_APPLICATION_CREDENTIALS'));
  });
}
