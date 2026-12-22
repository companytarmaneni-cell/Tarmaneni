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
import '../admin/admin_access_page.dart';
import '../auth/auth_actions.dart';
import '../cart/cart_page.dart';
import '../favorites/favorites_page.dart';
import '../orders/orders_page.dart';
import '../products/product_details_page.dart';
import 'about_app_page.dart';
import 'about_store_page.dart';
import 'store_home_sections.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.userId});

  final String? userId;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final db = Supabase.instance.client;
  late final service = CatalogService(db);
  final search = TextEditingController();
  final scroll = ScrollController();
  final GlobalKey _productsKey = GlobalKey();
  Timer? debounce;
  List<Map<String, dynamic>> categories = [];
  List<Product> products = [];
  Set<String> favorites = {};
  String? categoryId;
  StoreCollection? selectedCollection;
  String? error;
  String? productError;
  bool starting = true;
  bool loading = false;
  bool more = true;
  bool isAdmin = false;
  int page = 0;
  int generation = 0;
  final Set<String> favoriteBusy = {};

  void _scrollToProducts() {
    final target = _productsKey.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    scroll.addListener(() {
      if (scroll.hasClients &&
          scroll.position.extentAfter < 500 &&
          more &&
          !loading &&
          !starting &&
          productError == null) {
        loadProducts();
      }
    });
    loadInitial();
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      favorites = {};
      isAdmin = false;
      loadInitial();
    }
  }

  Future<void> loadInitial() async {
    if (!mounted) return;
    setState(() {
      starting = true;
      error = null;
    });
    try {
      final cats = await service.categories();
      final uid = db.auth.currentUser?.id;
      final profile = uid == null
          ? null
          : await db
                .from('profiles')
                .select('role')
                .eq('id', uid)
                .maybeSingle();
      final fav = await service.favoriteIds();
      if (!mounted) return;
      setState(() {
        categories = cats;
        favorites = fav;
        isAdmin = profile?['role'] == 'admin';
        starting = false;
        if (!cats.any((c) => c['id'] == categoryId)) categoryId = null;
      });
      await loadProducts(reset: true);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = friendlyError(e, context.read<AppSettings>().isArabic);
          starting = false;
        });
      }
    }
  }

  Future<void> loadProducts({bool reset = false}) async {
    if (!mounted) return;
    if (reset) {
      generation++;
      page = 0;
    } else if (loading || !more) {
      return;
    }
    final token = generation;
    final currentPage = page;
    final query = search.text;
    final selected = categoryId;
    final collection = selectedCollection;
    setState(() {
      loading = true;
      productError = null;
      if (reset) {
        products = [];
        more = true;
      }
    });
    try {
      final rows = collection == null
          ? await service.products(
              categoryId: selected,
              query: query,
              page: currentPage,
            )
          : await service.collectionProducts(
              collection: collection,
              query: query,
              page: currentPage,
            );
      if (!mounted || token != generation) return;
      setState(() {
        if (reset) {
          products = rows;
        } else {
          products.addAll(
            rows.where((p) => !products.any((old) => old.id == p.id)),
          );
        }
        page = currentPage + 1;
        more = rows.length == 20;
        loading = false;
      });
    } catch (e) {
      if (mounted && token == generation) {
        final settings = context.read<AppSettings>();
        final missingCollectionRpc =
            collection != null &&
            e is PostgrestException &&
            (e.code == 'PGRST202' || e.code == '42883');
        setState(() {
          loading = false;
          productError = missingCollectionRpc
              ? settings.tr(
                  'يلزم تحديث قاعدة البيانات لتفعيل العروض والترندات. شغّل ترحيل 202612040001_store_collections.sql ثم أعد المحاولة.',
                  'Update the database to enable offers and trending. Apply migration 202612040001_store_collections.sql, then retry.',
                )
              : friendlyError(e, settings.isArabic);
        });
      }
    }
  }

  Future<void> toggleFavorite(Product product) async {
    if (favoriteBusy.contains(product.id)) return;
    final settings = context.read<AppSettings>();
    setState(() => favoriteBusy.add(product.id));
    final desired = !favorites.contains(product.id);
    try {
      if (!await requireAuthentication(
        context,
        prompt: settings.tr(
          'سجّل الدخول إلى حسابك لإضافة المنتجات إلى المفضلة.',
          'Sign in to save products to your favorites.',
        ),
      )) {
        return;
      }
      if (!mounted) return;
      await service.setFavorite(product.id, desired);
      if (mounted) {
        setState(() {
          if (desired) {
            favorites.add(product.id);
          } else {
            favorites.remove(product.id);
          }
        });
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
      if (mounted) setState(() => favoriteBusy.remove(product.id));
    }
  }

  Future<void> openPage(Widget pageWidget, {bool refresh = false}) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => pageWidget),
    );
    if (!mounted) return;
    if (refresh) {
      await loadInitial();
    } else {
      try {
        final ids = await service.favoriteIds();
        if (mounted) setState(() => favorites = ids);
      } catch (_) {
        /* Main refresh exposes connection errors. */
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    final cart = context.watch<CartController>();
    final signedIn = db.auth.currentUser != null;
    final sectionTitle = switch (selectedCollection) {
      StoreCollection.deals => s.tr('العروض والتخفيضات', 'Offers & deals'),
      StoreCollection.trending => s.tr('الترندات', 'Trending now'),
      null => s.tr('اكتشف المجموعة', 'Explore the collection'),
    };
    final sectionSubtitle = switch (selectedCollection) {
      StoreCollection.deals => s.tr(
        'خصومات حقيقية مقارنة بالسعر الأصلي.',
        'Genuine discounts against the original price.',
      ),
      StoreCollection.trending => s.tr(
        'الأكثر تفاعلاً خلال آخر 30 يوماً.',
        'Most engaged with over the last 30 days.',
      ),
      null => s.tr('اختيارات أنيقة لكل يوم', 'Thoughtful style, every day'),
    };
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: const Color(0xFFD0B17B),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(
                Icons.storefront_rounded,
                color: AppTheme.navy,
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.tr('متجر ترمانيني', 'Tarmanini Store'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 1),
                  const Text(
                    'TARMANI  •  STYLE FOR EVERY DAY',
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: TextStyle(
                      color: Color(0xFFD0B17B),
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: s.tr('السلة', 'Cart'),
            onPressed: () => openPage(const CartPage()),
            icon: Badge(
              isLabelVisible: cart.count > 0,
              label: Text('${cart.count}'),
              child: const Icon(Icons.shopping_bag_outlined),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: s.tr('القائمة', 'Menu'),
            onSelected: (value) async {
              switch (value) {
                case 'language':
                  await s.setLanguage(s.isArabic ? 'en' : 'ar');
                case 'favorites':
                  await openPage(const FavoritesPage());
                case 'orders':
                  await openPage(const OrdersPage());
                case 'admin':
                  await openPage(const AdminAccessPage(), refresh: true);
                case 'about':
                  await openPage(AboutAppPage(isArabic: s.isArabic));
                case 'about-store':
                  await openPage(const AboutStorePage());
                case 'login':
                  await requireAuthentication(
                    context,
                    prompt: s.tr(
                      'سجّل الدخول إلى حسابك للوصول إلى طلباتك ومفضلتك.',
                      'Sign in to view your orders and favorites.',
                    ),
                  );
                  if (mounted) await loadInitial();
                case 'refresh':
                  await loadInitial();
                case 'logout':
                  try {
                    await db.auth.signOut();
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(friendlyError(e, s.isArabic))),
                      );
                    }
                  }
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'language',
                child: Text(s.tr('English / اللغة', 'العربية / Language')),
              ),
              PopupMenuItem(
                enabled: false,
                child: Text(
                  s.tr(
                    'الأسعار بالليرة السورية (ل.س)',
                    'Prices in Syrian pounds (SYP)',
                  ),
                ),
              ),
              if (signedIn) ...[
                PopupMenuItem(
                  value: 'favorites',
                  child: Text(s.tr('المفضلة', 'Favorites')),
                ),
                PopupMenuItem(
                  value: 'orders',
                  child: Text(s.tr('طلباتي', 'My orders')),
                ),
              ],
              PopupMenuItem(
                value: 'admin',
                child: Text(
                  isAdmin
                      ? s.tr('لوحة الإدارة', 'Administration')
                      : s.tr('دخول المدير', 'Administrator sign-in'),
                ),
              ),
              PopupMenuItem(
                value: 'about',
                child: Text(s.tr('عن التطبيق', 'About the app')),
              ),
              PopupMenuItem(
                value: 'about-store',
                child: Text(s.tr('من نحن', 'About us')),
              ),
              PopupMenuItem(
                value: 'refresh',
                child: Text(s.tr('تحديث المتجر', 'Refresh store')),
              ),
              PopupMenuItem(
                value: signedIn ? 'logout' : 'login',
                child: Text(
                  signedIn
                      ? s.tr('تسجيل الخروج', 'Sign out')
                      : s.tr('تسجيل الدخول', 'Sign in'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: starting
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: RetryMessage(message: error!, onRetry: loadInitial),
            )
          : RefreshIndicator(
              onRefresh: loadInitial,
              child: CustomScrollView(
                controller: scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          StoreHeroBanner(
                            isArabic: s.isArabic,
                            onShopNow: _scrollToProducts,
                          ),
                          const SizedBox(height: 20),
                          TextField(
                            controller: search,
                            maxLength: 100,
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              counterText: '',
                              hintText: s.tr(
                                'ابحث عن قطعة تناسبك',
                                'Search the collection',
                              ),
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: search.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: s.tr(
                                        'مسح البحث',
                                        'Clear search',
                                      ),
                                      onPressed: () {
                                        debounce?.cancel();
                                        search.clear();
                                        setState(() {});
                                        loadProducts(reset: true);
                                      },
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                            ),
                            onChanged: (_) {
                              setState(() {});
                              debounce?.cancel();
                              debounce = Timer(
                                const Duration(milliseconds: 350),
                                () => loadProducts(reset: true),
                              );
                            },
                          ),
                          const SizedBox(height: 20),
                          Text(
                            s.tr('الأقسام والعروض', 'CATEGORIES & PICKS'),
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: const Color(0xFF77736D),
                                  letterSpacing: s.isArabic ? 0 : 1.2,
                                  fontSize: 12,
                                ),
                          ),
                          const SizedBox(height: 9),
                          StoreCatalogFilters(
                            categories: categories,
                            selectedCategoryId: categoryId,
                            selectedCollection: selectedCollection,
                            isArabic: s.isArabic,
                            onChanged:
                                ({
                                  String? categoryId,
                                  StoreCollection? collection,
                                }) {
                                  setState(() {
                                    this.categoryId = categoryId;
                                    selectedCollection = collection;
                                  });
                                  loadProducts(reset: true);
                                },
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      key: _productsKey,
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        18,
                        12,
                        18,
                        14,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  sectionTitle,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  sectionSubtitle,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: const Color(0xFF77736D),
                                      ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: const Color(0xFFEDE7DA),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.grid_view_rounded,
                              color: AppTheme.gold,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    sliver: SliverLayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.crossAxisExtent > 850
                            ? 4
                            : constraints.crossAxisExtent > 550
                            ? 3
                            : 2;
                        return SliverGrid.builder(
                          itemCount: products.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisExtent: 310,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 14,
                              ),
                          itemBuilder: (context, i) {
                            final p = products[i];
                            return StoreProductCard(
                              product: p,
                              isArabic: s.isArabic,
                              isFavorite: favorites.contains(p.id),
                              favoriteBusy: favoriteBusy.contains(p.id),
                              isTrending:
                                  selectedCollection ==
                                  StoreCollection.trending,
                              onFavorite: () => toggleFavorite(p),
                              onOpen: () =>
                                  openPage(ProductDetailsPage(product: p)),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: productError != null
                        ? RetryMessage(
                            message: productError!,
                            onRetry: () =>
                                loadProducts(reset: products.isEmpty),
                          )
                        : loading
                        ? const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        : products.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(32),
                            child: Text(
                              selectedCollection == StoreCollection.trending
                                  ? s.tr(
                                      'ستظهر الترندات هنا بعد تسجيل تفاعلات كافية مع المنتجات.',
                                      'Trending items will appear here as product activity is recorded.',
                                    )
                                  : selectedCollection == StoreCollection.deals
                                  ? s.tr(
                                      'لا توجد عروض فعّالة مطابقة حالياً.',
                                      'No active offers match your search.',
                                    )
                                  : s.tr(
                                      'لا توجد منتجات مطابقة حاليًا.',
                                      'No matching products yet.',
                                    ),
                              textAlign: TextAlign.center,
                            ),
                          )
                        : more
                        ? Padding(
                            padding: const EdgeInsets.all(16),
                            child: OutlinedButton(
                              onPressed: loadProducts,
                              child: Text(s.tr('عرض المزيد', 'Load more')),
                            ),
                          )
                        : const SizedBox(height: 24),
                  ),
                ],
              ),
            ),
    );
  }
}
