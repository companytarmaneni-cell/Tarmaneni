import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/models/product.dart';
import '../../core/services/catalog_service.dart';
import '../../core/widgets/store_widgets.dart';

class StoreHeroBanner extends StatelessWidget {
  const StoreHeroBanner({
    super.key,
    required this.isArabic,
    required this.onShopNow,
  });

  final bool isArabic;
  final VoidCallback onShopNow;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [Color(0xFF172632), Color(0xFF294555)],
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: AppTheme.navy.withValues(alpha: 0.15),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        children: [
          PositionedDirectional(
            end: -48,
            top: -62,
            child: _GlowCircle(
              size: 190,
              color: AppTheme.gold.withValues(alpha: 0.13),
            ),
          ),
          PositionedDirectional(
            end: 56,
            bottom: -86,
            child: _GlowCircle(
              size: 170,
              color: Colors.white.withValues(alpha: 0.045),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(22, 22, 22, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.auto_awesome,
                      color: Color(0xFFE2C68E),
                      size: 16,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      isArabic ? 'مجموعة الموسم' : 'THE SEASON EDIT',
                      style: const TextStyle(
                        color: Color(0xFFE2C68E),
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  isArabic ? 'أناقة تبدأ من اختيارك' : 'Style starts with you',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    height: 1.22,
                    letterSpacing: isArabic ? 0 : -0.5,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  isArabic
                      ? 'اكتشف قطعاً مختارة لكل يوم ومناسبة'
                      : 'Discover thoughtful pieces for every day',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.78),
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: onShopNow,
                  icon: const Icon(Icons.shopping_bag_outlined, size: 18),
                  label: Text(isArabic ? 'تسوّق الآن' : 'Shop now'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFD0B17B),
                    foregroundColor: AppTheme.navy,
                    minimumSize: const Size(132, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
          PositionedDirectional(
            top: 18,
            end: 18,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: const Text(
                'TARMANI',
                style: TextStyle(
                  color: Color(0xFFE2C68E),
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.8,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class StoreCatalogFilters extends StatelessWidget {
  const StoreCatalogFilters({
    super.key,
    required this.categories,
    required this.selectedCategoryId,
    required this.selectedCollection,
    required this.isArabic,
    required this.onChanged,
  });

  final List<Map<String, dynamic>> categories;
  final String? selectedCategoryId;
  final StoreCollection? selectedCollection;
  final bool isArabic;
  final void Function({String? categoryId, StoreCollection? collection})
  onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 43,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: categories.length + 3,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, index) {
        final isAll = index == 0;
        final collection = switch (index) {
          1 => StoreCollection.deals,
          2 => StoreCollection.trending,
          _ => null,
        };
        final category = index < 3 ? null : categories[index - 3];
        final selected = isAll
            ? selectedCollection == null && selectedCategoryId == null
            : collection != null
            ? selectedCollection == collection
            : selectedCollection == null &&
                  selectedCategoryId == category!['id'];
        final label = isAll
            ? (isArabic ? 'الكل' : 'All')
            : collection == StoreCollection.deals
            ? (isArabic ? 'عروض وتخفيضات' : 'Offers')
            : collection == StoreCollection.trending
            ? (isArabic ? 'ترندات' : 'Trending')
            : '${category![isArabic ? 'name_ar' : 'name_en']}';
        final icon = collection == StoreCollection.deals
            ? Icons.local_offer_outlined
            : collection == StoreCollection.trending
            ? Icons.trending_up_rounded
            : null;

        return ChoiceChip(
          avatar: icon == null
              ? null
              : Icon(
                  icon,
                  size: 17,
                  color: selected ? Colors.white : AppTheme.gold,
                ),
          label: Text(label),
          selected: selected,
          showCheckmark: true,
          checkmarkColor: const Color(0xFFD0B17B),
          selectedColor: AppTheme.navy,
          backgroundColor: Colors.white,
          side: BorderSide(color: selected ? AppTheme.navy : AppTheme.outline),
          labelStyle: TextStyle(
            color: selected ? Colors.white : AppTheme.navy,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          onSelected: (_) {
            if (isAll) {
              onChanged();
            } else if (collection != null) {
              onChanged(collection: collection);
            } else {
              onChanged(categoryId: category!['id'] as String);
            }
          },
        );
      },
    ),
  );
}

class _GlowCircle extends StatelessWidget {
  const _GlowCircle({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );
}

class StoreProductCard extends StatelessWidget {
  const StoreProductCard({
    super.key,
    required this.product,
    required this.isArabic,
    required this.isFavorite,
    required this.favoriteBusy,
    this.isTrending = false,
    required this.onFavorite,
    required this.onOpen,
  });

  final Product product;
  final bool isArabic;
  final bool isFavorite;
  final bool favoriteBusy;
  final bool isTrending;
  final VoidCallback onFavorite;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSale =
        product.salePrice != null && product.salePrice! < product.price;
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: Color(0xFFE8E3D9)),
      ),
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0xFFF4F1EA)),
                  ProductImage(
                    path: product.imagePaths.firstOrNull,
                    fit: BoxFit.contain,
                  ),
                  PositionedDirectional(
                    top: 10,
                    end: 10,
                    child: Material(
                      color: Colors.white.withValues(alpha: 0.96),
                      shape: const CircleBorder(),
                      elevation: 2,
                      shadowColor: AppTheme.navy.withValues(alpha: 0.12),
                      child: IconButton(
                        tooltip: isFavorite
                            ? (isArabic
                                  ? 'إزالة من المفضلة'
                                  : 'Remove favorite')
                            : (isArabic
                                  ? 'أضف إلى المفضلة'
                                  : 'Add to favorites'),
                        onPressed: favoriteBusy ? null : onFavorite,
                        visualDensity: VisualDensity.compact,
                        icon: favoriteBusy
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                isFavorite
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                color: isFavorite
                                    ? const Color(0xFFB3261E)
                                    : AppTheme.navy,
                                size: 21,
                              ),
                      ),
                    ),
                  ),
                  if (product.isDemo || hasSale || isTrending)
                    PositionedDirectional(
                      top: 12,
                      start: 12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (product.isDemo)
                            _ProductBadge(
                              label: isArabic ? 'ديمو' : 'DEMO',
                              color: const Color(0xFF65408A),
                            ),
                          if (hasSale) ...[
                            if (product.isDemo) const SizedBox(height: 5),
                            _ProductBadge(
                              label: isArabic ? 'عرض' : 'SALE',
                              color: const Color(0xFF9F3E35),
                            ),
                          ],
                          if (isTrending) ...[
                            if (hasSale || product.isDemo)
                              const SizedBox(height: 5),
                            _ProductBadge(
                              label: isArabic ? 'ترند' : 'TRENDING',
                              color: AppTheme.navy,
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(13, 11, 13, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name(isArabic),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: AppTheme.navy,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          displayMoney(product.effectivePrice, isArabic),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: AppTheme.gold,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ),
                      if (hasSale) ...[
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            displayMoney(product.price, isArabic),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProductBadge extends StatelessWidget {
  const _ProductBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 10,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}
