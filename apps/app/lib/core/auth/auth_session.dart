class AuthSession {
  const AuthSession({
    required this.userId,
    required this.email,
    required this.name,
    required this.roleKey,
    required this.roleName,
    required this.permissions,
    required this.propertyIds,
    required this.organizationId,
    required this.membershipId,
  });

  final String userId;
  final String email;
  final String name;
  final String roleKey;
  final String roleName;
  final Set<String> permissions;
  final Set<String> propertyIds;
  final String? organizationId;
  final String? membershipId;

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    final user = _mapFrom(json['user'], 'user');
    final role = _mapFrom(json['role'], 'role');

    return AuthSession(
      userId: _requiredString(user, 'id'),
      email: _requiredString(user, 'email'),
      name: _requiredString(user, 'name'),
      roleKey: _requiredString(role, 'key'),
      roleName: _requiredString(role, 'name'),
      permissions: _stringSet(json['permissions'], 'permissions'),
      propertyIds: _stringSet(json['propertyIds'], 'propertyIds'),
      organizationId: _optionalString(json['organizationId']),
      membershipId: _optionalString(json['membershipId']),
    );
  }

  bool can(String permission, {String? propertyId}) =>
      permissions.contains(permission) &&
      (propertyId == null ||
          roleKey == 'owner_admin' ||
          propertyIds.contains(propertyId));

  static Map<String, dynamic> _mapFrom(Object? value, String field) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw FormatException('Invalid authentication response: $field is missing');
  }

  static String _requiredString(Map<String, dynamic> json, String field) {
    final value = json[field];
    if (value is String && value.isNotEmpty) return value;
    throw FormatException('Invalid authentication response: $field is missing');
  }

  static String? _optionalString(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  static Set<String> _stringSet(Object? value, String field) {
    if (value is List && value.every((item) => item is String)) {
      return Set<String>.unmodifiable(value.cast<String>());
    }
    throw FormatException('Invalid authentication response: $field is invalid');
  }
}
