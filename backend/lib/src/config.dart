import 'dart:io';

/// Thrown at boot when configuration is incomplete. Lists *every* problem at
/// once so you fix them in one pass instead of one restart per missing key.
class ConfigException implements Exception {
  ConfigException(this.problems);

  final List<String> problems;

  @override
  String toString() => 'Configuration is incomplete:\n'
      '${problems.map((p) => '  - $p').join('\n')}\n\n'
      'Copy backend/.env.example to backend/.env and fill it in, or set these '
      'as real environment variables.';
}

/// Environment values, sourced from a `.env` file and the real process
/// environment. Real environment variables win, so production can override
/// anything without editing files.
class Env {
  const Env(this._values);

  final Map<String, String> _values;

  factory Env.load({String path = '.env', Map<String, String>? platform}) {
    final values = <String, String>{};
    final file = File(path);
    if (file.existsSync()) {
      values.addAll(parseDotEnv(file.readAsStringSync()));
    }
    values.addAll(platform ?? Platform.environment);
    return Env(values);
  }

  /// Returns null for both absent and empty values — an empty string in a
  /// `.env` file is almost always an unfilled placeholder, not an intent.
  String? operator [](String key) {
    final value = _values[key];
    return (value == null || value.trim().isEmpty) ? null : value.trim();
  }
}

/// Minimal `.env` parser: `KEY=value`, `#` comments, optional `export` prefix,
/// and optional surrounding quotes. Unquoted values drop a trailing ` #`
/// comment; quoted values keep everything between the quotes verbatim.
Map<String, String> parseDotEnv(String contents) {
  final result = <String, String>{};
  for (final rawLine in contents.split('\n')) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('export ')) line = line.substring(7).trim();

    final separator = line.indexOf('=');
    if (separator <= 0) continue;

    final key = line.substring(0, separator).trim();
    var value = line.substring(separator + 1).trim();

    final isQuoted = value.length >= 2 &&
        (value.startsWith('"') && value.endsWith('"') ||
            value.startsWith("'") && value.endsWith("'"));
    if (isQuoted) {
      value = value.substring(1, value.length - 1);
    } else {
      final comment = value.indexOf(' #');
      if (comment >= 0) value = value.substring(0, comment).trim();
    }

    result[key] = value;
  }
  return result;
}

/// Everything the server needs, validated once at startup.
class AppConfig {
  const AppConfig({
    required this.firebaseProjectId,
    required this.anthropicApiKey,
    required this.voyageApiKey,
    required this.chromaUrl,
    required this.chromaToken,
    required this.chromaCollection,
    required this.anthropicModel,
    required this.voyageModel,
    required this.embeddingDimension,
    required this.maxUploadBytes,
    required this.adminUids,
    required this.allowedOrigins,
    required this.port,
  });

  final String firebaseProjectId;
  final String anthropicApiKey;
  final String voyageApiKey;
  final Uri chromaUrl;

  /// Null when the Chroma server runs without authentication.
  final String? chromaToken;

  final String chromaCollection;
  final String anthropicModel;
  final String voyageModel;

  /// Must match the collection's existing vectors — Chroma fixes a
  /// collection's dimensionality on first write, so changing this after
  /// ingesting anything requires a new collection name.
  final int embeddingDimension;

  final int maxUploadBytes;

  /// Uids permitted to write to the shared corpus.
  ///
  /// Admin status lives here rather than in the ID token because Firebase
  /// custom claims cannot be set from Dart — there is no Admin SDK — and a
  /// Firestore lookup would reintroduce the service-account credential this
  /// backend deliberately does without. The cost is that adding an admin means
  /// editing config and restarting.
  final Set<String> adminUids;

  bool isAdmin(String uid) => adminUids.contains(uid);

  /// Browser origins permitted by CORS. A single `*` entry echoes back
  /// whatever `Origin` arrives — acceptable in dev, never in production.
  final List<String> allowedOrigins;

  final int port;

  bool get allowsAnyOrigin => allowedOrigins.length == 1 && allowedOrigins.single == '*';

  factory AppConfig.fromEnv(Env env) {
    final problems = <String>[];

    String required(String key, String hint) {
      final value = env[key];
      if (value == null) problems.add('$key is not set — $hint');
      return value ?? '';
    }

    final projectId = required(
      'FIREBASE_PROJECT_ID',
      'the Firebase project whose ID tokens this server trusts '
          '(see projectId in lib/firebase_options.dart).',
    );
    final anthropicKey = required('ANTHROPIC_API_KEY', 'needed by /chat.');
    final voyageKey = required('VOYAGE_API_KEY', 'needed by /ingest and /chat.');

    final chromaRaw = env['CHROMA_URL'] ?? 'http://localhost:8000';
    final chromaUrl = Uri.tryParse(chromaRaw);
    if (chromaUrl == null || !chromaUrl.hasScheme || chromaUrl.host.isEmpty) {
      problems.add('CHROMA_URL is not a valid absolute URL: "$chromaRaw"');
    }

    final portRaw = env['PORT'] ?? '8080';
    final port = int.tryParse(portRaw);
    if (port == null || port < 1 || port > 65535) {
      problems.add('PORT is not a valid port number: "$portRaw"');
    }

    int positive(String key, int fallback) {
      final raw = env[key];
      if (raw == null) return fallback;
      final value = int.tryParse(raw);
      if (value == null || value <= 0) {
        problems.add('$key must be a positive integer, got "$raw"');
        return fallback;
      }
      return value;
    }

    final embeddingDimension = positive('EMBEDDING_DIMENSION', 1024);
    final maxUploadBytes = positive('MAX_UPLOAD_BYTES', 5 * 1024 * 1024);

    final adminUids = (env['ADMIN_UIDS'] ?? '')
        .split(',')
        .map((uid) => uid.trim())
        .where((uid) => uid.isNotEmpty)
        .toSet();

    final origins = (env['ALLOWED_ORIGINS'] ?? '')
        .split(',')
        .map((o) => o.trim())
        .where((o) => o.isNotEmpty)
        .toList(growable: false);
    if (origins.isEmpty) {
      problems.add(
        'ALLOWED_ORIGINS is empty — Flutter web will be blocked by CORS. '
        'Set the origins you serve the app from, or "*" for local development.',
      );
    }

    if (problems.isNotEmpty) throw ConfigException(problems);

    return AppConfig(
      firebaseProjectId: projectId,
      anthropicApiKey: anthropicKey,
      voyageApiKey: voyageKey,
      chromaUrl: chromaUrl!,
      chromaToken: env['CHROMA_TOKEN'],
      chromaCollection: env['CHROMA_COLLECTION'] ?? 'documents',
      anthropicModel: env['ANTHROPIC_MODEL'] ?? 'claude-opus-5',
      voyageModel: env['VOYAGE_MODEL'] ?? 'voyage-4',
      embeddingDimension: embeddingDimension,
      maxUploadBytes: maxUploadBytes,
      adminUids: adminUids,
      allowedOrigins: origins,
      port: port!,
    );
  }
}
