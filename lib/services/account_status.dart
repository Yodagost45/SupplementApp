import 'package:firebase_auth/firebase_auth.dart';
import 'package:rag_contracts/rag_contracts.dart';

import 'rag_api_client.dart';

/// Asks the backend who the signed-in user is: admin, subscriber, both or
/// neither.
typedef MeLoader = Future<MeResponse> Function();

/// One `/me` answer per signed-in user, shared by every screen that needs it,
/// so opening a quiz or pressing Generate Results does not ask again.
///
/// A failed answer is not kept, so the next call tries again.
class AccountStatus {
  AccountStatus._();

  static String? _uid;
  static Future<MeResponse>? _me;

  /// The cached answer for the current user, or a fresh one when the user
  /// changed or [refresh] is true.
  static Future<MeResponse> me({bool refresh = false}) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final cached = _me;
    if (!refresh && cached != null && uid == _uid) return cached;

    _uid = uid;
    final future = RagApiClient().me();
    _me = future;
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_me, future)) _me = null;
      },
    );
    return future;
  }
}
