import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

const project = 'my-project';
const docs = 'projects/$project/databases/(default)/documents';

Map<String, dynamic> str(String s) => {'stringValue': s};

/// Records every request and answers from [respond].
class Recorder {
  Recorder(this.respond);

  final http.Response Function(http.Request request) respond;
  final List<http.Request> requests = [];

  late final client = MockClient((request) async {
    requests.add(request);
    return respond(request);
  });

  Map<String, dynamic> bodyOf(int i) => jsonDecode(requests[i].body) as Map<String, dynamic>;

  /// The single write of commit request [i].
  Map<String, dynamic> writeOf(int i) =>
      (bodyOf(i)['writes'] as List<dynamic>).single as Map<String, dynamic>;
}

http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

final now = DateTime.utc(2026, 12, 18, 19, 30);

/// A stored article document, as Firestore returns it.
Map<String, dynamic> articleDoc(
  String id, {
  String title = 'Vitamin D',
  bool published = false,
  String? updatedAt,
  List<Map<String, dynamic>> blocks = const [],
}) =>
    {
      'name': '$docs/news_articles/$id',
      'fields': {
        'title': str(title),
        'css': str('p { color: green; }'),
        'blocks': {
          'arrayValue': {'values': blocks},
        },
        'published': {'booleanValue': published},
        'created_at': {'timestampValue': '2026-12-01T09:00:00Z'},
        'updated_at': {'timestampValue': ?updatedAt},
      },
    };

Map<String, dynamic> blockValue(Map<String, dynamic> fields) => {
      'mapValue': {'fields': fields},
    };

void main() {
  FirestoreNewsStore storeFor(Recorder recorder) => FirestoreNewsStore(
        client: recorder.client,
        projectId: project,
        clock: () => now,
        random: Random(1),
      );

  group('create', () {
    test('writes every field with both timestamps, and refuses to overwrite', () async {
      final recorder = Recorder((_) => json({'writeResults': []}));

      final created = await storeFor(recorder).create(const NewsArticleDraft(
        title: ' Vitamin D ',
        css: 'h1 { color: green; }',
        blocks: [
          NewsBlock(tag: 'h1', text: 'text'),
          NewsBlock(tag: 'div', className: 'callout', text: 'text'),
          NewsBlock(tag: 'img', src: 'https://example.com/sun.png'),
        ],
      ));

      expect(recorder.requests.single.url.path, '/v1/$docs:commit');
      final write = recorder.writeOf(0);
      final update = write['update'] as Map<String, dynamic>;
      expect(update['name'], '$docs/news_articles/${created.id}');
      expect(write['currentDocument'], {'exists': false});
      expect(write.containsKey('updateMask'), isFalse);

      final fields = update['fields'] as Map<String, dynamic>;
      expect(fields['title'], str('Vitamin D'));
      expect(fields['css'], str('h1 { color: green; }'));
      expect(fields['published'], {'booleanValue': false});
      expect(fields['created_at'], {'timestampValue': '2026-12-18T19:30:00.000Z'});
      expect(fields['updated_at'], fields['created_at']);
      expect(fields['blocks'], {
        'arrayValue': {
          'values': [
            blockValue({'tag': str('h1'), 'text': str('text')}),
            blockValue({'tag': str('div'), 'class_name': str('callout'), 'text': str('text')}),
            blockValue({'tag': str('img'), 'src': str('https://example.com/sun.png')}),
          ],
        },
      });

      expect(created.id, hasLength(20));
      expect(created.title, 'Vitamin D');
      expect(created.createdAt, now);
      expect(created.blocks, hasLength(3));
    });
  });

  group('update', () {
    test('masks out created_at, requires the document, and reads it back', () async {
      final recorder = Recorder((request) => request.method == 'POST'
          ? json({'writeResults': []})
          : json(articleDoc('abc', title: 'Vitamin D v2', updatedAt: '2026-12-18T19:30:00Z')));

      final updated = await storeFor(recorder).update(
        'abc',
        const NewsArticleDraft(title: 'Vitamin D v2', published: true),
      );

      final write = recorder.writeOf(0);
      expect(write['currentDocument'], {'exists': true});
      expect(write['updateMask'], {'fieldPaths': FirestoreNewsStore.editedFields});
      expect(FirestoreNewsStore.editedFields, isNot(contains('created_at')));
      final fields = (write['update'] as Map<String, dynamic>)['fields'] as Map<String, dynamic>;
      expect(fields.containsKey('created_at'), isFalse);
      expect(fields['published'], {'booleanValue': true});

      expect(recorder.requests[1].method, 'GET');
      expect(updated.title, 'Vitamin D v2');
      expect(updated.createdAt, DateTime.utc(2026, 12, 1, 9));
    });

    test('an article deleted in the meantime is a 404, not a resurrection', () async {
      final recorder = Recorder((_) => json({
            'error': {'code': 404, 'message': 'no entity to update'},
          }, 404));

      expect(
        () => storeFor(recorder).update('abc', const NewsArticleDraft(title: 'x')),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'news_not_found')),
      );
    });
  });

  group('get', () {
    test('decodes every field, including class names and images', () async {
      final recorder = Recorder((_) => json(articleDoc(
            'abc',
            published: true,
            updatedAt: '2026-12-18T10:00:00Z',
            blocks: [
              blockValue({'tag': str('p'), 'text': str('Hello')}),
              blockValue({'tag': str('div'), 'class_name': str('callout'), 'text': str('Note')}),
              blockValue({'tag': str('img'), 'src': str('https://example.com/a.png')}),
            ],
          )));

      final article = await storeFor(recorder).get('abc');

      expect(recorder.requests.single.url.path, '/v1/$docs/news_articles/abc');
      expect(article!.id, 'abc');
      expect(article.css, 'p { color: green; }');
      expect(article.published, isTrue);
      expect(article.updatedAt, DateTime.utc(2026, 12, 18, 10));
      expect(article.blocks, const [
        NewsBlock(tag: 'p', text: 'Hello'),
        NewsBlock(tag: 'div', className: 'callout', text: 'Note'),
        NewsBlock(tag: 'img', src: 'https://example.com/a.png'),
      ]);
    });

    test('is null when the document does not exist', () async {
      final recorder = Recorder((_) => json({
            'error': {'code': 404},
          }, 404));

      expect(await storeFor(recorder).get('missing'), isNull);
    });

    test('a hand-edited document with odd fields still loads', () async {
      final recorder = Recorder((_) => json({
            'name': '$docs/news_articles/abc',
            'fields': {
              'title': {'integerValue': '3'},
              'blocks': {
                'arrayValue': {
                  'values': [str('not a block'), blockValue({'tag': str('p')})],
                },
              },
            },
          }));

      final article = await storeFor(recorder).get('abc');

      expect(article!.title, '');
      expect(article.published, isFalse);
      expect(article.blocks, const [NewsBlock(tag: 'p')]);
    });
  });

  group('list', () {
    test('asks only for the list fields, pages, and sorts newest edit first', () async {
      final recorder = Recorder((request) {
        if (request.url.queryParameters['pageToken'] == null) {
          return json({
            'documents': [
              articleDoc('old', title: 'Old', updatedAt: '2026-12-01T00:00:00Z'),
              articleDoc('undated', title: 'Undated'),
            ],
            'nextPageToken': 'p2',
          });
        }
        return json({
          'documents': [
            articleDoc('new', title: 'New', published: true, updatedAt: '2026-12-18T00:00:00Z'),
          ],
        });
      });

      final list = await storeFor(recorder).list();

      expect(recorder.requests, hasLength(2));
      expect(
        recorder.requests.first.url.queryParametersAll['mask.fieldPaths'],
        ['title', 'published', 'updated_at'],
      );
      expect([for (final a in list) a.title], ['New', 'Old', 'Undated']);
      expect(list.first.published, isTrue);
    });
  });

  test('delete commits a delete of the document', () async {
    final recorder = Recorder((_) => json({'writeResults': []}));

    await storeFor(recorder).delete('abc');

    expect(recorder.writeOf(0), {'delete': '$docs/news_articles/abc'});
  });

  test('other Firestore failures surface as FirestoreException', () async {
    final recorder = Recorder((_) => json({
          'error': {'code': 403, 'message': 'Missing or insufficient permissions.'},
        }, 403));

    expect(
      () => storeFor(recorder).list(),
      throwsA(isA<FirestoreException>()
          .having((e) => e.message, 'message', contains('insufficient permissions'))),
    );
  });
}
