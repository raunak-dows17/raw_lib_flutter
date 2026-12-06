// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:raw_lib/raw_lib.dart';

class CounterStore extends RawStore {
  late final count = obs(0);
  late final doubled = computed(() => count.value * 2);

  void increment() => count.update((value) => value + 1);
}

void main() {
  final scope = RawScope.root()..putLazy<CounterStore>((_) => CounterStore());

  final router = RawRouter(
    routes: <RawRoute>[
      RawRoute(
        path: '/',
        builder: (context, match) => const HomePage(),
      ),
      RawRoute(
        path: '/stories/:id',
        builder: (context, match) => StoryPage(id: match.params['id']!),
      ),
    ],
  );

  runApp(
    RawApp(
      scope: scope,
      router: router,
      title: 'raw_lib state demo',
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
    ),
  );
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final counter = RawScopeProvider.of(context).read<CounterStore>();

    return Scaffold(
      appBar: AppBar(title: const Text('raw_lib state')),
      body: Center(
        child: RawBuilder(
          builder: (context) => Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text('count: ${counter.count.value}'),
              Text('doubled: ${counter.doubled.value}'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: counter.increment,
                child: const Text('increment'),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => RawNav.of(context).push('/stories/42'),
                child: const Text('open /stories/42'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StoryPage extends StatelessWidget {
  const StoryPage({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Story $id')),
      body: Center(child: Text('dynamic route parameter: $id')),
    );
  }
}
