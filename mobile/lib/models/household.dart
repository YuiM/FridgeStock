class Household {
  const Household({
    required this.id,
    required this.name,
    required this.inviteCode,
    required this.deviceCount,
  });

  final String id;
  final String name;

  /// XXXX-XXXX
  final String inviteCode;

  /// 参加している端末の数
  final int deviceCount;

  factory Household.fromJson(Map<String, dynamic> json) => Household(
        id: json['id'] as String,
        name: json['name'] as String,
        inviteCode: json['invite_code'] as String,
        deviceCount: (json['device_count'] as num?)?.toInt() ?? 1,
      );
}

/// 家族の作成・参加の結果
class HouseholdSession {
  const HouseholdSession({required this.household, required this.token});

  final Household household;
  final String token;

  factory HouseholdSession.fromJson(Map<String, dynamic> json) => HouseholdSession(
        household: Household.fromJson(json['household'] as Map<String, dynamic>),
        token: json['token'] as String,
      );
}
