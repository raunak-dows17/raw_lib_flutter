# The raw_lib app framework

`raw_lib` 2.1 adds the ergonomics of GetX and the reliability of Bloc in the
same package as the HTTP client.

It is deliberately not a clone of either. The goal is:

- **GetX-simple:** `.obs`, `computed`, one-line scope registration, workers,
  typed routes.
- **Bloc-safe:** explicit async states, observable transitions, no
  `emit`-after-close crashes, no global service locator, testable without a
  global reset.
- **Flutter-first:** widgets live in `package:raw_lib/raw_lib.dart`; Dart-only
  scripts use `package:raw_lib/client.dart`.

## What was broken

| GetX | Fix |
|---|---|
| `Get.find` is a global hashmap lookup that fails at runtime. | `RawScope` is a tree with typed `RawKey<T>`, constructor injection, child scopes, and cycle detection. |
| Any code can reach and mutate any controller. | Stores are created and owned by a scope; UI reads them through `RawScopeProvider.of(context)`. |
| Lifecycle is implicit and route-dependent. | `onInit`, `onReady`, `onDispose`, `mounted`, reverse-order disposal, and automatic worker/command cancellation. |
| `Obx` can miss conditional dependencies. | `RawBuilder` re-tracks reads on every build; branches that stop reading a value stop listening to it. |
| `Obx` and `update()` are two mental models. | One primitive: `Readable<T>`. `RawStateStore` is built on it, not a parallel system. |
| Global navigator and context-free navigation. | `RawNav.of(context)` and an app-owned `RawMessenger`; no global navigator static. |

| Bloc | Fix |
|---|---|
| `emit` after `close` throws `StateError`. | `RawStateStore.emit` asserts in debug, drops with an observer event in release, and `RawCommand` checks lifecycle automatically. |
| Equal states are silently deduped. | `RawStateStore` notifies equal emits by default; `RawValue` exposes `equals` and `distinct: false`. |
| State explosion and boilerplate. | `RawAsync<T>` covers idle/loading/data/error; plain `RawValue` fields cover simple screens. |
| No built-in DI. | `RawScope` is part of the framework. |
| Event transformers and stale async results. | `RawCommandMode` plus run ids, cancellation, and stale-result guards. |
| Verbose tests. | `RawScope.test`, `RawRecorder`, and plain `expect`; no global teardown. |

## Reactive core

```dart
final count = RawValue(0);
final doubled = RawComputed(() => count.value * 2);

count.value = 1;                  // notifies once
count.update((value) => value + 1);
```

- `Readable<T>` is the read-only interface.
- `RawValue<T>` is writable.
- `RawComputed<T>` is lazy, cached, and re-tracks dependencies.
- `RawEffect` runs a side effect when its reads change.
- `RawTransaction.run(() { ... })` flushes each changed value once.
- `0.obs`, `''.obs`, `true.obs`, and `0.0.obs` are shorthand constructors.

Dependency tracking is synchronous and stack-based. A value only subscribes
when it is read inside a tracked computation (`RawBuilder`, `RawComputed`, or
`RawEffect`). Reading `value` in an event handler does not create a
subscription.

### Equality

`RawValue` notifies only when the new value differs by default. Pass
`distinct: false` when every write matters, or `equals:` for custom comparison.
`RawStateStore` uses `distinct: false` so a repeated state is still visible to
observers and listeners.

## Stores

```dart
class CounterStore extends RawStore {
  final count = 0.obs;
  late final doubled = computed(() => count.value * 2);

  @override
  void onInit() {
    ever(count, (value) => debugPrint('count: $value'));
  }

  void increment() => count.update((value) => value + 1);
}
```

- `obs` and `computed` register the value with the store.
- `ever`, `once`, `debounce`, and `interval` register workers with the store.
- `command` registers a `RawCommand` with the store.
- `listen` registers a subscription with the store.
- Everything is cancelled or disposed when the store is disposed.

`RawStateStore<S>` is the Cubit-like option:

```dart
class CheckoutStore extends RawStateStore<CheckoutState> {
  CheckoutStore() : super(const CheckoutIdle());

  void addItem(Item item) {
    final state = currentState;
    if (state is CheckoutCart) {
      emit(state.copyWith(items: [...state.items, item]));
    }
  }
}
```

## Scope and DI

```dart
final scope = RawScope.root()
  ..put(RawLibClient(baseUrl: 'https://api.example.com'))
  ..putLazy<CounterStore>((_) => CounterStore())
  ..putLazy<StoriesStore>(
    (scope) => StoriesStore(scope.read<RawLibClient>()),
  );
```

- `read` / `maybeRead` / `contains` fall back to the parent scope.
- Child registrations shadow parents.
- A scope disposes child scopes first, then its own instances in reverse order.
- `RawKey<T>` is available when two instances share a type.
- `RawScope.test()` creates an isolated scope for a test.
- Missing registrations throw with the requested type and the registered types.
- Lazy cycles throw `RawScopeException` instead of recursing forever.

In Flutter, `RawScopeProvider` creates and owns a child scope. `RawRoute.bind`
does the same for a route, so feature stores are disposed on pop.

## Async commands

```dart
final state = RawAsyncValue<StoryPage>();
final load = command<StoryPage>(state: state);

Future<void> fetch(int page) {
  return load.runWith((token) async {
    final result = await client.rawly.call(
      storiesList,
      input: page,
      cancelToken: token.toLibCancelToken(),
    );
    return result.unwrap();
  });
}
```

`RawAsync<T>` is a sealed union:

- `RawIdle`
- `RawLoading` (with optional previous data)
- `RawLoaded`
- `RawFailed` (with error, stack trace, and optional previous data)

`RawCommandMode` controls overlapping runs:

- `restartable` (default): cancel the old run and start the new one.
- `sequential`: queue runs.
- `droppable`: ignore a run while one is in flight.

Every run has an id and a cancellation token. Results from superseded runs never
overwrite fresh state, and a disposed command drops late completions.

## Router

```dart
final router = RawRouter(
  routes: <RawRoute>[
    RawRoute(path: '/', builder: (context, match) => const HomePage()),
    RawRoute(
      path: '/stories/:id',
      builder: (context, match) => StoryPage(id: match.params['id']!),
    ),
    RawRoute(
      path: '/files/*',
      builder: (context, match) => FilesPage(path: match.params['*']!),
    ),
  ],
  guard: (match) => auth.isSignedIn ? null : '/login',
);
```

- `:id` matches one segment and lands in `match.params`.
- `:id?` is optional when it is the last segment.
- `*` captures the rest of the path in `params['*']`.
- Query parameters are available in `match.query`.
- Static routes win over dynamic routes, which win over wildcards, regardless of
  declaration order.
- `route.pathFor({'id': '42'}, query: {'tab': 'comments'})` builds a location.
- `RawRouter.resolve` follows route redirects and guards with an eight-hop cap.
- `RawRouterDelegate` implements Flutter's `Router`/`Navigator` integration,
  including deep links and the system back button.
- `RawNav.of(context).push/replace/go/pop` is context-bound.

## Widgets

| Widget | Purpose |
|---|---|
| `RawScopeProvider` | Create or provide a scope. |
| `RawBuilder` | Rebuild on any reactive read inside the builder. |
| `RawSelector` | Rebuild only when the selected value changes. |
| `RawAsyncBuilder` | Render idle/loading/data/error branches. |
| `RawListener` | Side effects after a change, without rebuilding the child. |
| `RawApp` | `MaterialApp.router` + root scope + router + messenger. |

`RawBuilder` and `RawSelector` track dependencies during `build` and subscribe
only to what was read. If a branch stops reading a value, the subscription is
removed on the next build.

## Observability and testing

```dart
final scope = RawScope.root(
  observer: const RawLoggingObserver(verbose: false),
);
```

`RawObserver` receives store lifecycle, state changes, value changes, command
transitions, dropped emits, errors, and actions.

```dart
final scope = RawScope.test();
scope.putLazy<CounterStore>((_) => CounterStore());
final store = scope.read<CounterStore>();

final seen = <int>[];
store.count.listen(seen.add);
store.increment();

expect(seen, <int>[1]);
await scope.dispose();
```

There is no global state to reset between tests. `RawRecorder` and plain
`expect` replace `blocTest` ceremony.

## Design rules

1. **Ownership is explicit.** The scope that creates a store disposes it.
2. **Reads are tracked where they happen.** Only `RawBuilder`, `RawComputed`,
   and `RawEffect` subscribe.
3. **Async state is a value.** Commands write `RawAsync`; widgets render it.
4. **No global service locator.** Pass the scope or read it from `BuildContext`.
5. **No context-free navigation.** Use `RawNav` for widgets and `RawMessenger`
   for services.
6. **Equal-state emits are a policy, not a surprise.** Pick `distinct` or
   `equals` explicitly.
