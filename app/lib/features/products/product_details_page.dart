import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_theme.dart';
import '../../core/models/product.dart';
import '../../core/services/catalog_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../../core/state/cart_controller.dart';
import '../../core/widgets/store_widgets.dart';
import '../auth/auth_actions.dart';
import '../cart/cart_page.dart';

class ProductDetailsPage extends StatefulWidget {
  final Product product;
  const ProductDetailsPage({super.key, required this.product});

  @override
  State<ProductDetailsPage> createState() => _ProductDetailsPageState();
}

class _ProductDetailsPageState extends State<ProductDetailsPage> {
  late Product product;
  final service = CatalogService(Supabase.instance.client);
  ProductVariant? selected;
  bool favorite = false;
  bool favoriteBusy = false;
  bool refreshing = true;
  bool addingToCart = false;
  bool loaded = false;
  bool _viewActivityStarted = false;
  int imageIndex = 0;
  String? error;

  bool get _hasVariantRows => product.variants.isNotEmpty;

  List<ProductVariant> get _activeVariants =>
      product.variants.where((variant) => variant.isActive).toList();

  int get _availableStock =>
      _hasVariantRows ? selected?.stock ?? 0 : product.stock;

  bool get _canAddToCart =>
      loaded &&
      !refreshing &&
      !addingToCart &&
      product.isActive &&
      !product.isDemo &&
      _availableStock > 0 &&
      (!_hasVariantRows || selected != null);

  @override
  void initState() {
    super.initState();
    product = widget.product;
    refresh();
  }

  Future<void> refresh() async {
    final preferredVariantId = selected?.id;
    setState(() {
      refreshing = true;
      error = null;
    });
    try {
      final fresh = await service.product(product.id);
      var isFavorite = favorite;
      try {
        isFavorite = (await service.favoriteIds()).contains(fresh.id);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        product = fresh;
        favorite = isFavorite;
        // Keep the customer's current option if it is still purchasable;
        // otherwise select the first active, in-stock option automatically.
        selected = fresh.availableVariant(preferredId: preferredVariantId);
        loaded = true;
        refreshing = false;
        imageIndex = 0;
      });
      if (!_viewActivityStarted) {
        _viewActivityStarted = true;
        unawaited(
          service
              .trackProductActivity(fresh.id, eventType: 'view')
              .catchError((_) => false),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          refreshing = false;
          loaded = false;
          error = friendlyError(e, context.read<AppSettings>().isArabic);
        });
      }
    }
  }

  Future<void> toggleFavorite() async {
    if (favoriteBusy) return;
    final settings = context.read<AppSettings>();
    setState(() => favoriteBusy = true);
    try {
      if (!await requireAuthentication(
        context,
        prompt: settings.tr(
          'سجّل الدخول إلى حسابك لإضافة هذا المنتج إلى المفضلة.',
          'Sign in to add this product to your favorites.',
        ),
      )) {
        return;
      }
      if (!mounted) return;
      await service.setFavorite(product.id, !favorite);
      if (mounted) setState(() => favorite = !favorite);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              friendlyError(e, context.read<AppSettings>().isArabic),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => favoriteBusy = false);
    }
  }

  Future<void> addToCart() async {
    if (!_canAddToCart) return;
    final settings = context.read<AppSettings>();
    setState(() => addingToCart = true);
    try {
      if (!await requireAuthentication(
        context,
        prompt: settings.tr(
          'سجّل الدخول إلى حسابك لإضافة هذا المنتج إلى السلة.',
          'Sign in to add this product to your cart.',
        ),
      )) {
        return;
      }
      if (!mounted) return;
      await context.read<CartController>().add(
        product,
        variant: _hasVariantRows ? selected : null,
      );
      unawaited(
        service
            .trackProductActivity(product.id, eventType: 'cart_added')
            .catchError((_) => false),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            settings.tr('أُضيف المنتج إلى السلة.', 'Added to your cart.'),
          ),
          action: SnackBarAction(
            label: settings.tr('عرض السلة', 'View cart'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const CartPage()),
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e, settings.isArabic))),
        );
      }
    } finally {
      if (mounted) setState(() => addingToCart = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final cart = context.watch<CartController>();
    final theme = Theme.of(context);
    final hasImages = product.imagePaths.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(settings.tr('تفاصيل المنتج', 'Product details')),
        actions: [
          IconButton(
            tooltip: settings.tr('السلة', 'Cart'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const CartPage()),
            ),
            icon: Badge(
              isLabelVisible: cart.count > 0,
              label: Text(cart.count > 99 ? '99+' : '${cart.count}'),
              child: const Icon(Icons.shopping_bag_outlined),
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: RefreshIndicator(
        color: AppTheme.gold,
        onRefresh: refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
          children: [
            if (refreshing) ...[
              const LinearProgressIndicator(minHeight: 2),
              const SizedBox(height: 12),
            ],
            if (error != null) ...[
              RetryMessage(message: error!, onRetry: refresh),
              const SizedBox(height: 12),
            ],
            _gallery(settings, hasImages),
            const SizedBox(height: 22),
            if (product.isDemo) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3ECFA),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFD7C6E8)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.science_outlined,
                      color: Color(0xFF65408A),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        settings.tr(
                          'منتج تجريبي للعرض فقط، ولا يمكن طلبه.',
                          'Display sample only. This item cannot be ordered.',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text(
              product.name(settings.isArabic),
              style: theme.textTheme.headlineMedium?.copyWith(
                color: AppTheme.navy,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 14),
            _priceCard(settings),
            if (product.description(settings.isArabic).trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              _descriptionCard(settings),
            ],
            const SizedBox(height: 20),
            if (_hasVariantRows)
              _variantSelector(settings)
            else
              _directStockCard(settings),
            const SizedBox(height: 22),
          ],
        ),
      ),
      bottomNavigationBar: _purchaseBar(settings),
    );
  }

  Widget _gallery(AppSettings settings, bool hasImages) {
    return AspectRatio(
      aspectRatio: 0.9,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFEAE6DE),
          borderRadius: BorderRadius.circular(26),
          boxShadow: [
            BoxShadow(
              color: AppTheme.navy.withValues(alpha: 0.08),
              blurRadius: 22,
              offset: const Offset(0, 9),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasImages)
                PageView(
                  onPageChanged: (index) => setState(() => imageIndex = index),
                  children: product.imagePaths
                      .map(
                        (path) => ProductImage(path: path, fit: BoxFit.cover),
                      )
                      .toList(),
                )
              else
                const ProductImage(),
              PositionedDirectional(
                top: 14,
                end: 14,
                child: Material(
                  color: Colors.white.withValues(alpha: 0.94),
                  shape: const CircleBorder(),
                  elevation: 3,
                  child: IconButton(
                    tooltip: settings.tr('المفضلة', 'Favorite'),
                    onPressed: loaded && !favoriteBusy ? toggleFavorite : null,
                    icon: Icon(
                      favorite ? Icons.favorite : Icons.favorite_border,
                      color: favorite ? const Color(0xFFB3261E) : AppTheme.navy,
                    ),
                  ),
                ),
              ),
              if (product.imagePaths.length > 1)
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: 14,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppTheme.navy.withValues(alpha: 0.64),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 7,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: List.generate(product.imagePaths.length, (
                            index,
                          ) {
                            final active = imageIndex == index;
                            return AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              width: active ? 17 : 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: active
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(8),
                              ),
                            );
                          }),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _priceCard(AppSettings settings) {
    final theme = Theme.of(context);
    final discount =
        product.price > 0 &&
            product.salePrice != null &&
            product.salePrice! < product.price
        ? ((product.price - product.salePrice!) / product.price * 100).round()
        : 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE8E3D9)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFFF4EFE6),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.sell_outlined, color: AppTheme.gold),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  settings.tr('السعر', 'Price'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 3,
                  children: [
                    Text(
                      displayMoney(product.effectivePrice, settings.isArabic),
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: AppTheme.gold,
                        fontWeight: FontWeight.w800,
                        fontSize: 23,
                      ),
                    ),
                    if (product.salePrice != null && discount > 0)
                      Text(
                        displayMoney(product.price, settings.isArabic),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (discount > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFF9ECE7),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                settings.tr('خصم $discount٪', '$discount% off'),
                style: const TextStyle(
                  color: Color(0xFF9E3F2F),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _descriptionCard(AppSettings settings) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE8E3D9)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome_outlined, color: AppTheme.gold),
              const SizedBox(width: 9),
              Text(
                settings.tr('عن المنتج', 'About this product'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: AppTheme.navy,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            product.description(settings.isArabic),
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.6),
          ),
        ],
      ),
    );
  }

  Widget _variantSelector(AppSettings settings) {
    final activeVariants = _activeVariants;
    final availableCount = activeVariants
        .where((variant) => variant.stock > 0)
        .length;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE8E3D9)),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFF4EFE6),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(Icons.tune_rounded, color: AppTheme.gold),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      settings.tr('اللون والمقاس', 'Color & size'),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.navy,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      settings.tr(
                        'اختر الخيار المناسب لك',
                        'Choose the option that suits you',
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                settings.tr(
                  '$availableCount متاح',
                  '$availableCount available',
                ),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: availableCount > 0
                      ? const Color(0xFF2E6A4F)
                      : Theme.of(context).colorScheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (activeVariants.isEmpty)
            _unavailableNotice(settings)
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: activeVariants
                  .map((variant) => _variantOption(variant, settings))
                  .toList(),
            ),
          const SizedBox(height: 14),
          if (selected != null && selected!.stock > 0)
            _availableNotice(selected!.stock, settings)
          else
            _unavailableNotice(settings),
        ],
      ),
    );
  }

  Widget _variantOption(ProductVariant variant, AppSettings settings) {
    final isSelected = selected?.id == variant.id;
    final isAvailable = variant.stock > 0;
    final width = ((MediaQuery.sizeOf(context).width - 78) / 2)
        .clamp(126.0, 210.0)
        .toDouble();
    final foreground = isSelected
        ? Colors.white
        : isAvailable
        ? AppTheme.navy
        : const Color(0xFF62666A);

    return SizedBox(
      width: width,
      child: Material(
        color: isSelected
            ? AppTheme.navy
            : isAvailable
            ? Colors.white
            : const Color(0xFFF0EFEC),
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: isAvailable && loaded && !refreshing
              ? () => setState(() => selected = variant)
              : null,
          child: Container(
            constraints: const BoxConstraints(minHeight: 66),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: isSelected
                    ? AppTheme.gold
                    : isAvailable
                    ? const Color(0xFFDAD5CC)
                    : const Color(0xFFD8D6D2),
                width: isSelected ? 1.7 : 1,
              ),
            ),
            child: Row(
              children: [
                _colorSwatch(variant.color),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        variant.label(settings.isArabic),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: foreground,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        isAvailable
                            ? settings.tr(
                                'متوفر: ${variant.stock}',
                                'Available: ${variant.stock}',
                              )
                            : settings.tr('نفد المخزون', 'Sold out'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isSelected
                              ? Colors.white.withValues(alpha: 0.82)
                              : isAvailable
                              ? const Color(0xFF2E6A4F)
                              : const Color(0xFF62666A),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isSelected) ...[
                  const SizedBox(width: 5),
                  const Icon(
                    Icons.check_circle_rounded,
                    color: Color(0xFFE9C990),
                    size: 18,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _colorSwatch(String? name) {
    final value = (name ?? '').trim().toLowerCase();
    final Color color;
    if (value.contains('رمادي فاتح') ||
        value.contains('light grey') ||
        value.contains('light gray')) {
      color = const Color(0xFFD5D8DA);
    } else if (value.contains('رمادي') ||
        value == 'grey' ||
        value == 'gray' ||
        value.contains('grey') ||
        value.contains('gray')) {
      color = const Color(0xFF858A90);
    } else if (value.contains('أزرق') ||
        value.contains('ازرق') ||
        value.contains('blue')) {
      color = const Color(0xFF3977B8);
    } else if (value.contains('أسود') ||
        value.contains('اسود') ||
        value.contains('black')) {
      color = const Color(0xFF242424);
    } else if (value.contains('أبيض') ||
        value.contains('ابيض') ||
        value.contains('white')) {
      color = const Color(0xFFF7F5F0);
    } else if (value.contains('أحمر') ||
        value.contains('احمر') ||
        value.contains('red')) {
      color = const Color(0xFFC74D47);
    } else if (value.contains('أخضر') ||
        value.contains('اخضر') ||
        value.contains('green')) {
      color = const Color(0xFF4D8065);
    } else if (value.contains('بيج') || value.contains('beige')) {
      color = const Color(0xFFC6AD88);
    } else if (value.contains('بني') || value.contains('brown')) {
      color = const Color(0xFF805D45);
    } else {
      color = AppTheme.gold;
    }

    return Container(
      width: 19,
      height: 19,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color:
              value.contains('أبيض') ||
                  value.contains('ابيض') ||
                  value.contains('white') ||
                  value.contains('رمادي فاتح') ||
                  value.contains('light grey') ||
                  value.contains('light gray')
              ? const Color(0xFFB9B6B0)
              : Colors.black.withValues(alpha: 0.12),
        ),
      ),
    );
  }

  Widget _availableNotice(int quantity, AppSettings settings) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFEDF5EF),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle_outline_rounded,
            color: Color(0xFF2E6A4F),
            size: 20,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              settings.tr(
                'متوفر من هذا اللون والمقاس: $quantity',
                'Available in this color and size: $quantity',
              ),
              style: const TextStyle(
                color: Color(0xFF285A43),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unavailableNotice(AppSettings settings) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F0EA),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.inventory_2_outlined,
            color: Color(0xFF78684F),
            size: 20,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              settings.tr(
                'نفدت الكمية من جميع الخيارات المتاحة حالياً.',
                'All available options are currently sold out.',
              ),
              style: const TextStyle(
                color: Color(0xFF625743),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _directStockCard(AppSettings settings) {
    if (product.stock > 0) return _availableNotice(product.stock, settings);
    return _unavailableNotice(settings);
  }

  Widget _purchaseBar(AppSettings settings) {
    final theme = Theme.of(context);
    final label = addingToCart
        ? settings.tr('جارٍ الإضافة...', 'Adding...')
        : !loaded || refreshing
        ? settings.tr('جارٍ التحقق من التوفر', 'Checking availability')
        : product.isDemo
        ? settings.tr('منتج تجريبي للعرض فقط', 'Demo item — display only')
        : !product.isActive || _availableStock < 1
        ? settings.tr('نفد المخزون', 'Sold out')
        : settings.tr('إضافة إلى السلة', 'Add to cart');

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 13, 18, 12),
        decoration: BoxDecoration(
          color: Colors.white,
          border: const Border(top: BorderSide(color: Color(0xFFE8E3D9))),
          boxShadow: [
            BoxShadow(
              color: AppTheme.navy.withValues(alpha: 0.06),
              blurRadius: 16,
              offset: const Offset(0, -5),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    settings.tr('السعر', 'Price'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    displayMoney(product.effectivePrice, settings.isArabic),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: AppTheme.gold,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 6,
              child: SizedBox(
                height: 54,
                child: FilledButton.icon(
                  onPressed: _canAddToCart ? () => addToCart() : null,
                  icon: addingToCart
                      ? const SizedBox(
                          width: 19,
                          height: 19,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.shopping_bag_outlined),
                  label: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.navy,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFFE8E6E1),
                    disabledForegroundColor: const Color(0xFF625F59),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
