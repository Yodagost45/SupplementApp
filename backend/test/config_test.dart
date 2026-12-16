import 'dart:convert';
import 'dart:io';

import 'package:rag_backend/rag_backend.dart';
import 'package:test/test.dart';

void main() {
  group('parseDotEnv', () {
    test('reads plain, quoted, exported and commented lines', () {
      final parsed = parseDotEnv('''
# a comment
FIREBASE_PROJECT_ID=my-project

export ANTHROPIC_API_KEY=sk-ant-123
VOYAGE_API_KEY="pa-with spaces"
ALLOWED_ORIGINS=http://a.test,http://b.test # trailing comment
CHROMA_TOKEN=
''');

      expect(parsed['FIREBASE_PROJECT_ID'], 'my-project');
      expect(parsed['ANTHROPIC_API_KEY'], 'sk-ant-123');
      expect(parsed['VOYAGE_API_KEY'], 'pa-with spaces');
      expect(parsed['ALLOWED_ORIGINS'], 'http://a.test,http://b.test');
      expect(parsed['CHROMA_TOKEN'], '');
    });

    test('does not treat "#" inside a quoted value as a comment', () {
      expect(parseDotEnv('K="a#b"')['K'], 'a#b');
    });
  });

  group('AppConfig.fromEnv', () {
    Env envWith(Map<String, String> overrides) => Env({
          'FIREBASE_PROJECT_ID': 'my-project',
          'ANTHROPIC_API_KEY': 'sk-ant-123',
          'VOYAGE_API_KEY': 'pa-123',
          'ALLOWED_ORIGINS': 'http://localhost:3000',
          ...overrides,
        });

    test('applies defaults for CHROMA_URL and PORT', () {
      final config = AppConfig.fromEnv(envWith({}));

      expect(config.chromaUrl, Uri.parse('http://localhost:8000'));
      expect(config.port, 8080);
      expect(config.chromaToken, isNull);
      expect(config.allowedOrigins, ['http://localhost:3000']);
      expect(config.allowsAnyOrigin, isFalse);
    });

    test('splits and trims ALLOWED_ORIGINS', () {
      final config = AppConfig.fromEnv(
        envWith({'ALLOWED_ORIGINS': ' http://a.test , http://b.test ,'}),
      );

      expect(config.allowedOrigins, ['http://a.test', 'http://b.test']);
    });

    test('treats an empty value as missing', () {
      expect(
        () => AppConfig.fromEnv(envWith({'ANTHROPIC_API_KEY': '   '})),
        throwsA(
          isA<ConfigException>().having(
            (e) => e.problems.single,
            'problems',
            contains('ANTHROPIC_API_KEY'),
          ),
        ),
      );
    });

    test('reports every problem at once rather than the first', () {
      final broken = Env({'PORT': 'not-a-port', 'CHROMA_URL': 'nonsense'});

      expect(
        () => AppConfig.fromEnv(broken),
        throwsA(
          isA<ConfigException>().having(
            (e) => e.problems,
            'problems',
            hasLength(6), // 3 missing keys + origins + url + port
          ),
        ),
      );
    });
  });

  group('GOOGLE_APPLICATION_CREDENTIALS', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('config_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    Env envWith(String? keyFile) => Env({
          'FIREBASE_PROJECT_ID': 'my-project',
          'ANTHROPIC_API_KEY': 'sk-ant-123',
          'VOYAGE_API_KEY': 'pa-123',
          'ALLOWED_ORIGINS': 'http://localhost:3000',
          'GOOGLE_APPLICATION_CREDENTIALS': ?keyFile,
        });

    String writeKey(Map<String, Object?> json) {
      final file = File('${dir.path}/key.json')..writeAsStringSync(jsonEncode(json));
      return file.path;
    }

    Matcher problemContaining(String text) => throwsA(
          isA<ConfigException>().having((e) => e.problems.single, 'problem', contains(text)),
        );

    final validKey = {
      'type': 'service_account',
      'project_id': 'my-project',
      'client_email': 'svc@my-project.iam.gserviceaccount.com',
      'private_key': '-----BEGIN PRIVATE KEY-----\n...',
    };

    test('is optional', () {
      expect(AppConfig.fromEnv(envWith(null)).firestoreCredentialsFile, isNull);
    });

    test('accepts a service-account key for the configured project', () {
      final path = writeKey(validKey);
      expect(AppConfig.fromEnv(envWith(path)).firestoreCredentialsFile, path);
    });

    test('rejects a path that does not exist', () {
      expect(() => AppConfig.fromEnv(envWith('${dir.path}/nope.json')),
          problemContaining('does not exist'));
    });

    test('rejects a file that is not a service-account key', () {
      expect(() => AppConfig.fromEnv(envWith(writeKey({'type': 'authorized_user'}))),
          problemContaining('not a service-account key'));
    });

    test('rejects a key for a different project', () {
      // Would otherwise write questionnaires somewhere the app never reads.
      final path = writeKey({...validKey, 'project_id': 'other-project'});
      expect(() => AppConfig.fromEnv(envWith(path)), problemContaining('other-project'));
    });
  });
}
