import '../endpoints/batch.dart';
import '../endpoints/rawly_endpoint.dart';
import '../models/error.dart';
import '../models/intent.dart';
import '../models/json.dart';
import '../models/result.dart';
import '../models/snapshot.dart';
import 'cancel.dart';
import 'http.dart';
import 'request.dart';

/// Client for the `raw_lib/rawly` intent protocol.
///
/// One `POST` carries a batch of intents and returns one snapshot, so a screen
/// can fetch everything it needs in a single round trip:
///
/// ```dart
/// final snapshot = await client.rawly.query(<Intent>[
///   Intent.read('User:me', key: 'me'),
///   Intent.read('Stories:list', input: <String, dynamic>{'page': 1}),
/// ]);
/// ```
class RawlyClient {
  /// Creates a Rawly client.
  RawlyClient({
    required RawLibHttp http,
    this.path = '/api/rawly',
    bool? validateTargets,
    int? maxBatchSize,
  })  : _http = http,
        validateTargets = validateTargets ?? http.config.validateTargets,
        maxBatchSize = maxBatchSize ?? http.config.maxBatchSize;

  final RawLibHttp _http;

  /// Endpoint path, relative to the base URL.
  final String path;

  /// When true, targets are validated against `Resource:operation` before a
  /// request is sent.
  final bool validateTargets;

  /// Maximum intents per batch. `raw_lib` defaults to 32.
  final int maxBatchSize;

  /// Sends a batch of intents and returns the snapshot.
  Future<Snapshot> query(
    List<Intent> intents, {
    RawLibCancelToken? cancelToken,
  }) async {
    _validate(intents);

    final response = await _http.send(
      RawLibRequest(
        method: HttpMethod.post,
        path: path,
        body: <String, dynamic>{
          'intents': <Json>[
            for (final intent in intents) intent.toJson(),
          ],
        },
        idempotent: intents.every((intent) => intent.kind == IntentKind.read),
        cancelToken: cancelToken,
      ),
    );

    return _readSnapshot(response);
  }

  /// Alias of [query], matching the TypeScript client.
  Future<Snapshot> execute(
    List<Intent> intents, {
    RawLibCancelToken? cancelToken,
  }) {
    return query(intents, cancelToken: cancelToken);
  }

  /// Calls one typed endpoint and decodes its result.
  Future<IntentResult<TOutput>> call<TInput, TOutput>(
    RawlyEndpoint<TInput, TOutput> endpoint, {
    TInput? input,
    String? key,
    RawLibCancelToken? cancelToken,
  }) async {
    final intent = endpoint.toIntent(input: input, key: key);
    _validate(<Intent>[intent]);
    final resultKey = intent.key ?? endpoint.target;

    final response = await _http.send(
      RawLibRequest(
        method: HttpMethod.post,
        path: path,
        body: <String, dynamic>{
          'intents': <Json>[intent.toJson()],
        },
        idempotent: endpoint.kind == IntentKind.read,
        cacheTtl: endpoint.cacheTtl,
        cancelToken: cancelToken,
      ),
    );

    final snapshot = _readSnapshot(response);
    return decodeIntentResult<TOutput>(
      snapshot.result(resultKey),
      endpoint.decode,
      resultKey,
    );
  }

  /// Calls one target without a typed endpoint.
  ///
  /// Handy for quick scripts and tests; prefer [RawlyEndpoint] in app code.
  Future<IntentResult<Object?>> callTarget(
    String target, {
    IntentKind kind = IntentKind.read,
    Object? input,
    String? key,
    RawLibCancelToken? cancelToken,
  }) async {
    final intent = Intent(kind: kind, target: target, input: input, key: key);
    final snapshot = await query(<Intent>[intent], cancelToken: cancelToken);
    final resultKey = key ?? target;
    return snapshot.result(resultKey) ??
        IntentFailure<Object?>(
          RawLibException.badResponse(
            'Snapshot did not contain a result for `$resultKey`',
          ),
        );
  }

  /// Starts a typed batch.
  RawlyBatch batch() => RawlyBatch(this);

  void _validate(List<Intent> intents) {
    if (intents.isEmpty) {
      throw RawLibException.validation('`intents` must be a non-empty list');
    }
    if (intents.length > maxBatchSize) {
      throw RawLibException.validation(
        'A snapshot may contain at most $maxBatchSize intents',
      );
    }
    if (!validateTargets) return;

    for (final intent in intents) {
      final error = intentTargetError(intent.target);
      if (error != null) throw RawLibException.validation(error);
    }
  }

  Snapshot _readSnapshot(RawLibResponse response) {
    final json = response.json;
    if (!json.containsKey('results')) {
      throw RawLibException.badResponse(
        'Rawly response did not contain `results`',
        statusCode: response.statusCode,
        details: response.data,
      );
    }
    return Snapshot.fromJson(json);
  }
}
