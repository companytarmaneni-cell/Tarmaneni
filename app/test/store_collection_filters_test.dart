import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/services/catalog_service.dart';
import 'package:lvc_tarmani/features/home/store_home_sections.dart';

void main() {
  testWidgets('store filters expose offers and trends beside categories', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    String? selectedCategoryId;
    StoreCollection? selectedCollection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StoreCatalogFilters(
            categories: [
              {'id': 'kids-id', 'name_ar': 'الولادي', 'name_en': 'Kids'},
            ],
            selectedCategoryId: null,
            selectedCollection: null,
            isArabic: true,
            onChanged: ({String? categoryId, StoreCollection? collection}) {
              selectedCategoryId = categoryId;
              selectedCollection = collection;
            },
          ),
        ),
      ),
    );

    expect(find.text('الكل'), findsOneWidget);
    expect(find.text('عروض وتخفيضات'), findsOneWidget);
    expect(find.text('ترندات'), findsOneWidget);
    expect(find.text('الولادي'), findsOneWidget);

    await tester.tap(find.text('عروض وتخفيضات'));
    await tester.pumpAndSettle();
    expect(selectedCategoryId, isNull);
    expect(selectedCollection, StoreCollection.deals);

    await tester.tap(find.text('ترندات'));
    await tester.pumpAndSettle();
    expect(selectedCategoryId, isNull);
    expect(selectedCollection, StoreCollection.trending);

    await tester.tap(find.text('الولادي'));
    await tester.pumpAndSettle();
    expect(selectedCategoryId, 'kids-id');
    expect(selectedCollection, isNull);

    await tester.tap(find.text('الكل'));
    await tester.pumpAndSettle();
    expect(selectedCategoryId, isNull);
    expect(selectedCollection, isNull);
  });
}
