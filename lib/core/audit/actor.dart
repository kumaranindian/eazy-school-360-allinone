import '../permissions/user_role.dart';
import '../tenant/tenant_context.dart';

/// Who did something, as stored on the record it changed: the user id (for
/// the rules and the audit) plus a snapshot of the name and role at that
/// moment, so screens show "Priya Raman (Teacher)" and never a login email
/// (emails stay in the audit exports). Cross-cutting: receipts ("Collected
/// by"), leave ("Decided by"), expenses, payroll and attendance history.
class Actor {
  final String userId;
  final String name;

  /// The role's wire value (`TEACHER`, `FINANCE` ...).
  final String role;

  const Actor({required this.userId, required this.name, required this.role});

  factory Actor.of(TenantContext tenant) => Actor(
    userId: tenant.user.userId,
    name: tenant.user.name.trim(),
    role: tenant.role.wireValue,
  );

  /// "Name (Role)"; the role alone, or [fallback], when the name is missing.
  static String label(
    String? name,
    String? role, {
    String fallback = 'Someone',
  }) {
    final n = (name ?? '').trim();
    final r = _roleName(role);
    if (n.isEmpty) return r ?? fallback;
    return r == null ? n : '$n ($r)';
  }

  String get display => label(name, role);

  static String? _roleName(String? wire) {
    if (wire == null || wire.isEmpty) return null;
    for (final r in UserRole.values) {
      if (r.wireValue == wire) return r.displayName;
    }
    return null;
  }
}
