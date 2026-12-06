import 'package:raw_lib/raw_lib.dart';
import 'package:test/test.dart';

void main() {
  group('Snapshot parsing', () {
    test('reads successes, failures, and metadata', () {
      final snapshot = Snapshot.fromJson(<String, dynamic>{
        'results': <String, dynamic>{
          'me': <String, dynamic>{
            'ok': true,
            'data': <String, dynamic>{'id': 'user-1'},
          },
          'orders': <String, dynamic>{
            'ok': false,
            'error': <String, dynamic>{
              'code': 'NOT_FOUND',
              'message': 'No orders',
            },
          },
        },
        'meta': <String, dynamic>{
          'tookMs': 12,
          'executed': 2,
          'deduped': 1,
        },
      });

      expect(snapshot.meta.tookMs, 12);
      expect(snapshot.meta.executed, 2);
      expect(snapshot.meta.deduped, 1);
      expect(snapshot.keys, <String>['me', 'orders']);

      expect(snapshot.ok('me'), isTrue);
      expect(snapshot.ok('orders'), isFalse);
      expect(snapshot.ok('missing'), isFalse);
      expect(snapshot.has('missing'), isFalse);

      expect(snapshot.data<Map<String, dynamic>>('me'), <String, dynamic>{
        'id': 'user-1',
      });
      expect(snapshot.error('orders')?.code, 'NOT_FOUND');
      expect(snapshot.error('me'), isNull);
      expect(snapshot.failures.keys, <String>['orders']);
    });

    test('tolerates a missing meta object', () {
      final snapshot = Snapshot.fromJson(<String, dynamic>{
        'results': <String, dynamic>{
          'me': <String, dynamic>{'ok': true, 'data': 1},
        },
      });

      expect(snapshot.meta.tookMs, 0);
      expect(snapshot.meta.executed, 1);
    });

    test('throwIfFailed throws the first failure', () {
      final snapshot = Snapshot.fromJson(<String, dynamic>{
        'results': <String, dynamic>{
          'a': <String, dynamic>{'ok': true, 'data': 1},
          'b': <String, dynamic>{
            'ok': false,
            'error': <String, dynamic>{
              'code': 'FORBIDDEN',
              'message': 'nope',
            },
          },
        },
      });

      expect(snapshot.throwIfFailed, throwsA(isA<RawLibException>()));
    });

    test('round-trips through toJson', () {
      final original = Snapshot.fromJson(<String, dynamic>{
        'results': <String, dynamic>{
          'me': <String, dynamic>{
            'ok': true,
            'data': <String, dynamic>{'id': '1'}
          },
        },
        'meta': <String, dynamic>{'tookMs': 3, 'executed': 1, 'deduped': 0},
      });

      final again = Snapshot.fromJson(original.toJson());

      expect(
          again.data<Map<String, dynamic>>('me'), <String, dynamic>{'id': '1'});
      expect(again.meta.tookMs, 3);
    });
  });

  group('IntentResult', () {
    test('unwrap returns data or throws the failure', () {
      const success = IntentSuccess<int>(7);
      const failure = IntentFailure<int>(
        RawLibException(code: 'NOT_FOUND', message: 'gone'),
      );

      expect(success.unwrap(), 7);
      expect(success.valueOrNull(), 7);
      expect(failure.valueOrNull(), isNull);
      expect(() => failure.unwrap(), throwsA(isA<RawLibException>()));
    });

    test('fold and map handle both branches', () {
      const success = IntentSuccess<int>(2);
      const failure = IntentFailure<int>(
        RawLibException(code: 'TIMEOUT', message: 'slow'),
      );

      expect(success.fold((data) => 'ok:$data', (error) => 'err'), 'ok:2');
      expect(failure.fold((data) => 'ok', (error) => 'err:${error.code}'),
          'err:TIMEOUT');
      expect(success.map((data) => data * 3).unwrap(), 6);
      expect(failure.map((data) => data * 3).error?.code, 'TIMEOUT');
    });

    test('decodeIntentResult turns a missing result into BAD_RESPONSE', () {
      final result = decodeIntentResult<int>(
        null,
        (json) => json! as int,
        'me',
      );

      expect(result.error?.code, 'BAD_RESPONSE');
    });

    test('decodeIntentResult turns a throwing decoder into DECODE_ERROR', () {
      final result = decodeIntentResult<int>(
        const IntentSuccess<Object?>('not-an-int'),
        (json) => json! as int,
        'me',
      );

      expect(result.error?.code, 'DECODE_ERROR');
      expect(result.error?.kind, RawLibErrorKind.decoding);
    });
  });
}
