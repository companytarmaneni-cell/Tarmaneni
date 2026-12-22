import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:lvc_tarmani/core/app_config.dart';
import 'package:lvc_tarmani/core/settings/app_settings.dart';
import 'package:lvc_tarmani/core/state/cart_controller.dart';
import 'package:lvc_tarmani/features/auth/auth_gate.dart';
import 'package:lvc_tarmani/features/home/about_app_page.dart';
import 'package:lvc_tarmani/features/home/home_page.dart';
import 'package:lvc_tarmani/features/home/store_home_sections.dart';
import 'package:lvc_tarmani/main.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabasePublishableKey,
    );
  });

  testWidgets(
    'first launch skips connection setup and opens guest storefront',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AppSettings(preferences)),
            ChangeNotifierProvider(create: (_) => CartController(preferences)),
          ],
          child: const LvcTarmaniApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AuthGate), findsOneWidget);
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.text('متجر ترمانيني'), findsOneWidget);
      expect(find.text('إعداد المتجر'), findsNothing);
      expect(find.text('Supabase URL'), findsNothing);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('دخول المدير'), findsOneWidget);
      expect(find.text('عن التطبيق'), findsOneWidget);
      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(find.text('المفضلة'), findsNothing);
      expect(find.text('طلباتي'), findsNothing);
      expect(find.text('تسجيل الخروج'), findsNothing);

      await tester.tap(find.text('عن التطبيق'));
      await tester.pumpAndSettle();
      expect(find.byType(AboutAppPage), findsOneWidget);
      expect(find.text('البرمجة والتصميم'), findsOneWidget);
      expect(find.text('Muhammad Abdu Awad'), findsOneWidget);
      expect(find.text('kenan.awad@gmail.com'), findsOneWidget);
      expect(find.text('00963957382006'), findsOneWidget);
    },
  );

  testWidgets('Arabic store hero shows its copy and shopping action', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StoreHeroBanner(isArabic: true, onShopNow: () {}),
          ),
        ),
      ),
    );

    expect(find.text('أناقة تبدأ من اختيارك'), findsOneWidget);
    expect(find.text('تسوّق الآن'), findsOneWidget);
  });
}
