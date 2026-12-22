import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/settings/app_settings.dart';
import 'package:lvc_tarmani/core/state/cart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/shared_preferences');
  late Map<String, Object> disk;
  late List<Completer<bool>> gates;
  late int active;
  late int peak;

  setUp(() {
    SharedPreferences.resetStatic();
    disk = {};
    gates = [];
    active = 0;
    peak = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'getAll' || call.method == 'getAllWithParameters') {
        return Map<String, Object>.from(disk);
      }
      if (call.method == 'setString') {
        final arguments = Map<String, dynamic>.from(call.arguments as Map);
        active++;
        if (active > peak) peak = active;
        final gate = Completer<bool>();
        gates.add(gate);
        final success = await gate.future;
        if (success) {
          disk[arguments['key'] as String] = arguments['value'] as String;
        }
        active--;
        return success;
      }
      throw StateError('Unexpected preferences call ${call.method}');
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    SharedPreferences.resetStatic();
  });

  Future<void> tick() => Future<void>.delayed(Duration.zero);

  test(
    'cart writes never overlap and switching waits for old identity writes',
    () async {
      final cart = CartController(await SharedPreferences.getInstance());
      await cart.loadForUser('alice');
      final first = cart.add(testProduct());
      final second = cart.setQuantity(cart.items.single.key, 3);
      final switchAccount = cart.loadForUser('bob');
      await tick();
      expect(gates.length, 1);
      expect(active, 1);
      expect(cart.items, isEmpty);
      gates[0].complete(true);
      await tick();
      expect(gates.length, 2);
      gates[1].complete(true);
      await Future.wait([first, second, switchAccount]);
      expect(peak, 1);
      expect(cart.userId, 'bob');
      expect(cart.items, isEmpty);
      final saved = jsonDecode(disk['flutter.cart.v1.alice'] as String) as Map;
      expect((saved['items'] as List).single['quantity'], 3);
      expect(disk.containsKey('flutter.cart.v1.bob'), isFalse);
      await cart.loadForUser('alice');
      expect(cart.count, 3);
      cart.dispose();
    },
  );

  test(
    'settings writes are serialized even when earlier write is slow',
    () async {
      final settings = AppSettings(await SharedPreferences.getInstance());
      final first = settings.setLanguage('en');
      final second = settings.setLanguage('ar');
      await tick();
      expect(gates.length, 1);
      gates[0].complete(true);
      await tick();
      expect(gates.length, 2);
      gates[1].complete(true);
      await tick();
      await Future.wait([first, second]);
      expect(peak, 1);
      expect(disk['flutter.language'], 'ar');
      settings.dispose();
    },
  );

  test(
    'failed write reports error but does not poison subsequent writes',
    () async {
      final settings = AppSettings(await SharedPreferences.getInstance());
      final first = settings.setLanguage('en');
      final failure = expectLater(first, throwsStateError);
      final second = settings.setLanguage('ar');
      await tick();
      gates[0].complete(false);
      await failure;
      await tick();
      expect(gates.length, 2);
      gates[1].complete(true);
      await second;
      expect(peak, 1);
      expect(disk['flutter.language'], 'ar');
      settings.dispose();
    },
  );
}
