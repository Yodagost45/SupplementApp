import 'package:shelf/shelf.dart';

import '../auth/firebase_token_verifier.dart';
import '../responses.dart';

const _uidKey = 'uid';

extension AuthenticatedRequest on Request {
  /// The verified Firebase uid of the caller.
  ///
  /// Only valid inside a handler behind [requireAuth]; throws otherwise, which
  /// is the desired failure — an unauthenticated handler must never silently
  /// fall back to an anonymous or empty user id.
  String get uid {
    final value = context[_uidKey];
    if (value is! String || value.isEmpty) {
      throw StateError(
        'Request.uid read outside an authenticated route. '
        'Mount this handler behind requireAuth().',
      );
    }
    return value;
  }
}

/// Rejects any request without a valid Firebase ID token, and attaches the
/// verified uid to the request context for downstream handlers.
Middleware requireAuth(FirebaseTokenVerifier verifier) {
  return (Handler inner) {
    return (Request request) async {
      final header = request.headers['authorization'];
      if (header == null || header.trim().isEmpty) {
        return errorResponse(
          401,
          'missing_token',
          'Expected an "Authorization: Bearer <firebase-id-token>" header.',
        );
      }

      final parts = header.trim().split(RegExp(r'\s+'));
      if (parts.length != 2 || parts.first.toLowerCase() != 'bearer') {
        return errorResponse(
          401,
          'malformed_authorization_header',
          'The Authorization header must be of the form "Bearer <token>".',
        );
      }

      final String uid;
      try {
        uid = await verifier.verify(parts.last);
      } on AuthException catch (e) {
        // Upstream key-fetch failures are our problem, not the caller's.
        final status = e.code == 'key_fetch_failed' ? 503 : 401;
        return errorResponse(status, e.code, e.message);
      }

      return inner(request.change(context: {_uidKey: uid}));
    };
  };
}

/// Rejects any caller who is neither a subscriber nor an admin.
///
/// Layered *after* [requireAuth]. Guards the routes that cost money to run,
/// so the app hiding a button is not the only thing in the way.
Middleware requireSubscriber({
  required Set<String> adminUids,
  required Set<String> subscriberUids,
}) {
  return (Handler inner) {
    return (Request request) async {
      final uid = request.uid;
      if (!adminUids.contains(uid) && !subscriberUids.contains(uid)) {
        return errorResponse(
          403,
          'not_subscriber',
          'Generating results needs a subscription.',
        );
      }
      return inner(request);
    };
  };
}

/// Rejects any caller who is not an admin.
///
/// Layered *after* [requireAuth], which is what establishes the uid this
/// checks. The corpus is shared and readable by every signed-in user, so this
/// is the only thing standing between an ordinary account and the ability to
/// rewrite what every recommendation is grounded in.
Middleware requireAdmin(Set<String> adminUids) {
  return (Handler inner) {
    return (Request request) async {
      if (!adminUids.contains(request.uid)) {
        return errorResponse(
          403,
          'not_admin',
          'This action is restricted to administrators.',
        );
      }
      return inner(request);
    };
  };
}
