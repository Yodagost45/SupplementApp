import 'package:shelf/shelf.dart';

/// Every method a route uses. A method missing here fails only in a browser,
/// and only as an opaque "Failed to fetch": the preflight succeeds, the
/// browser then refuses to send the real request, and the server never sees
/// it. `router_test.dart` checks this against the routes.
const _allowedMethods = 'GET, POST, PUT, DELETE, OPTIONS';
const _allowedHeaders = 'authorization, content-type, accept';

/// Answers CORS preflight and stamps the allow headers onto every response.
///
/// This must sit *outside* the auth middleware: a preflight `OPTIONS` carries
/// no `Authorization` header, so an auth check that runs first would 401 it and
/// the browser would never send the real request.
/// True when [origin] matches [pattern].
///
/// Supports an exact match, `*` for anything, and a trailing `:*` port
/// wildcard such as `http://localhost:*` — which exists because
/// `flutter run -d chrome` serves the app from a different random port every
/// time, so no fixed list can cover local development.
///
/// The port wildcard deliberately requires the remainder to parse as a port
/// number. A naive prefix match would let `http://localhost:*` accept
/// `http://localhost.attacker.example`, which is a different origin entirely.
bool originMatches(String pattern, String origin) {
  if (pattern == '*' || pattern == origin) return true;
  if (!pattern.endsWith(':*')) return false;

  final prefix = pattern.substring(0, pattern.length - 1);
  if (!origin.startsWith(prefix)) return false;

  final port = int.tryParse(origin.substring(prefix.length));
  return port != null && port > 0 && port <= 65535;
}

Middleware corsMiddleware({required List<String> allowedOrigins}) {
  Map<String, String> headersFor(String? origin) {
    // No Origin means a non-browser caller (curl, the Dart VM): nothing to do.
    if (origin == null) return const {};
    if (!allowedOrigins.any((pattern) => originMatches(pattern, origin))) {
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
