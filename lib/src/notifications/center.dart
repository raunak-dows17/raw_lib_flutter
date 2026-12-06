import 'dart:async';

import '../state/readable.dart';
import '../state/store.dart';
import '../state/value.dart';
import 'notification.dart';
import 'transport.dart';

/// Local persistence for notifications.
abstract interface class RawNotificationStore {
  /// Loads previously saved notifications.
  Future<List<RawNotification>> load();

  /// Saves the current notifications.
  Future<void> save(List<RawNotification> notifications);

  /// Removes all notifications.
  Future<void> clear();
}

/// A memory-backed notification store for tests and prototypes.
class MemoryNotificationStore implements RawNotificationStore {
  MemoryNotificationStore([List<RawNotification>? initial])
      : _values = <RawNotification>[...?initial];

  final List<RawNotification> _values;

  @override
  Future<List<RawNotification>> load() async {
    return List<RawNotification>.unmodifiable(_values);
  }

  @override
  Future<void> save(List<RawNotification> notifications) async {
    _values
      ..clear()
      ..addAll(notifications);
  }

  @override
  Future<void> clear() async {
    _values.clear();
  }
}

/// Presents a notification through the platform.
abstract interface class RawLocalNotificationPresenter {
  /// Shows [notification].
  Future<void> show(RawNotification notification);

  /// Cancels a notification.
  Future<void> cancel(String id);

  /// Cancels everything.
  Future<void> cancelAll();
}

/// Connection state of the notification center.
enum RawNotificationConnectionState {
  disconnected,
  connecting,
  connected,
  reconnecting,
}

/// A persistent, reactive inbox for Rawly notifications.
class RawNotificationCenter extends RawStore {
  /// Creates a notification center.
  RawNotificationCenter({
    required this.transport,
    this.store,
    this.presenter,
    this.maxNotifications = 200,
  }) {
    own(notifications);
    own(unreadCount);
    own(connection);
  }

  /// Network transport.
  final RawNotificationTransport transport;

  /// Optional persistence.
  final RawNotificationStore? store;

  /// Optional local OS presenter.
  final RawLocalNotificationPresenter? presenter;

  /// Maximum retained notifications.
  final int maxNotifications;

  /// Current notifications, newest first.
  final RawValue<List<RawNotification>> notifications =
      RawValue<List<RawNotification>>(<RawNotification>[],
          debugName: 'notifications');

  /// Unread count.
  final RawValue<int> unreadCount =
      RawValue<int>(0, debugName: 'unreadNotifications');

  /// Connection state.
  final RawValue<RawNotificationConnectionState> connection =
      RawValue<RawNotificationConnectionState>(
    RawNotificationConnectionState.disconnected,
    debugName: 'notificationConnection',
  );

  StreamSubscription<RawNotification>? _subscription;
  bool _connected = false;

  /// Loads persisted notifications and starts the transport.
  Future<void> connect() async {
    if (_connected) return;
    _connected = true;
    connection.value = RawNotificationConnectionState.connecting;

    final saved = await store?.load();
    if (saved != null && saved.isNotEmpty) {
      _replace(saved);
    }

    try {
      // Resume after the newest persisted notification so a cold start does
      // not replay the whole inbox, and a reconnect does not duplicate it.
      await transport.connect(cursor: _resumeCursor());
    } catch (error, stackTrace) {
      connection.value = RawNotificationConnectionState.reconnecting;
      observer.onError(this, error, stackTrace);
      rethrow;
    }

    _subscription = transport.notifications.listen(
      _onNotification,
      onError: (Object error, StackTrace stackTrace) {
        connection.value = RawNotificationConnectionState.reconnecting;
        observer.onError(this, error, stackTrace);
      },
      onDone: () {
        connection.value = RawNotificationConnectionState.reconnecting;
      },
    );

    connection.value = RawNotificationConnectionState.connected;
  }

  String? _resumeCursor() {
    RawNotification? latest;
    for (final notification in notifications.value) {
      if (notification.cursor.isEmpty) continue;
      if (latest == null || notification.createdAt.isAfter(latest.createdAt)) {
        latest = notification;
      }
    }
    return latest?.cursor;
  }

  /// Marks notifications as read and acknowledges them.
  Future<void> markRead(Iterable<String> ids) async {
    final selected = ids.toSet();
    if (selected.isEmpty) return;
    final next = <RawNotification>[];
    for (final notification in notifications.value) {
      next.add(
        selected.contains(notification.id)
            ? notification.copyWith(read: true)
            : notification,
      );
    }
    _replace(next);
    await store?.save(notifications.value);
    await transport.ack(selected.toList());
  }

  /// Marks everything as read.
  Future<void> markAllRead() {
    return markRead(notifications.value.map((notification) => notification.id));
  }

  /// Clears the inbox.
  Future<void> clear() async {
    _replace(const <RawNotification>[]);
    await store?.clear();
    await presenter?.cancelAll();
  }

  /// Releases the transport and subscriptions.
  @override
  Future<void> onDispose() async {
    await _subscription?.cancel();
    _subscription = null;
    await transport.close();
    await presenter?.cancelAll();
  }

  void _onNotification(RawNotification notification) {
    if (notification.id.isEmpty) return;
    final current = notifications.value;
    if (current.any((existing) => existing.id == notification.id)) return;

    final next = <RawNotification>[notification, ...current]
      ..sort((left, right) => right.cursor.compareTo(left.cursor));
    _replace(
      next.length > maxNotifications ? next.sublist(0, maxNotifications) : next,
    );
    unawaited(store?.save(notifications.value));
    unawaited(presenter?.show(notification));
  }

  void _replace(List<RawNotification> next) {
    notifications.value = List<RawNotification>.unmodifiable(next);
    unreadCount.value = next.where((notification) => !notification.read).length;
  }

  /// Read-only notification list.
  Readable<List<RawNotification>> get list => notifications;
}
