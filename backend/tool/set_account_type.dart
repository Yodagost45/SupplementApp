// Sets `account_type` on users/{uid} in Firestore.
//
// The security rules stop the app from ever changing account_type, so this
// writes with the service account in GOOGLE_APPLICATION_CREDENTIALS, which
// bypasses them. You can do the same by hand in the Firebase console.
//
//   dart run tool/set_account_type.dart admin <uid> [<uid> ...]
//   dart run tool/set_account_type.dart subscriber <uid>
//   dart run tool/set_account_type.dart basic <uid>
//
//   # Once, to carry over the admins from the old ADMIN_UIDS setting:
//   dart run tool/set_account_type.dart admin --from-admin-uids
import 'dart:convert';
import 'dart:io';

import 'package:googleapis_auth/auth_io.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';

Future<void> main(List<String> args) async {
  final names = [for (final t in AccountType.values) t.wireName];
  if (args.length < 2 || !names.contains(args.first)) {
    stderr.writeln('Usage: dart run tool/set_account_type.dart <${names.join('|')}> '
        '(<uid> ... | --from-admin-uids)');
    exitCode = 64;
    return;
  }
  final type = AccountType.parse(args.first);

  final env = Env.load(path: File('.env').existsSync() ? '.env' : 'backend/.env');
  final projectId = env['FIREBASE_PROJECT_ID'];
  final keyFile = env['GOOGLE_APPLICATION_CREDENTIALS'];
  if (projectId == null || keyFile == null) {
    stderr.writeln('Set FIREBASE_PROJECT_ID and GOOGLE_APPLICATION_CREDENTIALS in backend/.env '
        '(or the environment). The key needs access to Firestore.');
    exitCode = 78;
    return;
  }

  final List<String> uids;
  if (args[1] == '--from-admin-uids') {
    uids = (env['ADMIN_UIDS'] ?? '')
        .split(',')
        .map((u) => u.trim())
        .where((u) => u.isNotEmpty)
        .toList();
    if (uids.isEmpty) {
      stderr.writeln('ADMIN_UIDS is empty: nothing to carry over.');
      exitCode = 1;
      return;
    }
  } else {
    uids = args.sublist(1);
  }

  final client = await clientViaServiceAccount(
    ServiceAccountCredentials.fromJson(File(keyFile).readAsStringSync()),
    const [FirestoreQuestionnaireStore.scope],
  );
  try {
    for (final uid in uids) {
      // PATCH with a mask on one field creates the document if it is missing
      // and leaves every other field alone.
      final url = Uri.https(
        'firestore.googleapis.com',
        '/v1/projects/$projectId/databases/(default)/documents/'
            '${FirestoreAccountTypeStore.collection}/${Uri.encodeComponent(uid)}',
        {'updateMask.fieldPaths': FirestoreAccountTypeStore.field},
      );
      final response = await client.patch(
        url,
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'fields': {
            FirestoreAccountTypeStore.field: {'stringValue': type.wireName},
          },
        }),
      );
      if (response.statusCode == 200) {
        stdout.writeln('$uid -> ${type.wireName}');
      } else {
        stderr.writeln('$uid: failed (${response.statusCode}) ${response.body}');
        exitCode = 1;
      }
    }
  } finally {
    client.close();
  }
}
