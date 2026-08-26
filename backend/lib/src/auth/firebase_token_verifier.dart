import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:jose/jose.dart';

/// A rejected credential. [code] is the slug returned to the client.
class AuthException implements Exception {
  const AuthException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'AuthException($code): $message';
}

/// Verifies Firebase ID tokens without the Firebase Admin SDK, which has no
/// maintained Dart port.
///
/// A Firebase ID token is an RS256 JWT signed by Google. Verifying it means:
/// checking the signature against Google's currently published public keys,
/// then checking `iss`, `aud` and `exp`. Skipping the claim checks would let a
/// valid token *from a different Firebase project* authenticate here, so all
/// three matter.
class FirebaseTokenVerifier {
  FirebaseTokenVerifier({
    required this.projectId,
    http.Client? httpClient,
    DateTime Function()? clock,
  })  : _http = httpClient ?? http.Client(),
        _now = clock ?? DateTime.now;

  /// Google's public keys in JWK form. There is also an X.509/PEM endpoint;
  /// this one is directly consumable by `package:jose`.
  static final Uri jwksUri = Uri.parse(
    'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com',
  );

  /// Tolerance for clock drift between this server and Google's signer.
  static const clockSkew = Duration(seconds: 30);

  /// Used when Google's response carries no usable `Cache-Control: max-age`.
  static const _fallbackKeyTtl = Duration(hours: 1);

  final String projectId;
  final http.Client _http;
  final DateTime Function() _now;

  late final Uri _issuer = Uri.parse('https://securetoken.google.com/$projectId');

  JsonWebKeyStore? _keys;
  DateTime? _keysExpireAt;
  Future<JsonWebKeyStore>? _inFlight;

  /// Returns the verified `uid`, or throws [AuthException].
  Future<String> verify(String token) async {
    final JsonWebToken jwt;
    try {
      jwt = JsonWebToken.unverified(token);
    } catch (_) {
      throw const AuthException(
        'malformed_token',
        'The bearer credential is not a well-formed JWT.',
      );
    }

    final bool signatureValid;
    try {
      signatureValid = await jwt.verify(await _keyStore());
    } on AuthException {
      rethrow;
    } catch (e) {
      // An unknown `kid` lands here too: the token was signed by something
      // that is not currently a Google signing key.
      throw AuthException(
        'invalid_signature',
        'Could not verify the token signature against Google\'s public keys ($e).',
      );
    }
    if (!signatureValid) {
      throw const AuthException(
        'invalid_signature',
        'The token was not signed by Google.',
      );
    }

    // Check expiry before the general validation so the app gets a specific
    // code it can react to by calling getIdToken() again.
    final expiry = jwt.claims.expiry;
    if (expiry == null) {
      throw const AuthException('missing_expiry', 'The token has no "exp" claim.');
    }
    if (_now().toUtc().isAfter(expiry.toUtc().add(clockSkew))) {
      throw AuthException(
        'token_expired',
        'The token expired at ${expiry.toUtc().toIso8601String()}. '
            'Call getIdToken() again for a fresh one.',
      );
    }

    final problems = jwt.claims
        .validate(
          issuer: _issuer,
          clientId: projectId,
          expiryTolerance: clockSkew,
        )
        .toList();
    if (problems.isNotEmpty) {
      throw AuthException(
        'invalid_claims',
        'Token claims are not valid for project "$projectId": '
            '${problems.map((p) => p.toString()).join('; ')}',
      );
    }

    final uid = jwt.claims.subject;
    if (uid == null || uid.isEmpty) {
      throw const AuthException('missing_subject', 'The token has no "sub" claim.');
    }
    return uid;
  }

  /// Google's keys, cached for as long as they say they are good for.
  ///
  /// Concurrent callers share one fetch — otherwise the first burst of traffic
  /// after a cache expiry fires a request per in-flight token.
  Future<JsonWebKeyStore> _keyStore() {
    final cached = _keys;
    final expiresAt = _keysExpireAt;
    if (cached != null && expiresAt != null && expiresAt.isAfter(_now().toUtc())) {
      return Future.value(cached);
    }
    return _inFlight ??= _fetchKeys().whenComplete(() => _inFlight = null);
  }

  Future<JsonWebKeyStore> _fetchKeys() async {
    final http.Response response;
    try {
      response = await _http.get(jwksUri);
    } catch (e) {
      return _staleKeysOr(
        const AuthException(
          'key_fetch_failed',
          'Could not reach Google to fetch token signing keys.',
        ),
      );
    }

    if (response.statusCode != 200) {
      return _staleKeysOr(
        AuthException(
          'key_fetch_failed',
          'Google returned HTTP ${response.statusCode} for its signing keys.',
        ),
      );
    }

    final JsonWebKeyStore store;
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      store = JsonWebKeyStore()..addKeySet(JsonWebKeySet.fromJson(body));
    } catch (e) {
      return _staleKeysOr(
        AuthException('key_fetch_failed', 'Google\'s signing key set was unreadable ($e).'),
      );
    }

    _keys = store;
    _keysExpireAt =
        _now().toUtc().add(_maxAge(response.headers['cache-control']) ?? _fallbackKeyTtl);
    return store;
  }

  /// Prefer expired-but-present keys over failing the request: Google rotates
  /// roughly daily, so yesterday's key set still verifies most live tokens and
  /// a transient network blip should not log every user out.
  Future<JsonWebKeyStore> _staleKeysOr(AuthException error) {
    final stale = _keys;
    if (stale != null) return Future.value(stale);
    throw error;
  }

  static Duration? _maxAge(String? cacheControl) {
    if (cacheControl == null) return null;
    final match = RegExp(r'max-age\s*=\s*(\d+)').firstMatch(cacheControl.toLowerCase());
    if (match == null) return null;
    final seconds = int.tryParse(match.group(1)!);
    if (seconds == null || seconds <= 0) return null;
    return Duration(seconds: seconds);
  }

  void close() => _http.close();
}
