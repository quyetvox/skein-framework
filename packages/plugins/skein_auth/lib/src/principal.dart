import 'package:skein/skein.dart';

/// Represents an authenticated caller attached to a [RequestContext].
class AuthPrincipal {
  /// Creates an [AuthPrincipal].
  AuthPrincipal({
    required this.subject,
    Set<String> roles = const {},
    Map<String, Object?> claims = const {},
  })  : roles = Set.unmodifiable(roles),
        claims = Map.unmodifiable(claims);

  /// Unique subject identifier (for example user ID).
  final String subject;

  /// Assigned roles for authorization checks.
  final Set<String> roles;

  /// Additional token claims.
  final Map<String, Object?> claims;

  /// Returns `true` if this principal holds [role].
  bool hasRole(String role) => roles.contains(role);
}

/// Typed [ContextKey] used by `skein_auth` to store the authenticated
/// [AuthPrincipal] on [RequestContext].
const ContextKey<AuthPrincipal> authPrincipalKey =
    ContextKey<AuthPrincipal>('skein_auth.principal');

/// Convenience extension for accessing authentication state on [SkeinRequest].
extension SkeinAuthRequestExtension on SkeinRequest {
  /// Returns the authenticated [AuthPrincipal], or `null` if unauthenticated.
  AuthPrincipal? get principal => context.get(authPrincipalKey);

  /// Returns the authenticated [AuthPrincipal] or throws [UnauthorizedException].
  AuthPrincipal requirePrincipal() {
    final p = principal;
    if (p == null) {
      throw const UnauthorizedException('Authentication required.');
    }
    return p;
  }
}
