import 'package:cloud_firestore/cloud_firestore.dart';

/// Makes sure the signed-in user has a `users/{uid}` document with an
/// `account_type`, creating it as `basic` if not.
///
/// The security rules only allow `basic` here: subscriber and admin are set
/// from the Firebase console or `backend/tool/set_account_type.dart`. An
/// existing `account_type` is never touched.
Future<void> ensureAccountType(String uid, {FirebaseFirestore? firestore}) async {
  final ref = (firestore ?? FirebaseFirestore.instance).collection('users').doc(uid);
  final snapshot = await ref.get();
  if (snapshot.data()?['account_type'] is String) return;
  await ref.set({'account_type': 'basic'}, SetOptions(merge: true));
}
