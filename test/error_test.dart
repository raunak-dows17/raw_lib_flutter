import 'package:raw_lib/raw_lib.dart';
import 'package:test/test.dart';

void main() {
  group('RawLibException.fromJson', () {
    test('reads an HTTP error envelope', () {
      final error = RawLibException.fromJson(<String, dynamic>{
        'error': <String, dynamic>{
          'code': 'VALIDATION_FAILED',
          'message': 'Please check the highlighted fields',
          'details': <String, dynamic>{
            'issues': <Object>[
              <String, dynamic>{'path': 'email', 'message': 'Invalid email'},
            ],
          },
          'requestId': 'req-1',
        },
      }, statusCode: 400);

      expect(error.code, 'VALIDATION_FAILED');
      expect(error.kind, RawLibErrorKind.validation);
      expect(error.statusCode, 400);
      expect(error.requestId, 'req-1');
      expect(error.fieldErrors, hasLength(1));
      expect(error.fieldErrors.first.path, 'email');
      expect(error.toUserMessage(), 'Please check the highlighted fields');
    });

    test('reads a Rawly intent error shape', () {
      final error = RawLibException.fromJson(<String, dynamic>{
        'code': 'UNKNOWN_INTENT',
        'message': 'No handler is registered for `Nope:list`',
      });

      expect(error.kind, RawLibErrorKind.unknownIntent);
      expect(error.isRetryable, isFalse);
    });

    test('falls back to a status-derived code and message', () {
      final error = RawLibException.fromJson(
        <String, dynamic>{},
        statusCode: 503,
      );

      expect(error.code, 'INTERNAL_ERROR');
      expect(error.kind, RawLibErrorKind.server);
      expect(error.isRetryable, isTrue);
      expect(error.message, contains('503'));
    });

    test('keeps unknown backend codes intact', () {
      final error = RawLibException.fromJson(<String, dynamic>{
        'error': <String, dynamic>{
          'code': 'story_locked',
          'message': 'Story is locked',
        },
      }, statusCode: 409);

      expect(error.code, 'story_locked');
      expect(error.kind, RawLibErrorKind.conflict);
    });
  });

  group('kind mapping', () {
    test('maps token and OTP codes to unauthorized', () {
      for (final code in <String>[
        'TOKEN_EXPIRED',
        'SESSION_REVOKED',
        'OTP_INVALID',
        'FINGERPRINT_MISMATCH',
      ]) {
        expect(
          RawLibException.kindFor(code: code),
          RawLibErrorKind.unauthorized,
          reason: code,
        );
      }
    });

    test('maps statuses when the code is unknown', () {
      expect(
        RawLibException.kindFor(code: 'weird', statusCode: 401),
        RawLibErrorKind.unauthorized,
      );
      expect(
        RawLibException.kindFor(code: 'weird', statusCode: 429),
        RawLibErrorKind.rateLimited,
      );
    });
  });

  group('field errors', () {
    test('reads a plain issue list', () {
      const error = RawLibException(
        code: 'VALIDATION_FAILED',
        message: 'invalid',
        details: <Object>[
          <String, dynamic>{'path': 'title', 'message': 'Required'},
          <String, dynamic>{'path': 'tags[0]', 'message': 'Too long'},
        ],
      );

      expect(error.fieldErrors.map((issue) => issue.path), <String>[
        'title',
        'tags[0]',
      ]);
    });

    test('flattens zod-style path arrays', () {
      const error = RawLibException(
        code: 'VALIDATION_FAILED',
        message: 'invalid',
        details: <String, dynamic>{
          'issues': <Object>[
            <String, dynamic>{
              'path': <Object>['profile', 'email'],
              'message': 'Invalid',
            },
          ],
        },
      );

      expect(error.fieldErrors.single.path, 'profile.email');
    });
  });

  group('retryability', () {
    test('network, timeout, and 429 are retryable', () {
      expect(RawLibException.network('offline').isRetryable, isTrue);
      expect(RawLibException.timeout('slow').isRetryable, isTrue);
      expect(
        const RawLibException(
          code: 'RATE_LIMITED',
          message: 'slow down',
          kind: RawLibErrorKind.rateLimited,
        ).isRetryable,
        isTrue,
      );
    });

    test('client errors are not retryable', () {
      expect(
        const RawLibException(
          code: 'VALIDATION_FAILED',
          message: 'bad input',
          kind: RawLibErrorKind.validation,
          statusCode: 400,
        ).isRetryable,
        isFalse,
      );
    });
  });

  group('user messages', () {
    test('falls back to a per-kind default', () {
      const error = RawLibException(
        code: 'NETWORK_ERROR',
        message: '   ',
        kind: RawLibErrorKind.network,
      );

      expect(error.toUserMessage(), 'Check your connection and try again.');
    });
  });

  group('RetryPolicy', () {
    test('stops at maxAttempts', () {
      const policy = RetryPolicy(maxAttempts: 2);
      final error = RawLibException.network('offline');

      expect(policy.shouldRetry(error, 0), isTrue);
      expect(policy.shouldRetry(error, 1), isFalse);
    });

    test('grows the delay and respects Retry-After', () {
      const policy = RetryPolicy(
        initialDelay: Duration(milliseconds: 100),
        multiplier: 2,
        maxDelay: Duration(seconds: 5),
      );

      expect(policy.delayFor(0).inMilliseconds, 100);
      expect(policy.delayFor(2).inMilliseconds, 400);
      expect(
        policy.delayFor(0, retryAfter: const Duration(seconds: 2)).inSeconds,
        2,
      );
    });
  });
}
