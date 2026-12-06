// ignore: deprecated_member_use
import 'package:flutter/material.dart' as material;

/// App-owned access to snackbars, dialogs, and bottom sheets.
///
/// `RawApp` registers one in the root scope. Services can call it without a
/// `BuildContext`; widgets can use the normal Material helpers.
class RawMessenger {
  /// Creates a messenger around app-owned keys.
  RawMessenger({
    required this.scaffoldMessengerKey,
    required this.navigatorKey,
  });

  /// Key for the app's `ScaffoldMessenger`.
  final material.GlobalKey<material.ScaffoldMessengerState>
      scaffoldMessengerKey;

  /// Key for the app's root `Navigator`.
  final material.GlobalKey<material.NavigatorState> navigatorKey;

  /// Shows a snackbar.
  void showSnackBar(material.SnackBar snackBar) {
    final messenger = scaffoldMessengerKey.currentState;
    if (messenger == null) {
      throw StateError('RawMessenger is not attached to a ScaffoldMessenger.');
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(snackBar);
  }

  /// Shows a dialog.
  Future<T?> showDialog<T>({
    required material.WidgetBuilder builder,
    bool barrierDismissible = true,
  }) {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return Future<T?>.value();
    return material.showDialog<T>(
      context: navigator.context,
      builder: builder,
      barrierDismissible: barrierDismissible,
    );
  }

  /// Shows a modal bottom sheet.
  Future<T?> showModalBottomSheet<T>({
    required material.WidgetBuilder builder,
    bool isScrollControlled = true,
  }) {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return Future<T?>.value();
    return material.showModalBottomSheet<T>(
      context: navigator.context,
      builder: builder,
      isScrollControlled: isScrollControlled,
    );
  }
}
