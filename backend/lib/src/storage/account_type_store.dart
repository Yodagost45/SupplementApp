import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:rag_contracts/rag_contracts.dart';

import 'firestore_questionnaire_store.dart' show FirestoreException;

/// Looks up a user's [AccountType].
abstract interface class AccountTypeStore {
  /// [idToken] is the caller's own Firebase ID token.
  Future<AccountType> accountTypeOf(String uid, {required String idToken});
}

/// Reads `account_type` from `users/{uid}` through the Firestore REST API,
/// signed in as the caller.
///
/// Using the caller's own ID token rather than a service account means no
/// extra credential: the security rules let every user read their own
/// document, and that is the only document this reads. A user with no
/// document, or no `account_type`, is [AccountType.basic].
class FirestoreAccountTypeStore implements AccountTypeStore {
  FirestoreAccountTypeStore({
    required String projectId,
    http.Client? client,
    this.cacheFor = const Duration(seconds: 30),
    DateTime Function()? now,
  })  : _http = client ?? http.Client(),
        _documents = 'projects/$projectId/databases/(default)/documents',
        _now = now ?? DateTime.now;

  static const collection = 'users';
  static const field = 'account_type';

  /// How long an answer is reused, so a page that makes several requests
  /// reads Firestore once. A change in the console takes effect within this.
  final Duration cacheFor;

  final http.Client _http;
  final String _documents;
  final DateTime Function() _now;
  final Map<String, (AccountType, DateTime)> _cache = {};

  @override
  Future<AccountType> accountTypeOf(String uid, {required String idToken}) async {
    final cached = _cache[uid];
    if (cached != null && _now().isBefore(cached.$2)) return cached.$1;

    final url = Uri.https(
      'firestore.googleapis.com',
      '/v1/$_documents/$collection/${Uri.encodeComponent(uid)}',
      {'mask.fieldPaths': field},
    );
    final response = await _http.get(url, headers: {'authorization': 'Bearer $idToken'});

    final AccountType type;
    if (response.statusCode == 404) {
      type = AccountType.basic;
    } else if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final fields = body['fields'] as Map<String, dynamic>? ?? const {};
      final value = (fields[field] as Map<String, dynamic>?)?['stringValue'];
      type = AccountType.parse(value);
    } else {
      // Fail closed: a lookup that failed must not be read as "basic" and
      // cached, nor as anything more.
      throw FirestoreException(response.statusCode, response.body);
    }

    _cache[uid] = (type, _now().add(cacheFor));
    return type;
  }

  void close() => _http.close();
}

/// A fixed map, for tests and tools.
class InMemoryAccountTypeStore implements AccountTypeStore {
  InMemoryAccountTypeStore(this.types);

  final Map<String, AccountType> types;

  @override
  Future<AccountType> accountTypeOf(String uid, {required String idToken}) async =>
      types[uid] ?? AccountType.basic;
}
