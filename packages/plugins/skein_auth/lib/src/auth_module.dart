import 'dart:io';

import 'package:skein/skein.dart';

import 'principal.dart';
import 'verifier.dart';

/// Middleware that extracts a `Bearer` token from the `Authorization` header,
/// verifies it with [verifier], and attaches the [AuthPrincipal] to
/// [RequestContext].
///
/// Throws [UnauthorizedException] (`401`) if the token is missing or invalid.
Middleware requireAuth(TokenVerifier verifier) {
  return (Handler next) {
    return (SkeinRequest request) async {
      final header = request.headers.value(HttpHeaders.authorizationHeader);
      if (header == null || !header.startsWith('Bearer ')) {
        throw const UnauthorizedException('Missing Bearer token.');
      }

      final token = header.substring('Bearer '.length).trim();
      if (token.isEmpty) {
        throw const UnauthorizedException('Empty Bearer token.');
      }

      final principal = await verifier.verify(
        token,
        cancellationToken: request.cancellationToken,
      );
      if (principal == null) {
        throw const UnauthorizedException('Invalid or expired token.');
      }

      return next(
        request.withContext(
          request.context.withValue(authPrincipalKey, principal),
        ),
      );
    };
  };
}

/// Authorization middleware that requires the authenticated [AuthPrincipal]
/// to possess at least one of [allowedRoles].
///
/// Must run after [requireAuth]. Throws [UnauthorizedException] if
/// unauthenticated, or [ForbiddenException] (`403`) if lacking required roles.
Middleware requireAnyRole(Set<String> allowedRoles) {
  return (Handler next) {
    return (SkeinRequest request) {
      final principal = request.requirePrincipal();
      final permitted = allowedRoles.any(principal.hasRole);
      if (!permitted) {
        throw const ForbiddenException('Insufficient permissions.');
      }
      return next(request);
    };
  };
}

/// Optional [SkeinModule] that registers [TokenVerifier] in the application
/// [Container] using only public Core APIs.
class SkeinAuthModule extends SkeinModule {
  /// Creates a [SkeinAuthModule] backed by [verifier].
  SkeinAuthModule({required this.verifier});

  /// Token verifier registered into the DI container.
  final TokenVerifier verifier;

  @override
  String get name => 'skein_auth';

  @override
  void register(Container container) {
    container.registerSingleton<TokenVerifier>(verifier);
  }
}
