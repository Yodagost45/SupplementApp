// Dev smoke test for the phase 2 pipeline.
//
// Drives the real ingest handler with real Voyage and Chroma, using a
// synthetic uid so it does not need a Firebase ID token. Auth is the one layer
// this skips; it is covered by test/middleware_test.dart and by curl.
//
//   dart run tool/ingest_files.dart ../*.txt
//
// Everything it writes belongs to the uid below, so it never mixes with a real
// user's documents. Pass --clean to delete them again afterwards.
import 'dart:convert';
import 'dart:io';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

const devUserId = 'dev-smoke-test';
const boundary = 'devsmokeboundary';

Future<void> main(List<String> args) async {
  final clean = args.contains('--clean');
  final paths = _positional(args);
  if (paths.isEmpty) {
    stderr.writeln('usage: dart run tool/ingest_files.dart [--clean] <file>...');
    exitCode = 64;
    return;
  }

  final config = AppConfig.fromEnv(Env.load(path: '.env'));
  if (config.voyageApiKey.contains('placeholder')) {
    stderr.writeln('VOYAGE_API_KEY is still a placeholder in backend/.env.');
    exitCode = 78;
    return;
  }

  // Voyage's free tier (no payment method) allows 3 requests and 10k tokens a
  // minute, and one file is one request. Pace the run to stay inside that
  // instead of relying on retries to absorb it.
  final pace = Duration(seconds: int.tryParse(_option(args, '--pace') ?? '') ?? 21);

  final voyage = VoyageClient(
    apiKey: config.voyageApiKey,
    model: config.voyageModel,
    outputDimension: config.embeddingDimension,
    maxAttempts: 4,
  );
  final store = ChromaStore(
    baseUrl: config.chromaUrl,
    token: config.chromaToken,
    collectionName: config.chromaCollection,
  );

  stdout.writeln('chroma     : ${config.chromaUrl} (${config.chromaCollection})');
  stdout.writeln('embeddings : ${config.voyageModel} @ ${config.embeddingDimension}d');
  stdout.writeln('uid        : $devUserId\n');

  final handler = ingestHandler(
    voyage: voyage,
    store: store,
    maxUploadBytes: config.maxUploadBytes,
  );

  var totalChunks = 0;
  final ingested = <String, String>{};

  for (final path in paths) {
    if (ingested.isNotEmpty || totalChunks > 0) {
      stdout.writeln('      (waiting ${pace.inSeconds}s for the Voyage rate-limit window)');
      await Future<void>.delayed(pace);
    }
    final file = File(path);
    if (!file.existsSync()) {
      stdout.writeln('SKIP  $path (not found)');
      continue;
    }

    final name = file.uri.pathSegments.last;
    final bytes = file.readAsBytesSync();
    final started = DateTime.now();

    try {
      final response = await handler(_multipart(name, bytes));
      final body = jsonDecode(await response.readAsString()) as Map<String, dynamic>;
      final elapsed = DateTime.now().difference(started);

      if (response.statusCode != 200) {
        stdout.writeln('FAIL  $name -> ${response.statusCode} ${body['code']}: ${body['message']}');
        continue;
      }

      final parsed = IngestResponse.fromJson(body);
      totalChunks += parsed.chunkCount;
      ingested[name] = parsed.fileId;
      stdout.writeln(
        'OK    ${name.padRight(26)} ${bytes.length.toString().padLeft(6)} B  '
        '${parsed.chunkCount.toString().padLeft(3)} chunks  '
        '${elapsed.inMilliseconds.toString().padLeft(5)} ms  ${parsed.fileId}',
      );
    } on ApiError catch (e) {
      stdout.writeln('FAIL  $name -> ${e.code}: ${e.message}');
    }
  }

  stdout.writeln('\n$totalChunks chunks stored across ${ingested.length} files.\n');
  if (ingested.isEmpty) return;

  // Retrieval side. This is also the only exercise of embedQuery, and so of
  // the query-side input_type.
  const questions = [
    'How much creatine should I take each day?',
    'Which magnesium form is best for sleep?',
    'What is the difference between EPA and DHA?',
    'What blood level of vitamin D is considered deficient?',
  ];

  stdout.writeln('--- retrieval ---');
  for (final question in questions) {
    await Future<void>.delayed(pace);
    final embedding = await voyage.embedQuery(question);
    final hits = await store.search(userId: devUserId, embedding: embedding, nResults: 3);

    stdout.writeln('\nQ: $question');
    if (hits.isEmpty) {
      stdout.writeln('   (no results)');
      continue;
    }
    for (final hit in hits) {
      final snippet = hit.text.replaceAll(RegExp(r'\s+'), ' ');
      stdout.writeln(
        '   ${hit.distance!.toStringAsFixed(3)}  ${hit.fileName}#${hit.chunkIndex}  '
        '${snippet.substring(0, snippet.length.clamp(0, 110))}…',
      );
    }
  }

  // Isolation check against live data: another user must see none of this.
  final probe = await voyage.embedQuery('creatine');
  final leaked = await store.search(userId: 'someone-else', embedding: probe, nResults: 20);
  stdout.writeln(
    '\nisolation  : a different uid sees ${leaked.length} of these chunks '
    '(${leaked.isEmpty ? 'correct' : 'LEAK'})',
  );

  if (clean) {
    for (final entry in ingested.entries) {
      await store.deleteFile(userId: devUserId, fileId: entry.value);
    }
    stdout.writeln('cleaned up : removed ${ingested.length} files for $devUserId');
  } else {
    stdout.writeln('\nLeft in place. Re-run with --clean to remove them.');
  }

  voyage.close();
}

/// Reads `--name value` from the argument list.
String? _option(List<String> args, String name) {
  final index = args.indexOf(name);
  return index >= 0 && index + 1 < args.length ? args[index + 1] : null;
}

/// Arguments that are neither a flag nor a flag's value.
List<String> _positional(List<String> args) {
  final result = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--pace') {
      i++; // skip its value
    } else if (!args[i].startsWith('--')) {
      result.add(args[i]);
    }
  }
  return result;
}

/// Builds the multipart body a browser would send for a single file upload.
Request _multipart(String fileName, List<int> bytes) {
  final head = utf8.encode(
    '--$boundary\r\n'
    'content-disposition: form-data; name="$uploadFieldName"; filename="$fileName"\r\n'
    'content-type: text/plain\r\n'
    '\r\n',
  );
  final tail = utf8.encode('\r\n--$boundary--\r\n');

  return Request(
    'POST',
    Uri.parse('http://localhost/ingest'),
    headers: {'content-type': 'multipart/form-data; boundary=$boundary'},
    body: [...head, ...bytes, ...tail],
    // Stands in for what requireAuth would have attached.
    context: {'uid': devUserId},
  );
}
