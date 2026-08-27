/// Response body of `GET /me`.
///
/// The app cannot work out [isAdmin] for itself — admin status lives in the
/// backend's configuration, not in the ID token — so it asks. Without this the
/// only way to discover the answer would be to attempt an admin action and
/// interpret the 403.
class MeResponse {
  const MeResponse({required this.uid, required this.isAdmin});

  final String uid;
  final bool isAdmin;

  factory MeResponse.fromJson(Map<String, dynamic> json) => MeResponse(
        uid: json['uid'] as String? ?? '',
        isAdmin: json['isAdmin'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {'uid': uid, 'isAdmin': isAdmin};
}
