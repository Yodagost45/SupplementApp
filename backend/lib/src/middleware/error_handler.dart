import 'dart:io';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../responses.dart';

/// Turns anything thrown by a handler into the shared [ApiError] JSON shape.
///
/// Shelf's built-in catch renders a text/plain 500, which the Flutter client
/// cannot parse — every response body from this server should be JSON.
Middleware errorHandler({void Function(Object error, StackTrace stack)? onError}) {
  return (Handler inner) {
    return (Request request) async {
      try {
        return await inner(request);
      } on ApiError catch (e) {
        return errorResponse(e.status ?? 400, e.code, e.message);
      } catch (error, stack) {
        (onError ?? _logToStderr)(error, stack);
        // Deliberately opaque: exception text can carry API keys, file paths
        // and query internals. The detail goes to the log, not the client.
        return errorResponse(
          500,
          'internal_error',
          'The server failed to handle this request.',
        );
      }
    };
  };
}

void _logToStderr(Object error, StackTrace stack) {
  stderr.writeln('[error] $error');
  stderr.writeln(stack);
}
