import '../client/cancel.dart';
import '../client/rawly_client.dart';
import '../models/error.dart';
import '../models/intent.dart';
import '../models/result.dart';
import '../models/snapshot.dart';
import 'rawly_endpoint.dart';

/// A typed reference to one intent inside a [RawlyBatch].
///
/// The key is filled in when the batch executes, using the same rules the
/// backend applies, so [RawlyBatch.result] can read the right snapshot entry.
class RawlyHandle<TOutput> {
  /// Creates a handle.
  RawlyHandle({required this.endpoint, required String key}) : _key = key;

  /// The endpoint this handle was created from.
  final RawlyEndpoint<dynamic, TOutput> endpoint;

  String _key;

  /// Snapshot key assigned to this intent.
  String get key => _key;

  @override
  String toString() => 'RawlyHandle($_key)';
}

class _BatchEntry {
  _BatchEntry({
    required this.endpoint,
    required this.input,
    required this.explicitKey,
    required this.handle,
  });

  final RawlyEndpoint<dynamic, dynamic> endpoint;
  final Object? input;
  final String? explicitKey;
  final RawlyHandle<dynamic> handle;
}

/// A typed Rawly batch.
///
/// ```dart
/// final batch = client.rawly.batch()
///   ..add(endpoints.userMe)
///   ..add(endpoints.storiesList, input: StoriesQuery(page: 1));
///
/// final snapshot = await batch.execute();
/// final me = batch.result(endpoints.userMe, snapshot);
/// ```
class RawlyBatch {
  /// Creates an empty batch bound to [client].
  RawlyBatch(this._client);

  final RawlyClient _client;
  final List<_BatchEntry> _entries = <_BatchEntry>[];

  /// Number of intents queued so far.
  int get length => _entries.length;

  /// True when nothing has been queued yet.
  bool get isEmpty => _entries.isEmpty;

  /// Queues one endpoint and returns a typed handle for its result.
  RawlyHandle<TOutput> add<TInput, TOutput>(
    RawlyEndpoint<TInput, TOutput> endpoint, {
    TInput? input,
    String? key,
  }) {
    final handle = RawlyHandle<TOutput>(
      endpoint: endpoint,
      key: key ?? endpoint.defaultKey ?? endpoint.target,
    );
    _entries.add(
      _BatchEntry(
        endpoint: endpoint,
        input: input,
        explicitKey: key,
        handle: handle,
      ),
    );
    return handle;
  }

  /// The intents this batch will send.
  List<Intent> get intents => <Intent>[
        for (final entry in _entries)
          entry.endpoint.toIntent(input: entry.input, key: entry.explicitKey),
      ];

  /// Sends the batch and returns the snapshot.
  ///
  /// Handle keys are updated to the keys the backend assigns.
  Future<Snapshot> execute({RawLibCancelToken? cancelToken}) async {
    if (_entries.isEmpty) {
      throw RawLibException.validation(
          'A batch must contain at least one intent');
    }

    final built = intents;
    final keys = assignIntentKeys(built);
    for (var index = 0; index < _entries.length; index++) {
      _entries[index].handle._key = keys[index];
    }

    return _client.query(built, cancelToken: cancelToken);
  }

  /// Reads a typed result out of [snapshot].
  IntentResult<TOutput> result<TOutput>(
    RawlyHandle<TOutput> handle,
    Snapshot snapshot,
  ) {
    return decodeIntentResult<TOutput>(
      snapshot.result(handle.key),
      handle.endpoint.decode,
      handle.key,
    );
  }

  /// Removes every queued intent.
  void clear() => _entries.clear();
}
