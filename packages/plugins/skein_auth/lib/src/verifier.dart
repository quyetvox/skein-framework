import 'dart:async';

import 'package:skein/skein.dart';

import 'principal.dart';

/// Contract for verifying a raw bearer token (for example a JWT or opaque
/// API token) and resolving an [AuthPrincipal].
abstract class TokenVerifier {
  /// Verifies [token] and returns an [AuthPrincipal], or `null` if invalid.
  FutureOr<AuthPrincipal?> verify(
    String token, {
    required CancellationToken cancellationToken,
  });
}

/// Simple static token verifier intended for tests, local development, and
/// contract validation.
class StaticTokenVerifier implements TokenVerifier {
  /// Creates a [StaticTokenVerifier] from a map of `token -> AuthPrincipal`.
  StaticTokenVerifier(Map<String, AuthPrincipal> tokens)
      : _tokens = Map.unmodifiable(tokens);

  final Map<String, AuthPrincipal> _tokens;

  @override
  AuthPrincipal? verify(
    String token, {
    required CancellationToken cancellationToken,
  }) {
    cancellationToken.throwIfCancelled();
    return _tokens[token];
  }
}
