import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/services/admin_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../../core/widgets/store_widgets.dart';
import '../auth/language_action.dart';
import 'product_image_editor_page.dart';

class ProductEditorPage extends StatefulWidget {
  const ProductEditorPage({super.key, required this.service, this.product});

  final AdminService service;
  final Map<String, dynamic>? product;

  @override
  State<ProductEditorPage> createState() => _ProductEditorPageState();
}

class _VariantDraft {
  _VariantDraft({
    required this.id,
    this.existing = false,
    Map<String, dynamic>? row,
  }) : size = TextEditingController(text: row?['size'] as String? ?? ''),
       color = TextEditingController(text: row?['color'] as String? ?? ''),
       sku = TextEditingController(text: row?['sku'] as String? ?? ''),
       stock = TextEditingController(text: '${row?['stock_quantity'] ?? 0}'),
       active = row?['is_active'] as bool? ?? true;

  final String id;
  final bool existing;
  final TextEditingController size;
  final TextEditingController color;
  final TextEditingController sku;
  final TextEditingController stock;
  bool active;

  Map<String, dynamic> toMap() => {
    'id': id,
    'size': size.text.trim().isEmpty ? null : size.text.trim(),
    'color': color.text.trim().isEmpty ? null : color.text.trim(),
    'sku': sku.text.trim().isEmpty ? null : sku.text.trim(),
    'stock_quantity': int.tryParse(stock.text.trim()) ?? 0,
    'is_active': active,
  };

  void dispose() {
    size.dispose();
    color.dispose();
    sku.dispose();
    stock.dispose();
  }
}

class _ProductEditorPageState extends State<ProductEditorPage> {
  final _form = GlobalKey<FormState>();
  final _nameAr = TextEditingController();
  final _nameEn = TextEditingController();
  final _descriptionAr = TextEditingController();
  final _descriptionEn = TextEditingController();
  final _price = TextEditingController();
  final _cost = TextEditingController();
  final _sale = TextEditingController();
  final _stock = TextEditingController();
  final _sku = TextEditingController();
  final _variants = <_VariantDraft>[];
  final _retiredVariants = <_VariantDraft>[];
  final _imageDrafts = <AdminProductImageInput>[];
  final _picker = ImagePicker();
  late final String _productId;
  List<Map<String, dynamic>> _categories = [];
  String? _categoryId;
  bool _active = true;
  bool _saving = false;
  bool _picking = false;
  bool _loadingCategories = true;
  bool _dirty = false;
  Object? _categoryError;
  Object? _error;
  int _categoryRevision = 0;

  bool get _locked => _saving || _picking;

  String _numberInput(Object? raw) {
    if (raw == null) return '';
    final value = raw is num ? raw : num.tryParse('$raw');
    if (value == null || !value.isFinite) return '$raw';
    return value % 1 == 0 ? value.toInt().toString() : value.toString();
  }

  double? get _unitMargin {
    final cost = double.tryParse(_cost.text.trim());
    final price = double.tryParse(
      _sale.text.trim().isEmpty ? _price.text.trim() : _sale.text.trim(),
    );
    if (cost == null || price == null || !cost.isFinite || !price.isFinite) {
      return null;
    }
    final margin = price - cost;
    return margin.isFinite ? margin : null;
  }

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _productId = p?['id'] as String? ?? widget.service.newId();
    _categoryId = p?['category_id'] as String?;
    _nameAr.text = p?['name_ar'] as String? ?? '';
    _nameEn.text = p?['name_en'] as String? ?? '';
    _descriptionAr.text = p?['description_ar'] as String? ?? '';
    _descriptionEn.text = p?['description_en'] as String? ?? '';
    _price.text = _numberInput(p?['price']);
    final cost = p == null ? null : AdminService.costPrice(p);
    _cost.text = _numberInput(cost);
    _sale.text = _numberInput(p?['sale_price']);
    _stock.text = '${p?['stock_quantity'] ?? 0}';
    _sku.text = p?['sku'] as String? ?? '';
    _active = p?['is_active'] as bool? ?? true;
    if (p != null) {
      _imageDrafts.addAll(
        AdminService.imagePaths(p).map(AdminStoredProductImage.new),
      );
      for (final row in AdminService.variants(p)) {
        _variants.add(
          _VariantDraft(id: row['id'] as String, existing: true, row: row),
        );
      }
    }
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    final revision = ++_categoryRevision;
    setState(() {
      _loadingCategories = true;
      _categoryError = null;
    });
    try {
      final rows = await widget.service.categories();
      if (!mounted || revision != _categoryRevision) return;
      setState(() {
        _categories = rows;
        if (_categoryId != null &&
            !rows.any((row) => row['id'] == _categoryId)) {
          // Saving requires an active category. Do not silently reassign one.
          _categoryId = null;
        }
      });
    } catch (error) {
      if (mounted && revision == _categoryRevision) {
        setState(() => _categoryError = error);
      }
    } finally {
      if (mounted && revision == _categoryRevision) {
        setState(() => _loadingCategories = false);
      }
    }
  }

  String? _requiredName(String? value) {
    final settings = context.read<AppSettings>();
    if (_nameAr.text.trim().isEmpty && _nameEn.text.trim().isEmpty) {
      return settings.tr(
        'أدخل اسم المنتج بإحدى اللغتين',
        'Enter a product name in either language',
      );
    }
    if ((value ?? '').trim().length > 200) {
      return settings.tr('الحد الأقصى 200 حرف', 'Maximum 200 characters');
    }
    return null;
  }

  String? _priceValidator(
    String? value, {
    bool optional = false,
    bool discount = false,
  }) {
    final settings = context.read<AppSettings>();
    final text = (value ?? '').trim();
    if (optional && text.isEmpty) return null;
    final parsed = double.tryParse(text);
    if (parsed == null ||
        !parsed.isFinite ||
        parsed < 0 ||
        parsed > 9999999999.99) {
      return settings.tr(
        'أدخل سعراً صالحاً غير سالب',
        'Enter a valid non-negative price',
      );
    }
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text)) {
      return settings.tr(
        'استخدم رقماً بحد أقصى منزلتين عشريتين',
        'Use a number with up to two decimal places',
      );
    }
    if (discount && parsed > (double.tryParse(_price.text.trim()) ?? -1)) {
      return settings.tr(
        'سعر التخفيض لا يتجاوز السعر الأساسي',
        'Sale price cannot exceed the base price',
      );
    }
    return null;
  }

  String? _stockValidator(String? value) {
    final settings = context.read<AppSettings>();
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final parsed = int.tryParse(text);
    if (!RegExp(r'^\d+$').hasMatch(text) ||
        parsed == null ||
        parsed < 0 ||
        parsed > 1000000000) {
      return settings.tr(
        'أدخل عدداً صحيحاً من 0 إلى 1000000000',
        'Enter a whole number from 0 to 1000000000',
      );
    }
    return null;
  }

  String _errorText(Object error, AppSettings settings) {
    if (error is AdminImageException) {
      return switch (error.problem) {
        AdminImageProblem.tooLarge => settings.tr(
          'الحد الأقصى لكل صورة 5 ميغابايت.',
          'Each image must be 5 MB or smaller.',
        ),
        AdminImageProblem.unsupported => settings.tr(
          'اختر ملف صورة صالحاً بصيغة JPEG أو PNG أو WebP.',
          'Choose a valid JPEG, PNG, or WebP image.',
        ),
        AdminImageProblem.tooMany => settings.tr(
          'يمكن إضافة 6 صور كحد أقصى، بما فيها الصور الحالية.',
          'A product can have up to 6 images, including existing images.',
        ),
      };
    }
    return friendlyError(error, settings.isArabic);
  }

  Future<void> _pickImages() async {
    if (_locked) return;
    if (_imageDrafts.length >= maxAdminProductImages) {
      setState(
        () => _error = const AdminImageException(AdminImageProblem.tooMany),
      );
      return;
    }
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final files = await _picker.pickMultiImage();
      if (!mounted || files.isEmpty) return;
      if (_imageDrafts.length + files.length > maxAdminProductImages) {
        throw const AdminImageException(AdminImageProblem.tooMany);
      }
      // All-or-nothing selection: do not leave a half-added batch on an error.
      final selected = <AdminProductImageInput>[];
      for (final file in files) {
        if (await file.length() > maxAdminImageBytes) {
          throw const AdminImageException(AdminImageProblem.tooLarge);
        }
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        selected.add(
          AdminNewProductImage(
            AdminPickedImage.fromBytes(
              bytes,
              name: file.name,
              declaredMimeType: file.mimeType,
            ),
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _imageDrafts.addAll(selected);
        _dirty = true;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _editImage(int index) async {
    if (_locked || index < 0 || index >= _imageDrafts.length) return;
    final draft = _imageDrafts[index];
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final AdminPickedImage source;
      if (draft is AdminNewProductImage) {
        source = draft.image;
      } else if (draft is AdminStoredProductImage) {
        final extension = draft.path.split('.').last.toLowerCase();
        final mimeType = switch (extension) {
          'jpg' || 'jpeg' => 'image/jpeg',
          'png' => 'image/png',
          'webp' => 'image/webp',
          _ => null,
        };
        if (mimeType == null) {
          throw const AdminImageException(AdminImageProblem.unsupported);
        }
        final bytes = await widget.service.downloadImageBytes(draft.path);
        if (!mounted) return;
        source = AdminPickedImage.fromBytes(
          bytes,
          name: draft.path.split('/').last,
          declaredMimeType: mimeType,
        );
      } else {
        throw const AdminImageException(AdminImageProblem.unsupported);
      }
      if (!mounted) return;
      final edited = await Navigator.of(context).push<AdminPickedImage>(
        MaterialPageRoute(
          builder: (_) => ProductImageEditorPage(source: source),
        ),
      );
      if (!mounted || edited == null || identical(edited, source)) return;
      setState(() {
        _imageDrafts[index] = AdminNewProductImage(edited);
        _dirty = true;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    if (_locked || _loadingCategories || _categoryError != null) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_imageDrafts.length > maxAdminProductImages) {
      setState(
        () => _error = const AdminImageException(AdminImageProblem.tooMany),
      );
      return;
    }
    // A duplicated SKU has a useful local validation instead of a DB error.
    final skus = <String>{};
    for (final sku in [
      _sku.text.trim(),
      ..._variants.map((v) => v.sku.text.trim()),
    ]) {
      if (sku.isNotEmpty && !skus.add(sku)) {
        final settings = context.read<AppSettings>();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              settings.tr(
                'يجب أن تكون رموز SKU مختلفة.',
                'SKU codes must be unique.',
              ),
            ),
          ),
        );
        return;
      }
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final price = double.parse(_price.text.trim());
      final salePrice = _sale.text.trim().isEmpty
          ? null
          : double.parse(_sale.text.trim());
      final result = await widget.service.saveProduct(
        productId: _productId,
        payload: {
          'category_id': _categoryId,
          'name_ar': _nameAr.text.trim().isEmpty
              ? _nameEn.text.trim()
              : _nameAr.text.trim(),
          'name_en': _nameEn.text.trim().isEmpty
              ? _nameAr.text.trim()
              : _nameEn.text.trim(),
          'description_ar': _descriptionAr.text.trim(),
          'description_en': _descriptionEn.text.trim(),
          'price': price,
          'sale_price': salePrice,
          'cost_price': _cost.text.trim().isEmpty
              ? null
              : double.parse(_cost.text.trim()),
          'sku': _sku.text.trim().isEmpty ? null : _sku.text.trim(),
          'stock_quantity': int.tryParse(_stock.text.trim()) ?? 0,
          'is_active': _active,
        },
        variants: _variants.map((variant) => variant.toMap()).toList(),
        existingImagePaths: _imageDrafts
            .whereType<AdminStoredProductImage>()
            .map((image) => image.path)
            .toList(),
        newImages: _imageDrafts
            .whereType<AdminNewProductImage>()
            .map((image) => image.image)
            .toList(),
        imageOrder: List<AdminProductImageInput>.unmodifiable(_imageDrafts),
      );
      if (!mounted) return;
      setState(() {
        _dirty = false;
        _saving = false;
      });
      Navigator.of(context).pop(result.cleanup);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _leave() async {
    if (_locked) return;
    if (_dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final settings = dialogContext.watch<AppSettings>();
          return AlertDialog(
            title: Text(settings.tr('تجاهل التغييرات؟', 'Discard changes?')),
            content: Text(
              settings.tr(
                'لن تُحفظ التغييرات والصور المختارة.',
                'Your edits and selected images will not be saved.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(settings.tr('متابعة التعديل', 'Keep editing')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(settings.tr('تجاهل', 'Discard')),
              ),
            ],
          );
        },
      );
      if (!mounted || discard != true) return;
    }
    if (!mounted) return;
    setState(() {
      _dirty = false;
    });
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    ++_categoryRevision;
    for (final controller in [
      _nameAr,
      _nameEn,
      _descriptionAr,
      _descriptionEn,
      _price,
      _cost,
      _sale,
      _stock,
      _sku,
    ]) {
      controller.dispose();
    }
    for (final variant in [..._variants, ..._retiredVariants]) {
      variant.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final hasActiveVariants = _variants.any((variant) => variant.active);
    return PopScope(
      canPop: !_locked && !_dirty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !_locked) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            onPressed: _locked ? null : _leave,
            icon: const Icon(Icons.arrow_back),
            tooltip: settings.tr('العودة', 'Go back'),
          ),
          title: Text(
            widget.product == null
                ? settings.tr('إضافة منتج', 'Add product')
                : settings.tr('تعديل المنتج', 'Edit product'),
          ),
          actions: [LanguageAction(enabled: !_locked)],
        ),
        body: Form(
          key: _form,
          onChanged: () => _dirty = true,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_saving || _picking || _loadingCategories)
                  const LinearProgressIndicator(),
                if (_categoryError != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          Text(
                            friendlyError(_categoryError!, settings.isArabic),
                          ),
                          TextButton(
                            onPressed: _locked ? null : _loadCategories,
                            child: Text(
                              settings.tr(
                                'إعادة تحميل الأقسام',
                                'Retry categories',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!_loadingCategories &&
                    _categoryError == null &&
                    _categories.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      settings.tr(
                        'لا توجد أقسام نشطة. أضف أو فعّل قسماً في قاعدة البيانات أولاً.',
                        'No active categories. Add or activate a category in the database first.',
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      settings.tr(
                        'للإضافة السريعة: أدخل اسماً بإحدى اللغتين وسعر المبيع فقط. رأس المال والوصف والصور والقسم والمخزون وبقية التفاصيل اختيارية. المخزون الفارغ يساوي صفرًا، ولا يمكن طلب منتج دون مخزون.',
                        'Quick add: enter a name in either language and the selling price only. Cost, descriptions, photos, category, stock and other details are optional. Empty stock means zero; out-of-stock products cannot be ordered.',
                      ),
                    ),
                  ),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey('category_$_categoryId'),
                  initialValue: _categoryId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: settings.tr(
                      'القسم (اختياري؛ عام افتراضياً)',
                      'Category (optional; General by default)',
                    ),
                  ),
                  items: _categories
                      .map(
                        (category) => DropdownMenuItem(
                          value: category['id'] as String,
                          child: Text(
                            (settings.isArabic
                                        ? category['name_ar']
                                        : category['name_en'])
                                    as String? ??
                                '',
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: _locked || _loadingCategories
                      ? null
                      : (value) => setState(() {
                          _categoryId = value;
                          _dirty = true;
                        }),
                ),
                const SizedBox(height: 12),
                _textField(
                  _nameAr,
                  settings.tr(
                    'الاسم بالعربية (أو بالإنجليزية)',
                    'Arabic name (or English)',
                  ),
                  validator: _requiredName,
                  maxLength: 200,
                  direction: TextDirection.rtl,
                ),
                _textField(
                  _nameEn,
                  settings.tr(
                    'الاسم بالإنجليزية (اختياري)',
                    'English name (optional)',
                  ),
                  validator: _requiredName,
                  maxLength: 200,
                  direction: TextDirection.ltr,
                ),
                _textField(
                  _descriptionAr,
                  settings.tr('الوصف بالعربية', 'Arabic description'),
                  maxLength: 10000,
                  maxLines: 3,
                  direction: TextDirection.rtl,
                ),
                _textField(
                  _descriptionEn,
                  settings.tr('الوصف بالإنجليزية', 'English description'),
                  maxLength: 10000,
                  maxLines: 3,
                  direction: TextDirection.ltr,
                ),
                _textField(
                  _sku,
                  settings.tr('رمز المنتج (SKU)', 'Product SKU'),
                  maxLength: 100,
                  direction: TextDirection.ltr,
                ),
                _textField(
                  _price,
                  settings.tr('سعر المبيع (ل.س)', 'Selling price (SYP)'),
                  validator: _priceValidator,
                  numeric: true,
                  direction: TextDirection.ltr,
                ),
                _textField(
                  _sale,
                  settings.tr(
                    'سعر التخفيض (ل.س، اختياري)',
                    'Sale price (SYP, optional)',
                  ),
                  validator: (value) =>
                      _priceValidator(value, optional: true, discount: true),
                  numeric: true,
                  direction: TextDirection.ltr,
                ),
                _textField(
                  _cost,
                  settings.tr(
                    'رأس المال / تكلفة الشراء (ل.س، اختياري — للمدير فقط)',
                    'Cost price (SYP, optional — admin only)',
                  ),
                  validator: (value) => _priceValidator(value, optional: true),
                  numeric: true,
                  direction: TextDirection.ltr,
                ),
                if (_unitMargin != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.lock_outline),
                      title: Text(
                        settings.tr(
                          'هامش الربح للوحدة — خاص بالمدير',
                          'Unit margin — admin only',
                        ),
                      ),
                      subtitle: Text(
                        settings.tr(
                          'سعر المبيع الفعلي ناقص رأس المال، قبل المصاريف.',
                          'Effective selling price minus cost, before expenses.',
                        ),
                      ),
                      trailing: Text(
                        formatSypMoney(_unitMargin!, settings.isArabic),
                      ),
                    ),
                  ),
                _textField(
                  _stock,
                  settings.tr(
                    'مخزون المنتج (اختياري؛ صفر افتراضياً)',
                    'Product inventory (optional; defaults to zero)',
                  ),
                  validator: _stockValidator,
                  numeric: true,
                  direction: TextDirection.ltr,
                ),
                if (hasActiveVariants)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      settings.tr(
                        'عند وجود متغيرات نشطة، مخزونها هو المعتمد للبيع. مخزون المنتج للعرض فقط.',
                        'When active variants exist, their stock controls purchases. Product stock is display-only.',
                      ),
                    ),
                  ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(settings.tr('المنتج نشط', 'Product is active')),
                  subtitle: Text(
                    settings.tr(
                      'عطّل لإخفائه دون حذف سجل الطلبات.',
                      'Disable to hide it without deleting order history.',
                    ),
                  ),
                  value: _active,
                  onChanged: _locked
                      ? null
                      : (value) => setState(() {
                          _active = value;
                          _dirty = true;
                        }),
                ),
                const Divider(height: 32),
                Text(
                  settings.tr('المقاسات والألوان', 'Sizes & colors'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  settings.tr(
                    'عطّل المتغير القديم بدلاً من حذفه للحفاظ على استرجاع مخزون الطلبات الملغاة.',
                    'Deactivate existing variants instead of deleting them so cancelled orders can restore stock safely.',
                  ),
                ),
                ..._variants.map((variant) => _variantCard(variant, settings)),
                OutlinedButton.icon(
                  onPressed: _locked || _variants.length >= 100
                      ? null
                      : () => setState(() {
                          _variants.add(
                            _VariantDraft(id: widget.service.newId()),
                          );
                          _dirty = true;
                        }),
                  icon: const Icon(Icons.add),
                  label: Text(
                    settings.tr('إضافة مقاس / لون', 'Add size / color'),
                  ),
                ),
                const Divider(height: 32),
                Text(
                  settings.tr(
                    'صور المنتج (${_imageDrafts.length}/6)',
                    'Product images (${_imageDrafts.length}/6)',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  settings.tr(
                    'JPEG أو PNG أو WebP، حتى 5 ميغابايت للصورة. القص والتحسين محليان، ولا يُستبدل الأصل إلا بعد حفظ المنتج بنجاح.',
                    'JPEG, PNG, or WebP, up to 5 MB each. Cropping and adjustments run locally; the original is replaced only after the product saves successfully.',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (var index = 0; index < _imageDrafts.length; index++)
                      _imageDraftTile(index, settings),
                  ],
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _locked ? null : _pickImages,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(
                    _picking
                        ? settings.tr('جارٍ قراءة الصور...', 'Reading images…')
                        : settings.tr(
                            'اختيار صور من المعرض',
                            'Choose gallery images',
                          ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _errorText(_error!, settings),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed:
                      _locked ||
                          _loadingCategories ||
                          _categoryError != null ||
                          _categories.isEmpty
                      ? null
                      : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(
                    _saving
                        ? settings.tr('جارٍ الحفظ...', 'Saving…')
                        : settings.tr('حفظ المنتج', 'Save product'),
                  ),
                ),
                TextButton(
                  onPressed: _locked ? null : _leave,
                  child: Text(settings.tr('إلغاء', 'Cancel')),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _textField(
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
    int? maxLength,
    int maxLines = 1,
    bool numeric = false,
    TextDirection? direction,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: !_locked,
      maxLength: maxLength,
      maxLines: maxLines,
      textDirection: direction,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : maxLines > 1
          ? TextInputType.multiline
          : TextInputType.text,
      decoration: InputDecoration(labelText: label),
      validator: validator,
      onChanged: (_) => setState(() => _dirty = true),
    ),
  );

  Widget _variantCard(_VariantDraft variant, AppSettings settings) => Card(
    key: ValueKey(variant.id),
    margin: const EdgeInsets.symmetric(vertical: 10),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: variant.active,
            title: Text(
              variant.existing
                  ? settings.tr('متغير محفوظ', 'Existing variant')
                  : settings.tr('متغير جديد', 'New variant'),
            ),
            subtitle: Text(
              variant.active
                  ? settings.tr('نشط', 'Active')
                  : settings.tr('غير نشط', 'Inactive'),
            ),
            onChanged: _locked
                ? null
                : (value) => setState(() {
                    variant.active = value;
                    _dirty = true;
                  }),
          ),
          _textField(
            variant.size,
            settings.tr('المقاس (اختياري)', 'Size (optional)'),
            maxLength: 50,
          ),
          _textField(
            variant.color,
            settings.tr('اللون (اختياري)', 'Color (optional)'),
            maxLength: 100,
          ),
          _textField(
            variant.sku,
            settings.tr('رمز المتغير (SKU، اختياري)', 'Variant SKU (optional)'),
            maxLength: 100,
            direction: TextDirection.ltr,
          ),
          _textField(
            variant.stock,
            settings.tr(
              'مخزون المتغير (اختياري)',
              'Variant inventory (optional)',
            ),
            validator: _stockValidator,
            numeric: true,
            direction: TextDirection.ltr,
          ),
          if (!variant.existing)
            TextButton.icon(
              onPressed: _locked
                  ? null
                  : () => setState(() {
                      _variants.remove(variant);
                      // Dispose after the field widgets have detached (at page dispose).
                      _retiredVariants.add(variant);
                      _dirty = true;
                    }),
              icon: const Icon(Icons.remove_circle_outline),
              label: Text(
                settings.tr('إزالة المتغير الجديد', 'Remove new variant'),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _imageDraftTile(int index, AppSettings settings) {
    final draft = _imageDrafts[index];
    final isStored = draft is AdminStoredProductImage;
    final child = isStored
        ? Image.network(
            widget.service.imageUrl(draft.path),
            width: 140,
            height: 140,
            fit: BoxFit.cover,
            errorBuilder: (_, error, stack) =>
                const Center(child: Icon(Icons.broken_image_outlined)),
          )
        : Image.memory(
            (draft as AdminNewProductImage).image.bytes,
            width: 140,
            height: 140,
            fit: BoxFit.cover,
            errorBuilder: (_, error, stack) =>
                const Center(child: Icon(Icons.broken_image_outlined)),
          );
    return _imageTile(
      child: child,
      label: settings.tr(
        isStored ? 'صورة محفوظة' : 'صورة جديدة',
        isStored ? 'Saved image' : 'New image',
      ),
      edit: () => _editImage(index),
      remove: () => setState(() {
        _imageDrafts.removeAt(index);
        _dirty = true;
      }),
      settings: settings,
    );
  }

  Widget _imageTile({
    required Widget child,
    required String label,
    required VoidCallback edit,
    required VoidCallback remove,
    required AppSettings settings,
  }) => SizedBox(
    width: 140,
    child: Column(
      children: [
        SizedBox(
          height: 140,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(borderRadius: BorderRadius.circular(10), child: child),
              PositionedDirectional(
                top: 52,
                end: 2,
                child: IconButton.filledTonal(
                  onPressed: _locked ? null : edit,
                  tooltip: settings.tr('قص وتحسين', 'Crop and improve'),
                  icon: const Icon(Icons.tune),
                ),
              ),
              PositionedDirectional(
                top: 2,
                end: 2,
                child: IconButton.filledTonal(
                  onPressed: _locked ? null : remove,
                  tooltip: settings.tr(
                    'إزالة من الاختيار',
                    'Remove from selection',
                  ),
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(label),
      ],
    ),
  );
}
