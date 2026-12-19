import 'dart:async';

import 'app.dart';
import 'container.dart';

/// Base contract for compile-time Skein modules.
///
/// Modules encapsulate a cohesive feature (such as auth, database access,
/// mail, or domain routes) and participate in two lifecycle phases:
///
/// 1. [register]: bind services and interfaces into the [Container].
/// 2. [boot]: wire routes, middleware, and cross-module integrations on [SkeinApp].
abstract class SkeinModule {
  /// Unique identifier for this module (for example `'auth'` or `'health'`).
  String get name;

  /// Names of other modules that must be registered and booted before this one.
  List<String> get dependsOn => const [];

  /// Registers bindings into [container] before any module is booted.
  FutureOr<void> register(Container container) {}

  /// Wires routes, middleware, and runtime hooks onto [app].
  FutureOr<void> boot(SkeinApp app) {}

  /// Releases resources when the application shuts down.
  FutureOr<void> dispose() {}
}
