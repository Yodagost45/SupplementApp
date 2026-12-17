import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../middleware/auth.dart';
import '../responses.dart';
import '../storage/account_type_store.dart';

/// `GET /me` — who the caller is and their [AccountType], read from their
/// `users/{uid}` document.
///
/// Open to every signed-in user: a basic account needs to be able to ask and
/// be told "basic". Without this the app's only way to discover its own status
/// would be to attempt an admin action and interpret the 403.
Handler meHandler({required AccountTypeStore accountTypes}) {
  return (Request request) async {
    final uid = request.uid;
    final AccountType type;
    try {
      type = await accountTypes.accountTypeOf(uid, idToken: request.idToken);
    } catch (e) {
      print('[me] account type lookup failed for $uid: $e');
      return errorResponse(
        503,
        'account_lookup_failed',
        'Could not check your account type. Try again shortly.',
      );
    }
    return jsonResponse(200, MeResponse(uid: uid, accountType: type).toJson());
  };
}
