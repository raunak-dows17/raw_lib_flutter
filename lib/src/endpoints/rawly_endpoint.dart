import '../models/intent.dart';
import '../models/json.dart';

/// A typed Rawly target.
///
/// Declare one per backend intent and call it through `RawlyClient.call`:
///
/// ```dart
/// const storiesList = RawlyEndpoint<StoriesQuery, StoryList>(
///   target: 'Stories:list',
///   encode: StoriesQuery.toJson,       // static or instance encoder
///   decode: StoryList.fromJson,
/// );
/// ```
class RawlyEndpoint<TInput, TOutput> {
  /// Creates an endpoint.
  const RawlyEndpoint({
    required this.target,
    required this.decode,
    this.kind = IntentKind.read,
    this.encode,
    this.defaultKey,
    this.cacheTtl,
    this.description,
  });

  /// `Resource:operation`, exactly as registered on the backend.
  final String target;

  /// The intent kind the handler expects.
  final IntentKind kind;

  /// Converts input into the JSON sent to the handler.
  final Json Function(TInput input)? encode;

  /// Converts the handler payload into [TOutput].
  final TOutput Function(Object? json) decode;

  /// Snapshot key to use when the caller does not pass one.
  final String? defaultKey;

  /// When set, successful read results are cached for this long.
  final Duration? cacheTtl;

  /// Optional description, useful for documentation and debugging tools.
  final String? description;

  /// True when this endpoint may be cached.
  bool get isCacheable => cacheTtl != null && kind == IntentKind.read;

  /// Builds the intent this endpoint sends.
  Intent toIntent({TInput? input, String? key}) {
    final encoder = encode;
    return Intent(
      kind: kind,
      target: target,
      input: input == null || encoder == null ? null : encoder(input),
      key: key ?? defaultKey,
    );
  }

  @override
  String toString() => 'RawlyEndpoint($target)';
}
