/// Who a cached response belongs to.
enum CacheScope {
  /// Keyed per signed-in user, so signing out or switching accounts never
  /// serves another user's cached data.
  user,

  /// Keyed only by request, for public data.
  global,
}

/// Storage for cached responses.
///
/// The core ships [MemoryCacheStore]. Apps that want disk caching implement
/// this interface (for example on top of `shared_preferences`, Hive, or
/// sqflite) and pass it through `RawLibClientConfig.cache`.
abstract class CacheStore {
  /// Allows subclasses to be const.
  const CacheStore();

  /// Returns the cached value for [key], or `null` when it is missing or
  /// expired.
  Future<Object?> read(String key);

  /// Stores [value] under [key], optionally expiring it after [ttl].
  Future<void> write(String key, Object value, {Duration? ttl});

  /// Removes one entry.
  Future<void> remove(String key);

  /// Removes every entry.
  Future<void> clear();
}

class _CacheEntry {
  _CacheEntry(this.value, this.expiresAt);

  final Object value;
  final DateTime? expiresAt;

  bool get isExpired {
    final expiresAt = this.expiresAt;
    return expiresAt != null && DateTime.now().isAfter(expiresAt);
  }
}

/// An in-process [CacheStore] with optional TTLs.
class MemoryCacheStore extends CacheStore {
  /// Creates an in-memory store.
  MemoryCacheStore({this.maxEntries = 200});

  /// Maximum number of live entries; the oldest is evicted beyond this.
  final int maxEntries;

  final Map<String, _CacheEntry> _entries = <String, _CacheEntry>{};

  /// Number of entries currently stored, including expired ones.
  int get length => _entries.length;

  @override
  Future<Object?> read(String key) async {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    if (entry.isExpired) return null;
    // Re-insert so the most recently used entry is evicted last.
    _entries[key] = entry;
    return entry.value;
  }

  @override
  Future<void> write(String key, Object value, {Duration? ttl}) async {
    _entries.remove(key);
    _entries[key] = _CacheEntry(
      value,
      ttl == null ? null : DateTime.now().add(ttl),
    );
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  @override
  Future<void> remove(String key) async {
    _entries.remove(key);
  }

  @override
  Future<void> clear() async {
    _entries.clear();
  }
}
