/// A named event that can be dispatched to a store for traceability.
///
/// Actions are optional. Most stores expose methods and mutate [RawValue]
/// fields directly; actions are for flows where an event log matters.
abstract class RawAction {
  /// Creates an action.
  const RawAction();

  /// Label used by observers and logs.
  String get debugName => runtimeType.toString();
}
