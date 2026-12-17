import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

Request req(String method, String path, {String uid = 'ordinary-user'}) => Request(
      method,
      Uri.parse('http://localhost$path'),
      context: {'uid': uid, 'idToken': 'token-of-$uid'},
    );

Future<Map<String, dynamic>> bodyOf(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

class FailingAccountTypeStore implements AccountTypeStore {
  @override
  Future<AccountType> accountTypeOf(String uid, {required String idToken}) =>
      Future.error(Exception('firestore down'));
}

void main() {
  const adminUid = 'admin-uid';
  const subscriberUid = 'sub-uid';
  final types = InMemoryAccountTypeStore({
    adminUid: AccountType.admin,
    subscriberUid: AccountType.subscriber,
    'basic-uid': AccountType.basic,
  });

  group('requireAdmin', () {
    Handler guard({AccountTypeStore? store, void Function()? onReach}) =>
        requireAdmin(store ?? types).call((request) {
          onReach?.call();
          return Response.ok('reached');
        });

    test('lets an admin through', () async {
      final response = await guard()(req('POST', '/ingest', uid: adminUid));

      expect(response.statusCode, 200);
      expect(await response.readAsString(), 'reached');
    });

    for (final uid in [subscriberUid, 'basic-uid', 'no-document-uid']) {
      test('rejects $uid with 403', () async {
        final response = await guard()(req('POST', '/ingest', uid: uid));

        expect(response.statusCode, 403);
        expect((await bodyOf(response))['code'], 'not_admin');
      });
    }

    test('does not run the handler when it rejects', () async {
      // The status alone would not catch a handler that ran and then had its
      // response discarded — which for /ingest would mean a non-admin write.
      var reached = false;
      await guard(onReach: () => reached = true)(req('POST', '/ingest'));

      expect(reached, isFalse);
    });

    test('a failed lookup fails closed with 503', () async {
      var reached = false;
      final response = await guard(
        store: FailingAccountTypeStore(),
        onReach: () => reached = true,
      )(req('POST', '/ingest', uid: adminUid));

      expect(response.statusCode, 503);
      expect((await bodyOf(response))['code'], 'account_lookup_failed');
      expect(reached, isFalse);
    });
  });

  group('requireSubscriber', () {
    Handler guard() => requireSubscriber(types).call((_) => Response.ok('reached'));

    test('lets subscribers and admins through', () async {
      expect((await guard()(req('POST', '/recommend', uid: subscriberUid))).statusCode, 200);
      expect((await guard()(req('POST', '/recommend', uid: adminUid))).statusCode, 200);
    });

    test('rejects basic accounts with 403 not_subscriber', () async {
      for (final uid in ['basic-uid', 'no-document-uid']) {
        final response = await guard()(req('POST', '/recommend', uid: uid));
        expect(response.statusCode, 403);
        expect((await bodyOf(response))['code'], 'not_subscriber');
      }
    });
  });

  group('GET /me', () {
    Future<MeResponse> me(String uid) async => MeResponse.fromJson(
          await bodyOf(await meHandler(accountTypes: types)(req('GET', '/me', uid: uid))),
        );

    test('reports each account type', () async {
      expect((await me(adminUid)).accountType, AccountType.admin);
      expect((await me(subscriberUid)).accountType, AccountType.subscriber);
      expect((await me('basic-uid')).accountType, AccountType.basic);
      expect((await me('no-document-uid')).accountType, AccountType.basic);
      expect((await me(adminUid)).uid, adminUid);
    });

    test('a failed lookup is a 503, not a basic account', () async {
      final response = await meHandler(accountTypes: FailingAccountTypeStore())(
        req('GET', '/me'),
      );
      expect(response.statusCode, 503);
    });
  });

  group('FirestoreAccountTypeStore', () {
    late List<http.Request> requests;

    FirestoreAccountTypeStore storeAnswering(http.Response Function(http.Request) answer,
        {DateTime Function()? now}) {
      requests = [];
      return FirestoreAccountTypeStore(
        projectId: 'my-project',
        now: now,
        client: MockClient((request) async {
          requests.add(request);
          return answer(request);
        }),
      );
    }

    http.Response doc(Object? value) => http.Response(
          jsonEncode({
            'name': 'projects/my-project/databases/(default)/documents/users/u1',
            'fields': value == null ? {} : {'account_type': {'stringValue': value}},
          }),
          200,
        );

    test("reads the caller's own document with the caller's token", () async {
      final store = storeAnswering((_) => doc('admin'));

      expect(await store.accountTypeOf('u1', idToken: 'tok'), AccountType.admin);
      expect(requests.single.headers['authorization'], 'Bearer tok');
      expect(
        requests.single.url.path,
        '/v1/projects/my-project/databases/(default)/documents/users/u1',
      );
    });

    test('a missing document, field or unknown value is basic', () async {
      expect(
        await storeAnswering((_) => http.Response('{}', 404)).accountTypeOf('u1', idToken: 't'),
        AccountType.basic,
      );
      expect(await storeAnswering((_) => doc(null)).accountTypeOf('u1', idToken: 't'),
          AccountType.basic);
      expect(await storeAnswering((_) => doc('ADMIN')).accountTypeOf('u1', idToken: 't'),
          AccountType.basic);
    });

    test('any other failure throws rather than guessing', () async {
      final store = storeAnswering((_) => http.Response('denied', 403));
      await expectLater(store.accountTypeOf('u1', idToken: 't'), throwsA(isA<FirestoreException>()));
    });

    test('reuses an answer briefly, then asks again', () async {
      var clock = DateTime(2026, 12, 17, 12);
      final store = storeAnswering((_) => doc('subscriber'), now: () => clock);

      await store.accountTypeOf('u1', idToken: 't');
      await store.accountTypeOf('u1', idToken: 't');
      expect(requests, hasLength(1));

      clock = clock.add(const Duration(seconds: 31));
      await store.accountTypeOf('u1', idToken: 't');
      expect(requests, hasLength(2));
    });
  });
}
