import '../auth/session_manager.dart';
import '../client/cancel.dart';
import '../client/raw_lib_client.dart';
import '../endpoints/rawly_endpoint.dart';
import '../models/auth.dart';
import '../models/json.dart';
import '../pagination/paginator.dart';
import 'async_value.dart';
import 'cancellation.dart';
import 'command.dart';
import 'store.dart';
import 'value.dart';

/// Links a state cancellation token to the HTTP client's token.
extension RawLibCancellation on RawCancellationToken {
  /// Creates a [RawLibCancelToken] that follows this token.
  RawLibCancelToken toLibCancelToken() {
    final token = RawLibCancelToken();
    onCancel((reason) => token.cancel(reason));
    return token;
  }
}

/// A store around one typed [RawlyEndpoint].
///
/// ```dart
/// class StoriesStore extends RawEndpointStore<StoryPage, int> {
///   StoriesStore(RawLibClient client)
///       : super(client: client, endpoint: storiesList);
/// }
///
/// final store = scope.read<StoriesStore>();
/// await store.load(input: 2);
/// ```
class RawEndpointStore<TOut, TIn> extends RawStore {
  /// Creates an endpoint store.
  RawEndpointStore({
    required this.client,
    required this.endpoint,
    RawCommandMode mode = RawCommandMode.restartable,
  }) : _mode = mode {
    own(state);
  }

  /// The client used for calls.
  final RawLibClient client;

  /// The typed endpoint.
  final RawlyEndpoint<TIn, TOut> endpoint;

  final RawCommandMode _mode;

  /// The latest async result.
  final RawAsyncValue<TOut> state = RawAsyncValue<TOut>();

  /// The command that owns concurrency and cancellation.
  late final RawCommand<TOut> loadCommand = command<TOut>(
    mode: _mode,
    state: state,
  );

  /// Calls the endpoint and updates [state].
  Future<RawAsync<TOut>> load({TIn? input}) {
    return loadCommand.runWith((token) async {
      final result = await client.rawly.call<TIn, TOut>(
        endpoint,
        input: input,
        cancelToken: token.toLibCancelToken(),
      );
      return result.unwrap();
    });
  }

  /// Cancels the in-flight call, if any.
  void cancel() => loadCommand.cancel();
}

/// A reactive wrapper around the existing [Paginator].
class RawPagedStore<T> extends RawStore {
  /// Creates a paginated store around [paginator].
  RawPagedStore(this.paginator)
      : state = RawValue<PaginationState<T>>(
          paginator.state,
          debugName: 'pagination',
        ) {
    own(state);
    listenStream(paginator.states, (next) => state.value = next);
  }

  /// The underlying paginator.
  final Paginator<T> paginator;

  /// The current pagination state.
  final RawValue<PaginationState<T>> state;

  /// Loads the first page.
  Future<void> loadFirst() => paginator.loadFirst();

  /// Loads the next page.
  Future<void> loadMore() => paginator.loadMore();

  /// Reloads the first page.
  Future<void> refresh() => paginator.refresh();

  /// Retries the last failed load.
  Future<void> retry() => paginator.retry();

  /// Clears loaded items.
  void reset() => paginator.reset();

  @override
  Future<void> onDispose() => paginator.dispose();
}

/// A reactive wrapper around [SessionManager].
class RawSessionStore<TUser> extends RawStore {
  /// Creates a session store.
  RawSessionStore(this.session)
      : state = RawValue<SessionState<TUser>>(
          session.state,
          debugName: 'session',
        ) {
    own(state);
    listenStream(session.states, (next) => state.value = next);
  }

  /// The underlying session manager.
  final SessionManager<TUser> session;

  /// The latest session state.
  final RawValue<SessionState<TUser>> state;

  /// Restores tokens from storage.
  Future<void> restore() => session.restore();

  /// Signs in.
  Future<AuthResponse<TUser>> login({
    required String email,
    required String password,
    Json extra = const <String, dynamic>{},
  }) {
    return session.login(email: email, password: password, extra: extra);
  }

  /// Registers and signs in.
  Future<AuthResponse<TUser>> register({
    required String email,
    required String password,
    String? username,
    String? displayName,
    Json extra = const <String, dynamic>{},
  }) {
    return session.register(
      email: email,
      password: password,
      username: username,
      displayName: displayName,
      extra: extra,
    );
  }

  /// Reloads the signed-in user.
  Future<TUser?> me() => session.me();

  /// Refreshes the access token.
  Future<bool> refresh() => session.refresh();

  /// Signs out and clears local state.
  Future<void> logout({bool revoke = true}) {
    return session.logout(revoke: revoke);
  }
}
