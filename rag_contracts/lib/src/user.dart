/// Response body of `GET /me`.
///
/// The app cannot work out [isAdmin] for itself — admin status lives in the
/// backend's configuration, not in the ID token — so it asks. Without this the
/// only way to discover the answer would be to attempt an admin action and
/// interpret the 403.
///
/// [isSubscriber] decides whether the user may generate results and see their
/// calendar stats. Admins always count as subscribers.
class MeResponse {
  const MeResponse({required this.uid, required this.isAdmin, this.isSubscriber = false});

  final String uid;
  final bool isAdmin;
  final bool isSubscriber;

  factory MeResponse.fromJson(Map<String, dynamic> json) => MeResponse(
        uid: json['uid'] as String? ?? '',
        isAdmin: json['isAdmin'] as bool? ?? false,
        // Missing means no: an older backend that does not know about
        // subscriptions must not unlock subscriber features.
        isSubscriber: json['isSubscriber'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {'uid': uid, 'isAdmin': isAdmin, 'isSubscriber': isSubscriber};
}
