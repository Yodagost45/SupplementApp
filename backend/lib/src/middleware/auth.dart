import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../auth/firebase_token_verifier.dart';
import '../responses.dart';
import '../storage/account_type_store.dart';

const _uidKey = 'uid';
const _idTokenKey = 'idToken';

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

  /// The caller's Firebase ID token, already verified by [requireAuth].
  /// Used to read their own Firestore document as them.
  String get idToken {
    final value = context[_idTokenKey];
    if (value is! String || value.isEmpty) {
      throw StateError('Request.idToken read outside an authenticated route.');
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

      return inner(request.change(context: {_uidKey: uid, _idTokenKey: parts.last}));
    };
  };
}

/// Rejects any caller whose [AccountType] [allowed] says no.
///
/// Layered *after* [requireAuth], which establishes the uid and token this
/// uses. The type is read from Firestore on each request (cached briefly by
/// the store), so a change in the console takes effect without a restart.
Middleware requireAccountType(
  AccountTypeStore accountTypes, {
  required bool Function(AccountType type) allowed,
  required String code,
  required String message,
}) {
  return (Handler inner) {
    return (Request request) async {
      final AccountType type;
      try {
        type = await accountTypes.accountTypeOf(request.uid, idToken: request.idToken);
      } catch (e) {
        // Fail closed, and say it was us: the caller did nothing wrong.
        print('[auth] account type lookup failed for ${request.uid}: $e');
        return errorResponse(
          503,
          'account_lookup_failed',
          'Could not check your account type. Try again shortly.',
        );
      }
      if (!allowed(type)) return errorResponse(403, code, message);
      return inner(request);
    };
  };
}

/// Rejects any caller who is neither a subscriber nor an admin.
///
/// Guards the routes that cost money to run, so the app hiding a button is not
/// the only thing in the way.
Middleware requireSubscriber(AccountTypeStore accountTypes) => requireAccountType(
      accountTypes,
      allowed: (type) => type.isSubscriber,
      code: 'not_subscriber',
      message: 'Generating results needs a subscription.',
    );

/// Rejects any caller who is not an admin.
///
/// The corpus is shared and readable by every signed-in user, so this is the
/// only thing standing between an ordinary account and the ability to rewrite
/// what every recommendation is grounded in.
Middleware requireAdmin(AccountTypeStore accountTypes) => requireAccountType(
      accountTypes,
      allowed: (type) => type.isAdmin,
      code: 'not_admin',
      message: 'This action is restricted to administrators.',
    );
