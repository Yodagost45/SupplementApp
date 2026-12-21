/// What a signed-in account may do. Stored as `account_type` on the user's
/// `users/{uid}` document in Firestore.
///
/// Guests have no account, so they have no type.
enum AccountType {
  /// Signed in, no subscription. What every new account starts as.
  basic('basic'),

  /// May generate results and see calendar stats.
  subscriber('subscriber'),

  /// Everything a subscriber can do, plus managing documents and
  /// questionnaires.
  admin('admin');

  const AccountType(this.wireName);

  /// How it is spelled in Firestore and in JSON.
  final String wireName;

  /// Missing or unknown values mean [basic]: a typo in the database must never
  /// grant more than the least.
  static AccountType parse(Object? value) {
    for (final type in values) {
      if (type.wireName == value) return type;
    }
    return basic;
  }

  bool get isAdmin => this == admin;

  /// Admins count as subscribers.
  bool get isSubscriber => this == subscriber || this == admin;
}

/// Response body of `GET /me`.
///
/// The backend reads the account type from Firestore and is the one that
/// enforces it, so the app asks here rather than reading the document itself:
/// both then always agree.
class MeResponse {
  const MeResponse({required this.uid, required this.accountType});

  final String uid;
  final AccountType accountType;

  bool get isAdmin => accountType.isAdmin;
  bool get isSubscriber => accountType.isSubscriber;

  factory MeResponse.fromJson(Map<String, dynamic> json) => MeResponse(
        uid: json['uid'] as String? ?? '',
        // An older backend sends only isAdmin.
        accountType: json.containsKey('accountType')
            ? AccountType.parse(json['accountType'])
            : (json['isAdmin'] == true ? AccountType.admin : AccountType.basic),
      );

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'accountType': accountType.wireName,
        'isAdmin': isAdmin,
        'isSubscriber': isSubscriber,
      };
}
