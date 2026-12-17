import 'dart:convert';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

Request req(String method, String path, {String uid = 'ordinary-user'}) => Request(
      method,
      Uri.parse('http://localhost$path'),
      context: {'uid': uid},
    );

Future<Map<String, dynamic>> bodyOf(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

void main() {
  const adminUid = 'admin-uid';
  const admins = {adminUid};

  group('requireAdmin', () {
    Handler guard({bool Function()? onReach}) => requireAdmin(admins).call((request) {
          onReach?.call();
          return Response.ok('reached');
        });

    test('lets an admin through', () async {
      final response = await guard()(req('POST', '/ingest', uid: adminUid));

      expect(response.statusCode, 200);
      expect(await response.readAsString(), 'reached');
    });

    test('rejects an ordinary signed-in user with 403', () async {
      final response = await guard()(req('POST', '/ingest'));
      final body = await bodyOf(response);

      expect(response.statusCode, 403);
      expect(body['code'], 'not_admin');
    });

    test('does not run the handler when it rejects', () async {
      // The status alone would not catch a handler that ran and then had its
      // response discarded — which for /ingest would mean a non-admin write.
      var reached = false;
      await guard(onReach: () => reached = true)(req('POST', '/ingest'));

      expect(reached, isFalse);
    });

    test('an empty admin list admits nobody', () async {
      final response = await requireAdmin(const {})
          .call((_) => Response.ok('reached'))(req('POST', '/ingest', uid: adminUid));

      expect(response.statusCode, 403);
    });

    test('matches the uid exactly, not by prefix or case', () async {
      for (final uid in ['admin-ui', 'admin-uid-2', 'ADMIN-UID', ' admin-uid']) {
        final response = await guard()(req('POST', '/ingest', uid: uid));
        expect(response.statusCode, 403, reason: 'uid "$uid" should not be admin');
      }
    });
  });

  group('requireSubscriber', () {
    Handler guard() => requireSubscriber(adminUids: admins, subscriberUids: const {'sub-uid'})
        .call((_) => Response.ok('reached'));

    test('lets a subscriber through', () async {
      expect((await guard()(req('POST', '/recommend', uid: 'sub-uid'))).statusCode, 200);
    });

    test('lets an admin through without being listed', () async {
      expect((await guard()(req('POST', '/recommend', uid: adminUid))).statusCode, 200);
    });

    test('rejects everyone else with 403 not_subscriber', () async {
      final response = await guard()(req('POST', '/recommend'));
      expect(response.statusCode, 403);
      expect((await bodyOf(response))['code'], 'not_subscriber');
    });
  });

  group('GET /me', () {
    test('reports subscribers, and admins as subscribers', () async {
      final handler = meHandler(adminUids: admins, subscriberUids: const {'sub-uid'});
      Future<MeResponse> me(String uid) async =>
          MeResponse.fromJson(await bodyOf(await handler(req('GET', '/me', uid: uid))));

      expect((await me('sub-uid')).isSubscriber, isTrue);
      expect((await me('sub-uid')).isAdmin, isFalse);
      expect((await me(adminUid)).isSubscriber, isTrue);
      expect((await me('ordinary-user')).isSubscriber, isFalse);
    });

    test('reports an admin as such', () async {
      final response = await meHandler(adminUids: admins)(req('GET', '/me', uid: adminUid));
      final parsed = MeResponse.fromJson(await bodyOf(response));

      expect(parsed.uid, adminUid);
      expect(parsed.isAdmin, isTrue);
    });

    test('answers a non-admin rather than rejecting them', () async {
      // The app needs to be able to ask and be told no; a 403 here would make
      // "am I an admin" indistinguishable from "the endpoint is broken".
      final response = await meHandler(adminUids: admins)(req('GET', '/me'));
      final parsed = MeResponse.fromJson(await bodyOf(response));

      expect(response.statusCode, 200);
      expect(parsed.uid, 'ordinary-user');
      expect(parsed.isAdmin, isFalse);
    });
  });

  group('AppConfig admin parsing', () {
    AppConfig configWith(String adminUids) => AppConfig.fromEnv(Env({
          'FIREBASE_PROJECT_ID': 'p',
          'ANTHROPIC_API_KEY': 'sk-ant-123',
          'VOYAGE_API_KEY': 'pa-123',
          'ALLOWED_ORIGINS': 'http://localhost:3000',
          'ADMIN_UIDS': adminUids,
        }));

    test('splits and trims a list', () {
      final config = configWith(' uid-a , uid-b ,');

      expect(config.adminUids, {'uid-a', 'uid-b'});
      expect(config.isAdmin('uid-a'), isTrue);
      expect(config.isAdmin('uid-c'), isFalse);
    });

    test('an unset value means no admins, not all admins', () {
      // Fail closed: a missing ADMIN_UIDS must not open the corpus to everyone.
      final config = AppConfig.fromEnv(Env({
        'FIREBASE_PROJECT_ID': 'p',
        'ANTHROPIC_API_KEY': 'sk-ant-123',
        'VOYAGE_API_KEY': 'pa-123',
        'ALLOWED_ORIGINS': 'http://localhost:3000',
      }));

      expect(config.adminUids, isEmpty);
      expect(config.isAdmin('anyone'), isFalse);
    });
  });
}
