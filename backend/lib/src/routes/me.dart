import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../middleware/auth.dart';
import '../responses.dart';

/// `GET /me` — who the caller is, whether they may curate the corpus, and
/// whether they are a subscriber.
///
/// Authenticated but not admin-gated: a non-admin needs to be able to ask and
/// be told "no". Without this the app's only way to discover its own status
/// would be to attempt an upload and interpret the 403.
///
/// Admins count as subscribers.
Handler meHandler({required Set<String> adminUids, Set<String> subscriberUids = const {}}) {
  return (Request request) async {
    final uid = request.uid;
    final isAdmin = adminUids.contains(uid);
    return jsonResponse(
      200,
      MeResponse(
        uid: uid,
        isAdmin: isAdmin,
        isSubscriber: isAdmin || subscriberUids.contains(uid),
      ).toJson(),
    );
  };
}
