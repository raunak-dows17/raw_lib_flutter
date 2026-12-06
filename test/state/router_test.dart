import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/state.dart';

void main() {
  group('RawRoutePattern', () {
    test('matches dynamic parameters and query strings', () {
      final pattern = RawRoutePattern.parse('/stories/:id');
      final match = pattern.match(Uri.parse('/stories/42?tab=comments'));

      expect(match, isNotNull);
      expect(match!.params['id'], '42');
      expect(match.query['tab'], 'comments');
    });

    test('does not match the wrong number of segments', () {
      final pattern = RawRoutePattern.parse('/stories/:id');
      expect(pattern.match(Uri.parse('/stories')), isNull);
      expect(pattern.match(Uri.parse('/stories/42/extra')), isNull);
    });

    test('supports a trailing optional parameter', () {
      final pattern = RawRoutePattern.parse('/stories/:id?');
      expect(pattern.match(Uri.parse('/stories'))?.params, isEmpty);
      expect(pattern.match(Uri.parse('/stories/42'))?.params['id'], '42');
    });

    test('supports a trailing wildcard', () {
      final pattern = RawRoutePattern.parse('/files/*');
      final match = pattern.match(Uri.parse('/files/a/b/c.txt'));
      expect(match?.params['*'], 'a/b/c.txt');
    });

    test('builds a path and query', () {
      final pattern = RawRoutePattern.parse('/stories/:id');
      expect(
        pattern.build(
          <String, String>{'id': '42'},
          query: <String, String>{'tab': 'comments'},
        ),
        '/stories/42?tab=comments',
      );
    });

    test('builds an optional path without the missing segment', () {
      final pattern = RawRoutePattern.parse('/stories/:id?');
      expect(pattern.build(<String, String>{}), '/stories');
    });
  });

  group('RawRouter', () {
    test('static routes win over dynamic routes', () {
      final router = RawRouter(
        routes: <RawRoute>[
          RawRoute(
            path: '/stories/:id',
            builder: (_, match) => const SizedBox(),
          ),
          RawRoute(
            path: '/stories/new',
            builder: (_, match) => const SizedBox(),
          ),
        ],
      );

      final match = router.match('/stories/new');
      expect(match.route?.path, '/stories/new');
      expect(match.params, isEmpty);
    });

    test('returns a not-found match', () {
      final router = RawRouter(
        routes: <RawRoute>[
          RawRoute(path: '/', builder: (_, match) => const SizedBox()),
        ],
      );

      expect(router.match('/missing').isNotFound, isTrue);
    });

    test('follows guards and redirects', () async {
      final router = RawRouter(
        routes: <RawRoute>[
          RawRoute(path: '/', builder: (_, match) => const SizedBox()),
          RawRoute(path: '/login', builder: (_, match) => const SizedBox()),
          RawRoute(
            path: '/private',
            builder: (_, match) => const SizedBox(),
            guards: <RawRouteGuard>[
              (match) => '/login?next=${match.location}',
            ],
          ),
        ],
      );

      final match = await router.resolve('/private');
      expect(match.path, '/login');
      expect(match.query['next'], '/private');
    });

    test('resolves a dynamic page through a global guard', () async {
      final router = RawRouter(
        routes: <RawRoute>[
          RawRoute(path: '/', builder: (_, match) => const SizedBox()),
          RawRoute(
            path: '/stories/:id',
            builder: (_, match) => const SizedBox(),
          ),
        ],
        guard: (match) {
          if (match.path == '/stories/42') return '/login';
          return null;
        },
      );

      final match = await router.resolve('/stories/42');
      expect(match.path, '/login');
    });
  });
}
