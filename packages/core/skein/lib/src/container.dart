/// A simple, explicit, reflection-free dependency injection container.
class Container {
  final Map<Type, Object?> _singletons = {};
  final Map<Type, Object Function(Container)> _lazySingletons = {};
  final Map<Type, Object Function(Container)> _factories = {};

  /// Registers an already-constructed singleton instance for type [T].
  void registerSingleton<T extends Object>(T instance) {
    _lazySingletons.remove(T);
    _factories.remove(T);
    _singletons[T] = instance;
  }

  /// Registers a lazily constructed singleton for type [T].
  ///
  /// The [builder] is called at most once, on first resolution.
  void registerLazySingleton<T extends Object>(
    T Function(Container container) builder,
  ) {
    _singletons.remove(T);
    _factories.remove(T);
    _lazySingletons[T] = builder;
  }

  /// Shorthand alias for [registerLazySingleton].
  void registerLazy<T extends Object>(
    T Function(Container container) builder,
  ) {
    registerLazySingleton<T>(builder);
  }

  /// Registers a factory for type [T] that creates a new instance on each call.
  void registerFactory<T extends Object>(
    T Function(Container container) builder,
  ) {
    _singletons.remove(T);
    _lazySingletons.remove(T);
    _factories[T] = builder;
  }

  /// Returns `true` if a binding exists for type [T].
  bool has<T extends Object>() =>
      _singletons.containsKey(T) ||
      _lazySingletons.containsKey(T) ||
      _factories.containsKey(T);

  /// Resolves an instance of type [T] or throws a [StateError] if not found.
  T get<T extends Object>() {
    final value = tryGet<T>();
    if (value == null) {
      throw StateError('No dependency registered for type $T.');
    }
    return value;
  }

  /// Resolves an instance of type [T], or returns `null` if not registered.
  T? tryGet<T extends Object>() {
    if (_singletons.containsKey(T)) {
      return _singletons[T] as T;
    }
    final lazy = _lazySingletons[T];
    if (lazy != null) {
      final instance = lazy(this) as T;
      _singletons[T] = instance;
      _lazySingletons.remove(T);
      return instance;
    }
    final factory = _factories[T];
    if (factory != null) {
      return factory(this) as T;
    }
    return null;
  }
}
