import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Records what ingest handed the store, so the test can assert on it without
/// a running Chroma.
class RecordingStore implements VectorStore {
  final List<Map<String, Object?>> writes = [];
  final List<String> deletes = [];

  @override
  Future<void> replaceFile({
    required String fileId,
    required String fileName,
    required int fileBytes,
    required String uploadedBy,
    required List<Chunk> chunks,
    required List<List<double>> embeddings,
    required DateTime ingestedAt,
  }) async {
    writes.add({
      'uploadedBy': uploadedBy,
      'fileId': fileId,
      'fileName': fileName,
      'fileBytes': fileBytes,
      'chunks': chunks,
      'embeddings': embeddings,
      'ingestedAt': ingestedAt,
    });
  }

  @override
  Future<void> deleteFile(String fileId) async {
    deletes.add(fileId);
  }

  @override
  Future<List<RetrievedChunk>> search({
    required List<double> embedding,
    int nResults = 8,
    List<String>? fileIds,
  }) async =>
      const [];


  @override
  Future<List<FileSummary>> listFiles() async => const [];

  @override
  Future<FileSummary?> findFile(String fileId) async => null;

  @override
  Future<void> ping() async {}
}

const _boundary = 'testboundary';

/// Builds a multipart/form-data request the way a browser would.
Request multipartRequest({
  required String fieldName,
  required String fileName,
  required String content,
  String contentType = 'text/markdown',
  String uid = 'user-1',
  List<int>? rawBytes,
}) {
  final head = utf8.encode(
    '--$_boundary\r\n'
    'content-disposition: form-data; name="$fieldName"; filename="$fileName"\r\n'
    'content-type: $contentType\r\n'
    '\r\n',
  );
  final tail = utf8.encode('\r\n--$_boundary--\r\n');
  final body = [...head, ...(rawBytes ?? utf8.encode(content)), ...tail];

  return Request(
    'POST',
    Uri.parse('http://localhost/ingest'),
    headers: {'content-type': 'multipart/form-data; boundary=$_boundary'},
    body: body,
    context: {'uid': uid},
  );
}

/// A Voyage that returns a distinct constant vector per input.
VoyageClient fakeVoyage({void Function(List<String> inputs)? onEmbed}) {
  return VoyageClient(
    apiKey: 'pa-test',
    httpClient: MockClient((request) async {
      final inputs = ((jsonDecode(request.body) as Map)['input'] as List).cast<String>();
      onEmbed?.call(inputs);
      return http.Response(
        jsonEncode({
          'data': [
            for (var i = 0; i < inputs.length; i++)
              {
                'index': i,
                'embedding': [i.toDouble(), 0.0, 0.0, 0.0],
              },
          ],
        }),
        200,
      );
    }),
  );
}

Future<Map<String, dynamic>> bodyOf(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

void main() {
  late RecordingStore store;
  late Handler handler;

  Handler build({int maxUploadBytes = 1024 * 1024, VoyageClient? voyage}) => ingestHandler(
        voyage: voyage ?? fakeVoyage(),
        store: store,
        maxUploadBytes: maxUploadBytes,
        clock: () => DateTime.utc(2026, 8, 26, 12),
      );

  setUp(() {
    store = RecordingStore();
    handler = build();
  });

  test('indexes a markdown upload and reports the chunk count', () async {
    final response = await handler(multipartRequest(
      fieldName: 'file',
      fileName: 'supplements.md',
      content: '# Magnesium\n\nGlycinate absorbs well.\n\n# Zinc\n\nTake with food.',
    ));
    final body = await bodyOf(response);

    expect(response.statusCode, 200);
    expect(body['status'], 'ready');
    expect(body['chunkCount'], greaterThan(0));
    expect(body['fileId'], isA<String>());

    expect(store.writes, hasLength(1));
    final write = store.writes.single;
    expect(write['uploadedBy'], 'user-1');
    expect(write['fileName'], 'supplements.md');
    expect((write['chunks'] as List), hasLength(body['chunkCount']));
    expect((write['embeddings'] as List), hasLength(body['chunkCount']));
    expect(write['ingestedAt'], DateTime.utc(2026, 8, 26, 12));
  });

  test('embeds exactly the chunk texts that get stored', () async {
    List<String>? embedded;
    handler = build(voyage: fakeVoyage(onEmbed: (inputs) => embedded = inputs));

    await handler(multipartRequest(
      fieldName: 'file',
      fileName: 'notes.md',
      content: List.generate(200, (i) => 'Paragraph $i about dosing.').join('\n\n'),
    ));

    final chunks = (store.writes.single['chunks'] as List).cast<Chunk>();
    expect(embedded, [for (final chunk in chunks) chunk.text]);
  });

  test('the same file name always yields the same id', () async {
    // This is what makes a re-upload replace rather than duplicate.
    await handler(multipartRequest(fieldName: 'file', fileName: 'a.md', content: 'first'));
    await handler(multipartRequest(fieldName: 'file', fileName: 'a.md', content: 'rewritten'));

    expect(store.writes[0]['fileId'], store.writes[1]['fileId']);
  });

  test('the id ignores which admin uploaded it', () async {
    // The corpus is shared: Magnesium.txt is one canonical document, so two
    // admins uploading the same name must collide rather than fork.
    await handler(multipartRequest(
      fieldName: 'file',
      fileName: 'a.md',
      content: 'mine',
      uid: 'admin-1',
    ));
    await handler(multipartRequest(
      fieldName: 'file',
      fileName: 'a.md',
      content: 'theirs',
      uid: 'admin-2',
    ));

    expect(store.writes[0]['fileId'], store.writes[1]['fileId']);
    expect(store.writes[0]['uploadedBy'], 'admin-1');
    expect(store.writes[1]['uploadedBy'], 'admin-2');
  });

  group('rejections', () {
    test('throws expected_multipart for a JSON body', () async {
      await expectLater(
        handler(Request(
          'POST',
          Uri.parse('http://localhost/ingest'),
          headers: {'content-type': 'application/json'},
          body: '{}',
          context: {'uid': 'user-1'},
        )),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'expected_multipart')
            .having((e) => e.status, 'status', 415)),
      );
    });

    test('throws missing_file_field when the part is named something else', () async {
      await expectLater(
        handler(multipartRequest(
          fieldName: 'document',
          fileName: 'notes.md',
          content: 'hello',
        )),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'missing_file_field')),
      );
    });

    test('throws unsupported_media for a PDF', () async {
      await expectLater(
        handler(multipartRequest(
          fieldName: 'file',
          fileName: 'paper.pdf',
          content: '%PDF-1.7',
          contentType: 'application/pdf',
        )),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'unsupported_media')
            .having((e) => e.status, 'status', 415)),
      );
      expect(store.writes, isEmpty);
    });

    test('throws file_too_large before buffering the whole upload', () async {
      handler = build(maxUploadBytes: 100);

      await expectLater(
        handler(multipartRequest(
          fieldName: 'file',
          fileName: 'big.txt',
          content: 'x' * 5000,
          contentType: 'text/plain',
        )),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'file_too_large')
            .having((e) => e.status, 'status', 413)),
      );
      expect(store.writes, isEmpty);
    });

    test('throws empty_document for a whitespace-only file', () async {
      await expectLater(
        handler(multipartRequest(
          fieldName: 'file',
          fileName: 'blank.txt',
          content: '   \n\n  ',
          contentType: 'text/plain',
        )),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'empty_document')),
      );
    });

    test('nothing is stored when embedding fails', () async {
      handler = build(
        voyage: VoyageClient(
          apiKey: 'pa-test',
          maxAttempts: 1,
          httpClient: MockClient((_) async => http.Response('{"detail":"nope"}', 400)),
        ),
      );

      await expectLater(
        handler(multipartRequest(fieldName: 'file', fileName: 'a.md', content: 'hello')),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'embedding_failed')),
      );
      expect(store.writes, isEmpty);
    });
  });
}
