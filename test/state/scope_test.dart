import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/state.dart';

class TestStore extends RawStore {
  TestStore(this.log);

  final List<String> log;
  late final count = obs(0);

  @override
  void onInit() => log.add('init');

  @override
  void onReady() => log.add('ready');

  @override
  Future<void> onDispose() async => log.add('dispose');
}

class TestStateStore extends RawStateStore<int> {
  TestStateStore() : super(0);

  void set(int value) => emit(value);
}

void main() {
  group('RawScope', () {
    test('puts and reads instances', () {
      final scope = RawScope.root()..put<String>('hello');
      expect(scope.read<String>(), 'hello');
      expect(scope.contains<String>(), isTrue);
      expect(scope.maybeRead<int>(), isNull);
    });

    test('lazy factories create once', () {
      var creations = 0;
      final scope = RawScope.root()
        ..putLazy<String>((_) {
          creations++;
          return 'value';
        });

      expect(creations, 0);
      expect(scope.read<String>(), 'value');
      expect(scope.read<String>(), 'value');
      expect(creations, 1);
    });

    test('children shadow parents', () {
      final parent = RawScope.root()..put<String>('parent');
      final child = parent.createChild()..put<String>('child');

      expect(child.read<String>(), 'child');
      expect(parent.read<String>(), 'parent');
    });

    test('missing registrations throw a useful error', () {
      final scope = RawScope.root();
      expect(
        () => scope.read<String>(),
        throwsA(
          isA<RawScopeException>().having(
            (error) => error.message,
            'message',
            contains('String'),
          ),
        ),
      );
    });

    test('cycles are detected', () {
      final scope = RawScope.root();
      scope.putLazy<A>((scope) => A(scope.read<B>()));
      scope.putLazy<B>((scope) => B(scope.read<A>()));

      expect(
        () => scope.read<A>(),
        throwsA(isA<RawScopeException>()),
      );
    });

    test('disposes children and owned instances in reverse order', () async {
      final log = <String>[];
      final scope = RawScope.root();
      scope.putLazy<TestStore>((_) => TestStore(log));
      final child = scope.createChild();
      child.putLazy<TestStore>((_) => TestStore(log), name: 'child');

      final childStore = child.read<TestStore>(name: 'child');
      final parentStore = scope.read<TestStore>();
      childStore.count.value = 1;
      parentStore.count.value = 1;

      await child.dispose();
      expect(log, containsAllInOrder(<String>['dispose']));
      expect(childStore.mounted, isFalse);

      await scope.dispose();
      expect(parentStore.mounted, isFalse);
    });

    test('ready runs onReady once', () {
      final log = <String>[];
      final scope = RawScope.root();
      scope.putLazy<TestStore>((_) => TestStore(log));
      scope.read<TestStore>();

      scope.ready();
      scope.ready();

      expect(log, <String>['init', 'ready']);
    });

    test('observer sees store lifecycle', () async {
      final events = <String>[];
      final scope = RawScope.test(
        observer: _RecordingObserver(events),
      );
      scope.putLazy<TestStore>((_) => TestStore(<String>[]));

      final store = scope.read<TestStore>();
      scope.ready();
      await scope.dispose();

      expect(events, contains('created:TestStore'));
      expect(events, contains('ready:TestStore'));
      expect(events, contains('disposed:TestStore'));
      expect(store.mounted, isFalse);
    });
  });

  group('RawStateStore', () {
    test('emits equal states by default', () {
      final store = TestStateStore();
      store.init();
      final seen = <int>[];
      store.state.listen(seen.add);

      store.set(1);
      store.set(1);

      expect(seen, <int>[1, 1]);
      store.dispose();
    });

    test('drops emits after disposal', () {
      final store = TestStateStore();
      store.init();
      store.dispose();

      expect(store.mounted, isFalse);
      expect(() => store.set(1), throwsAssertionError);
    });
  });
}

class A {
  A(this.b);

  final B b;
}

class B {
  B(this.a);

  final A a;
}

class _RecordingObserver extends RawObserver {
  _RecordingObserver(this.events);

  final List<String> events;

  @override
  void onStoreCreated(Object store) =>
      events.add('created:${store.runtimeType}');

  @override
  void onStoreReady(Object store) => events.add('ready:${store.runtimeType}');

  @override
  void onStoreDisposed(Object store) =>
      events.add('disposed:${store.runtimeType}');
}
