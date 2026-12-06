/// Storage for session secrets.
///
/// The core deliberately ships no platform plugin: implement this with
/// `flutter_secure_storage` (or any keystore) in the app, and use
/// [MemoryTokenStore] in tests.
///
/// ```dart
/// class SecureTokenStore implements TokenStore {
///   final _storage = const FlutterSecureStorage();
///
///   @override
///   Future<String?> read(String key) => _storage.read(key: key);
///
///   @override
///   Future<void> write(String key, String value) =>
///       _storage.write(key: key, value: value);
///
///   @override
///   Future<void> delete(String key) => _storage.delete(key: key);
///
///   @override
///   Future<void> clear() => _storage.deleteAll();
/// }
/// ```
abstract class TokenStore {
  /// Allows subclasses to be const.
  const TokenStore();

  /// Reads one value, or `null` when it is missing.
  Future<String?> read(String key);

  /// Writes one value.
  Future<void> write(String key, String value);

  /// Removes one value.
  Future<void> delete(String key);

  /// Removes every value this store owns.
  Future<void> clear();
}

/// An in-process [TokenStore] for tests and prototypes.
class MemoryTokenStore extends TokenStore {
  /// Creates an in-memory store.
  MemoryTokenStore([Map<String, String>? initial])
      : _values = <String, String>{...?initial};

  final Map<String, String> _values;

  /// A read-only view of the stored values.
  Map<String, String> get values => Map<String, String>.unmodifiable(_values);

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  @override
  Future<void> clear() async {
    _values.clear();
  }
}
