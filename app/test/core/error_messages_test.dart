import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/services/error_messages.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'all SQL business failures map to curated Arabic and English messages',
    () {
      const tokens = [
        'auth_required',
        'account_unverified',
        'invalid_input',
        'invalid_items',
        'duplicate_items',
        'request_conflict',
        'orders_closed',
        'product_unavailable',
        'variant_required',
        'insufficient_stock',
        'variant_unavailable',
        'invalid_price',
        'order_total_out_of_range',
        'forbidden',
        'order_not_found',
        'invalid_transition',
        'stock_reference_missing',
        'invalid_stock',
        'category_unavailable',
        'product_has_unsettled_orders',
        'duplicate_variants',
        'invalid_image_path',
      ];
      final generic = friendlyError(Exception('unknown'), false);
      for (final token in tokens) {
        final error = PostgrestException(
          message: token,
          code: 'P0001',
          details: 'SECRET SQL',
        );
        final english = friendlyError(error, false);
        final arabic = friendlyError(error, true);
        expect(english, isNot(generic), reason: token);
        expect(arabic, isNot(english), reason: token);
        expect(english, isNot(contains(token)), reason: token);
        expect(english, isNot(contains('SECRET')));
        expect(arabic, isNot(contains('SECRET')));
      }
    },
  );

  test('known auth errors translate by code or established exact message', () {
    expect(
      friendlyError(const AuthException('Invalid login credentials'), false),
      'The email or password is incorrect.',
    );
    expect(
      friendlyError(
        const AuthException('Private details', code: 'email_not_confirmed'),
        false,
      ),
      contains('verify'),
    );
    expect(
      friendlyError(
        const AuthException('Private details', statusCode: '429'),
        false,
      ),
      contains('Too many'),
    );
  });

  test('local cart errors and SQL policy codes map safely', () {
    expect(
      friendlyError(StateError('insufficient_stock'), false),
      contains('quantity'),
    );
    expect(
      friendlyError(ArgumentError('invalid_quantity'), true),
      contains('كمية'),
    );
    expect(
      friendlyError(
        const PostgrestException(message: 'SECRET relation', code: '42501'),
        false,
      ),
      contains('permission'),
    );
    expect(
      friendlyError(TimeoutException('private url'), false),
      contains('timed out'),
    );
  });

  test('unknown exceptions never echo raw messages, hints or details', () {
    const sensitive = 'postgres password=SECRET table=profiles 10.1.2.3';
    final errors = <Object>[
      Exception(sensitive),
      StateError(sensitive),
      const PostgrestException(
        message: sensitive,
        code: 'XX999',
        details: sensitive,
        hint: sensitive,
      ),
      const AuthException(sensitive, code: 'unknown_private_code'),
      const StorageException(sensitive),
    ];
    for (final error in errors) {
      expect(
        friendlyError(error, false),
        'Unable to complete the operation. Please try again.',
      );
      expect(friendlyError(error, true), isNot(contains('SECRET')));
    }
  });
}
