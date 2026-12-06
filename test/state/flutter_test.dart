// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/state.dart';

void main() {
  testWidgets('RawBuilder rebuilds when a read value changes', (tester) async {
    final count = RawValue(0);
    var builds = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawBuilder(
          builder: (context) {
            builds++;
            return Text('${count.value}');
          },
        ),
      ),
    );

    expect(find.text('0'), findsOneWidget);
    final initialBuilds = builds;

    count.value = 1;
    await tester.pump();

    expect(find.text('1'), findsOneWidget);
    expect(builds, greaterThan(initialBuilds));
  });

  testWidgets('RawBuilder re-tracks conditional dependencies', (tester) async {
    final useA = RawValue(true);
    final a = RawValue('a');
    final b = RawValue('b');
    var builds = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawBuilder(
          builder: (context) {
            builds++;
            return Text(useA.value ? a.value : b.value);
          },
        ),
      ),
    );

    expect(find.text('a'), findsOneWidget);
    final afterFirstBuild = builds;

    b.value = 'b2';
    await tester.pump();
    expect(builds, afterFirstBuild);

    useA.value = false;
    await tester.pump();
    expect(find.text('b2'), findsOneWidget);
  });

  testWidgets('RawSelector only rebuilds when the selected value changes',
      (tester) async {
    final source = RawValue(0, distinct: false);
    var builds = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawSelector<int, int>(
          value: source,
          select: (value) => value % 2,
          builder: (context, parity) {
            builds++;
            return Text('$parity');
          },
        ),
      ),
    );

    expect(find.text('0'), findsOneWidget);
    final initialBuilds = builds;

    // 0 -> 2 changes the source but not the selected parity.
    source.value = 2;
    await tester.pump();
    expect(builds, initialBuilds);

    source.value = 1;
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    expect(builds, greaterThan(initialBuilds));
  });

  testWidgets('RawScopeProvider reads the nearest scope', (tester) async {
    final scope = RawScope.root()..put<String>('root');
    final childScope = scope.createChild()..put<String>('child');

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawScopeProvider.value(
          scope: childScope,
          child: Builder(
            builder: (context) => Text(context.rawRead<String>()),
          ),
        ),
      ),
    );

    expect(find.text('child'), findsOneWidget);
    await scope.dispose();
  });

  testWidgets('RawAsyncBuilder switches branches', (tester) async {
    final state = RawAsyncValue<String>();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RawAsyncBuilder<String>(
          value: state,
          idle: (context) => const Text('idle'),
          loading: (context, previous) => const Text('loading'),
          data: (context, data) => Text('data $data'),
          error: (context, error, stack, previous) => Text('error $error'),
        ),
      ),
    );

    expect(find.text('idle'), findsOneWidget);

    state.loaded('ok');
    await tester.pump();
    expect(find.text('data ok'), findsOneWidget);

    state.failed(StateError('bad'), StackTrace.current);
    await tester.pump();
    expect(find.textContaining('error'), findsOneWidget);
  });

  testWidgets('RawApp routes to /stories/:id', (tester) async {
    final scope = RawScope.root();
    final router = RawRouter(
      routes: <RawRoute>[
        RawRoute(
          path: '/',
          builder: (context, match) => const Scaffold(body: Text('home')),
        ),
        RawRoute(
          path: '/stories/:id',
          builder: (context, match) => Scaffold(
            body: Text('story ${match.params['id']}'),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      RawApp(
        scope: scope,
        router: router,
        disposeScope: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);

    final context = tester.element(find.text('home'));
    await RawNav.of(context).push('/stories/42');
    await tester.pumpAndSettle();

    expect(find.text('story 42'), findsOneWidget);
  });

  testWidgets('RawRoute.bind creates a route-scoped store', (tester) async {
    final scope = RawScope.root();
    final log = <String>[];

    final router = RawRouter(
      routes: <RawRoute>[
        RawRoute(
          path: '/',
          builder: (context, match) => const Scaffold(body: Text('home')),
        ),
        RawRoute(
          path: '/detail',
          bind: (routeScope) {
            routeScope.putLazy<TestRouteStore>((_) => TestRouteStore(log));
          },
          builder: (context, match) {
            final store = RawScopeProvider.of(context).read<TestRouteStore>();
            return Scaffold(body: Text('detail ${store.label}'));
          },
        ),
      ],
    );

    await tester.pumpWidget(
      RawApp(scope: scope, router: router, disposeScope: false),
    );
    await tester.pumpAndSettle();

    final context = tester.element(find.text('home'));
    await RawNav.of(context).push('/detail');
    await tester.pumpAndSettle();

    expect(find.text('detail route'), findsOneWidget);

    await RawNav.of(tester.element(find.text('detail route'))).go('/');
    await tester.pumpAndSettle();

    expect(log, contains('dispose'));
  });
}

class TestRouteStore extends RawStore {
  TestRouteStore(this.log);

  final List<String> log;
  final String label = 'route';

  @override
  Future<void> onDispose() async => log.add('dispose');
}
