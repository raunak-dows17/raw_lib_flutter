/// Notification inbox and transport helpers.
///
/// ```dart
/// final center = RawNotificationCenter(
///   transport: RawSocketNotificationTransport(
///     client: socket,
///     channels: const <String>['user:42'],
///     ownsClient: true,
///   ),
/// );
/// await center.connect();
/// ```
library;

export 'src/notifications/center.dart';
export 'src/notifications/notification.dart';
export 'src/notifications/transport.dart';
