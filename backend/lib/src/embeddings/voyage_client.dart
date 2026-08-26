import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:rag_contracts/rag_contracts.dart';

/// Voyage AI embeddings.
///
/// The one thing to get right here is `input_type`. Voyage embeds documents
/// and queries into deliberately different regions of the space; a corpus
/// indexed as `query` (or searched as `document`) still returns results, just
/// noticeably worse ones, with nothing in the logs to say why. That is why
/// there is no public method taking an input type — [embedDocuments] and
/// [embedQuery] each hard-code their own, so no call site can mismatch them.
class VoyageClient {
  VoyageClient({
    required this.apiKey,
    this.model = defaultModel,
    this.outputDimension = defaultDimension,
    http.Client? httpClient,
    this.maxInputsPerRequest = 128,
    this.maxCharsPerRequest = 400000,
    this.maxAttempts = 3,
    this.rateLimitBackoff = const Duration(seconds: 20),
    this.serverErrorBackoff = const Duration(milliseconds: 400),
  }) : _http = httpClient ?? http.Client();

  /// 1024 dimensions, 32k-token context, 320k tokens per request.
  static const defaultModel = 'voyage-4';
  static const defaultDimension = 1024;

  static final Uri endpoint = Uri.parse('https://api.voyageai.com/v1/embeddings');

  final String apiKey;
  final String model;
  final int outputDimension;
  final http.Client _http;

  /// Voyage caps a request at 1000 inputs; batching well under that keeps a
  /// single failure from costing the whole document.
  final int maxInputsPerRequest;

  /// Character stand-in for Voyage's per-request token budget. Deliberately
  /// conservative — roughly a quarter of the real ceiling at 4 chars/token.
  final int maxCharsPerRequest;

  final int maxAttempts;

  /// First wait after a 429, doubled per attempt.
  ///
  /// Voyage's limits are per *minute* — the free tier without a payment method
  /// is 3 requests and 10k tokens per minute — so a sub-second backoff simply
  /// burns every attempt inside the same window and fails. Only used when the
  /// response carries no `retry-after`.
  final Duration rateLimitBackoff;

  /// First wait after a 5xx or a connection failure, doubled per attempt.
  /// These are usually transient, so this stays short.
  final Duration serverErrorBackoff;

  /// Embeds corpus text for storage. Never use this for a search query.
  Future<List<List<double>>> embedDocuments(List<String> texts) =>
      _embed(texts, 'document');

  /// Embeds a search query. Never use this for corpus text.
  Future<List<double>> embedQuery(String text) async =>
      (await _embed([text], 'query')).single;

  Future<List<List<double>>> _embed(List<String> texts, String inputType) async {
    if (texts.isEmpty) return const [];

    final embeddings = <List<double>>[];
    for (final batch in _batch(texts)) {
      embeddings.addAll(await _embedBatch(batch, inputType));
    }

    if (embeddings.length != texts.length) {
      throw ApiError(
        code: 'embedding_count_mismatch',
        message: 'Voyage returned ${embeddings.length} embeddings for ${texts.length} inputs.',
        status: 502,
      );
    }
    return embeddings;
  }

  Iterable<List<String>> _batch(List<String> texts) sync* {
    var batch = <String>[];
    var chars = 0;
    for (final text in texts) {
      final tooManyItems = batch.length >= maxInputsPerRequest;
      final tooManyChars = batch.isNotEmpty && chars + text.length > maxCharsPerRequest;
      if (tooManyItems || tooManyChars) {
        yield batch;
        batch = <String>[];
        chars = 0;
      }
      batch.add(text);
      chars += text.length;
    }
    if (batch.isNotEmpty) yield batch;
  }

  Future<List<List<double>>> _embedBatch(List<String> texts, String inputType) async {
    final body = jsonEncode({
      'model': model,
      'input': texts,
      'input_type': inputType,
      'output_dimension': outputDimension,
      // A chunk should never approach the 32k-token window, but truncating
      // beats failing the whole upload if one somehow does.
      'truncation': true,
    });

    for (var attempt = 1;; attempt++) {
      final http.Response response;
      try {
        response = await _http.post(
          endpoint,
          headers: {
            'authorization': 'Bearer $apiKey',
            'content-type': 'application/json',
          },
          body: body,
        );
      } catch (e) {
        if (attempt >= maxAttempts) {
          throw ApiError(
            code: 'embedding_unreachable',
            message: 'Could not reach Voyage after $attempt attempts ($e).',
            status: 502,
          );
        }
        await Future<void>.delayed(_backoff(serverErrorBackoff, attempt));
        continue;
      }

      if (response.statusCode == 200) return _parse(response.body, texts.length);

      final rateLimited = response.statusCode == 429;
      final retryable = rateLimited || response.statusCode >= 500;
      if (retryable && attempt < maxAttempts) {
        final wait = _retryAfter(response) ??
            _backoff(rateLimited ? rateLimitBackoff : serverErrorBackoff, attempt);
        await Future<void>.delayed(wait);
        continue;
      }

      throw ApiError(
        code: response.statusCode == 429 ? 'embedding_rate_limited' : 'embedding_failed',
        message: 'Voyage returned HTTP ${response.statusCode}: ${_detail(response.body)}',
        // A rate limit is a "come back later", not a client mistake.
        status: response.statusCode == 429 ? 503 : 502,
      );
    }
  }

  List<List<double>> _parse(String body, int expected) {
    final Object? decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic> || decoded['data'] is! List) {
      throw const ApiError(
        code: 'embedding_failed',
        message: 'Voyage returned an unrecognised response body.',
        status: 502,
      );
    }

    final data = (decoded['data'] as List).cast<Map<String, dynamic>>();
    // The API returns an `index` per item; sort by it rather than trusting
    // arrival order, since a misaligned embedding is silently wrong forever.
    data.sort((a, b) => ((a['index'] as num?) ?? 0).compareTo((b['index'] as num?) ?? 0));

    if (data.length != expected) {
      throw ApiError(
        code: 'embedding_count_mismatch',
        message: 'Voyage returned ${data.length} embeddings for $expected inputs.',
        status: 502,
      );
    }

    return [
      for (final item in data)
        (item['embedding'] as List).map((v) => (v as num).toDouble()).toList(growable: false),
    ];
  }

  static Duration? _retryAfter(http.Response response) {
    final header = response.headers['retry-after'];
    if (header == null) return null;
    final seconds = int.tryParse(header.trim());
    return seconds == null ? null : Duration(seconds: min(seconds, 60));
  }

  static Duration _backoff(Duration base, int attempt) =>
      base * pow(2, attempt - 1).toDouble();

  static String _detail(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['detail'] != null) return decoded['detail'].toString();
    } catch (_) {
      // Fall through to the raw body.
    }
    return body.length > 200 ? '${body.substring(0, 200)}…' : body;
  }

  void close() => _http.close();
}
