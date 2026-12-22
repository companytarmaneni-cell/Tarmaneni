import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/catalog_service.dart';
import '../settings/app_settings.dart';

String unavailablePrice(bool ar) =>
    ar ? 'السعر غير متاح مؤقتاً' : 'Price temporarily unavailable';

String formatSypMoney(double amount, bool ar) {
  if (!amount.isFinite) return unavailablePrice(ar);
  final number = NumberFormat.decimalPattern(ar ? 'ar' : 'en')
    ..minimumFractionDigits = 0
    ..maximumFractionDigits = 2;
  return '${number.format(amount)} ${ar ? 'ل.س' : 'SYP'}';
}

/// Formats a current product/cart/checkout amount directly in the new SYP.
String displayMoney(double amount, bool ar) => formatSypMoney(amount, ar);

/// Historical order snapshots are never converted or rewritten. Non-SYP
/// legacy amounts are intentionally hidden from the public interface.
String formatStoredOrderMoney(Object? amount, Object? currency, bool ar) {
  final code = currency is String ? currency.trim().toUpperCase() : '';
  if (code != AppSettings.publicCurrency) {
    return ar
        ? 'طلب سابق محفوظ بعملة قديمة؛ تواصل مع المتجر لمعرفة قيمته'
        : 'Historical order in a previous currency; contact the store for its amount.';
  }
  final value = amount is num ? amount.toDouble() : double.tryParse('$amount');
  if (value == null || !value.isFinite) return unavailablePrice(ar);
  return formatSypMoney(value, ar);
}

class ProductImage extends StatelessWidget {
  final String? path;
  final double? height;
  final BoxFit fit;
  const ProductImage({
    super.key,
    this.path,
    this.height,
    this.fit = BoxFit.cover,
  });
  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: const Color(0xFFEAE6DE),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: const Center(child: Icon(Icons.checkroom_outlined, size: 48)),
      ),
    );
    if (path == null || path!.isEmpty) return placeholder;
    final url = CatalogService(Supabase.instance.client).imageUrl(path!);
    return Image.network(
      url,
      height: height,
      width: double.infinity,
      fit: fit,
      loadingBuilder: (context, child, progress) => progress == null
          ? child
          : SizedBox(
              height: height,
              child: const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
      errorBuilder: (_, error, stack) => placeholder,
    );
  }
}

class RetryMessage extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const RetryMessage({super.key, required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_outlined, size: 40),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(s.tr('إعادة المحاولة', 'Retry')),
          ),
        ],
      ),
    );
  }
}
