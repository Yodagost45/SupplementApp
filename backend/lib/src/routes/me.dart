import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../middleware/auth.dart';
import '../responses.dart';

/// `GET /me` — who the caller is, and whether they may curate the corpus.
///
/// Authenticated but not admin-gated: a non-admin needs to be able to ask and
/// be told "no". Without this the app's only way to discover its own status
/// would be to attempt an upload and interpret the 403.
Handler meHandler({required Set<String> adminUids}) {
  return (Request request) async {
    final uid = request.uid;
    return jsonResponse(
      200,
      MeResponse(uid: uid, isAdmin: adminUids.contains(uid)).toJson(),
    );
  };
}
