import 'package:shelf/shelf.dart';

const _allowedMethods = 'GET, POST, DELETE, OPTIONS';
const _allowedHeaders = 'authorization, content-type, accept';

/// Answers CORS preflight and stamps the allow headers onto every response.
///
/// This must sit *outside* the auth middleware: a preflight `OPTIONS` carries
/// no `Authorization` header, so an auth check that runs first would 401 it and
/// the browser would never send the real request.
Middleware corsMiddleware({required List<String> allowedOrigins}) {
  final allowAny = allowedOrigins.length == 1 && allowedOrigins.single == '*';

  Map<String, String> headersFor(String? origin) {
    // No Origin means a non-browser caller (curl, the Dart VM): nothing to do.
    if (origin == null) return const {};
    if (!allowAny && !allowedOrigins.contains(origin)) {
      // Omitting the header is what rejects the request — the browser blocks
      // it. Returning an error status instead would be less clear to debug.
      return const {'Vary': 'Origin'};
    }
    return {
      // Echo rather than send "*", so credentialed requests keep working if
      // the app ever moves off bearer tokens.
      'Access-Control-Allow-Origin': origin,
      'Access-Control-Allow-Methods': _allowedMethods,
      'Access-Control-Allow-Headers': _allowedHeaders,
      'Vary': 'Origin',
    };
  }

  return (Handler inner) {
    return (Request request) async {
      final headers = headersFor(request.headers['origin']);

      if (request.method == 'OPTIONS') {
        return Response(
          204,
          headers: {...headers, 'Access-Control-Max-Age': '86400'},
        );
      }

      final response = await inner(request);
      return headers.isEmpty ? response : response.change(headers: headers);
    };
  };
}
