import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/models/product.dart';
import '../../core/services/catalog_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../../core/widgets/store_widgets.dart';
import '../products/product_details_page.dart';

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});
  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  final service = CatalogService(Supabase.instance.client);
  List<Product> products = [];
  bool loading = true;
  String? error;
  final Set<String> busy = {};
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final items = await service.favoriteProducts();
      if (mounted) {
        setState(() {
          products = items;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = friendlyError(e, context.read<AppSettings>().isArabic);
        });
      }
    }
  }

  Future<void> remove(Product product) async {
    setState(() => busy.add(product.id));
    try {
      await service.setFavorite(product.id, false);
      if (mounted) {
        setState(() => products.removeWhere((p) => p.id == product.id));
      }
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
      if (mounted) setState(() => busy.remove(product.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    return Scaffold(
      appBar: AppBar(title: Text(s.tr('المفضلة', 'Favorites'))),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: RetryMessage(message: error!, onRetry: load),
            )
          : RefreshIndicator(
              onRefresh: load,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                itemCount: products.isEmpty ? 1 : products.length,
                itemBuilder: (context, i) {
                  if (products.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        s.tr(
                          'لا توجد منتجات في المفضلة.',
                          'No favorite products yet.',
                        ),
                        textAlign: TextAlign.center,
                      ),
                    );
                  }
                  final p = products[i];
                  return Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.all(12),
                      leading: SizedBox(
                        width: 64,
                        height: 72,
                        child: ProductImage(path: p.imagePaths.firstOrNull),
                      ),
                      title: Text(p.name(s.isArabic)),
                      subtitle: Text(
                        displayMoney(p.effectivePrice, s.isArabic),
                      ),
                      trailing: IconButton(
                        tooltip: s.tr('إزالة من المفضلة', 'Remove favorite'),
                        onPressed: busy.contains(p.id) ? null : () => remove(p),
                        icon: const Icon(Icons.favorite),
                      ),
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => ProductDetailsPage(product: p),
                          ),
                        );
                        if (mounted) await load();
                      },
                    ),
                  );
                },
              ),
            ),
    );
  }
}
