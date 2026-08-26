/// The body of every non-2xx response from the backend.
///
/// Handlers never leak raw exception text to the client; [code] is a stable
/// machine-readable slug the app can branch on, [message] is for humans.
class ApiError implements Exception {
  const ApiError({required this.code, required this.message, this.status});

  /// Stable slug, e.g. `missing_token`, `token_expired`, `unsupported_media`.
  final String code;

  /// Human-readable explanation. Safe to show in a snackbar.
  final String message;

  /// HTTP status, when the error came from a response.
  final int? status;

  factory ApiError.fromJson(Map<String, dynamic> json, {int? status}) {
    return ApiError(
      code: json['code'] as String? ?? 'unknown',
      message: json['message'] as String? ?? 'Unknown error.',
      status: status,
    );
  }

  Map<String, dynamic> toJson() => {'code': code, 'message': message};

  @override
  String toString() => 'ApiError($code${status == null ? '' : ' $status'}): $message';
}
