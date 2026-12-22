import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_theme.dart';
import '../../core/services/admin_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/services/store_about_service.dart';
import '../../core/settings/app_settings.dart';

class AboutStoreAdminPage extends StatefulWidget {
  const AboutStoreAdminPage({super.key});

  @override
  State<AboutStoreAdminPage> createState() => _AboutStoreAdminPageState();
}

class _AboutStoreAdminPageState extends State<AboutStoreAdminPage> {
  late final StoreAboutService _service;
  late final AdminService _admin;
  StoreAboutSnapshot? _snapshot;
  Object? _error;
  bool _checking = true;
  bool _authorized = false;
  bool _loading = false;
  bool _busy = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    final db = Supabase.instance.client;
    _service = StoreAboutService(db);
    _admin = AdminService(db);
    _checkAccess();
  }

  Future<void> _checkAccess() async {
    final request = ++_request;
    setState(() {
      _checking = true;
      _authorized = false;
      _error = null;
    });
    try {
      final allowed = await _admin.isAdmin();
      if (!mounted || request != _request) return;
      setState(() {
        _authorized = allowed;
        _checking = false;
      });
      if (allowed) await _load();
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _checking = false;
        _error = error;
      });
    }
  }

  Future<void> _load() async {
    if (!_authorized) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snapshot = await _service.loadAdmin();
      if (!mounted || request != _request) return;
      setState(() => _snapshot = snapshot);
    } catch (error) {
      if (mounted && request == _request) setState(() => _error = error);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    if (_checking || _busy) return;
    if (!_authorized) {
      await _checkAccess();
    } else {
      await _load();
    }
  }

  String _localized(
    Map<String, dynamic> row,
    String arKey,
    String enKey,
    bool isArabic,
  ) {
    final preferred = '${row[isArabic ? arKey : enKey] ?? ''}'.trim();
    if (preferred.isNotEmpty) return preferred;
    return '${row[isArabic ? enKey : arKey] ?? ''}'.trim();
  }

  void _notify(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _edit(_EditorKind kind, {Map<String, dynamic>? item}) async {
    if (_busy || _loading || !_authorized) return;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AboutEditorDialog(
        kind: kind,
        initial: item ?? const <String, dynamic>{},
        locations: _snapshot?.locations ?? const [],
        onSave: (values) async {
          switch (kind) {
            case _EditorKind.profile:
              await _service.saveProfile(values);
            case _EditorKind.section:
              await _service.saveSection(
                id: item?['id'] as String?,
                values: values,
              );
            case _EditorKind.location:
              await _service.saveLocation(
                id: item?['id'] as String?,
                values: values,
              );
            case _EditorKind.link:
              await _service.saveLink(
                id: item?['id'] as String?,
                values: values,
              );
          }
        },
      ),
    );
    if (!mounted || result != true) return;
    await _afterChange(
      switch (kind) {
        _EditorKind.profile => 'تم حفظ ملف المتجر',
        _EditorKind.section =>
          item == null ? 'تمت إضافة القسم' : 'تم حفظ القسم',
        _EditorKind.location =>
          item == null ? 'تمت إضافة الفرع' : 'تم حفظ الفرع',
        _EditorKind.link => item == null ? 'تمت إضافة الرابط' : 'تم حفظ الرابط',
      },
      switch (kind) {
        _EditorKind.profile => 'Store profile saved',
        _EditorKind.section => item == null ? 'Section added' : 'Section saved',
        _EditorKind.location => item == null ? 'Branch added' : 'Branch saved',
        _EditorKind.link => item == null ? 'Link added' : 'Link saved',
      },
    );
  }

  Future<void> _delete(_EditorKind kind, Map<String, dynamic> item) async {
    if (_busy || _loading) return;
    final settings = context.read<AppSettings>();
    final description = switch (kind) {
      _EditorKind.section => settings.tr(
        'سيتم حذف هذا القسم نهائياً.',
        'This section will be permanently deleted.',
      ),
      _EditorKind.location => settings.tr(
        'سيُحذف هذا الفرع نهائياً، وستحذف قاعدة البيانات روابط التواصل المرتبطة به تلقائياً.',
        'This branch will be permanently deleted, and its contact links will be removed automatically by the database.',
      ),
      _EditorKind.link => settings.tr(
        'سيتم حذف رابط التواصل نهائياً.',
        'This contact link will be permanently deleted.',
      ),
      _EditorKind.profile => '',
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final s = dialogContext.watch<AppSettings>();
        return AlertDialog(
          title: Text(s.tr('تأكيد الحذف', 'Confirm deletion')),
          content: Text(description),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(s.tr('إلغاء', 'Cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(s.tr('حذف', 'Delete')),
            ),
          ],
        );
      },
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      final id = item['id'] as String;
      switch (kind) {
        case _EditorKind.section:
          await _service.deleteSection(id);
        case _EditorKind.location:
          await _service.deleteLocation(id);
        case _EditorKind.link:
          await _service.deleteLink(id);
        case _EditorKind.profile:
          return;
      }
      await _afterChange(
        switch (kind) {
          _EditorKind.section => 'تم حذف القسم',
          _EditorKind.location => 'تم حذف الفرع وروابطه التابعة',
          _EditorKind.link => 'تم حذف الرابط',
          _EditorKind.profile => '',
        },
        switch (kind) {
          _EditorKind.section => 'Section deleted',
          _EditorKind.location => 'Branch and its associated links deleted',
          _EditorKind.link => 'Link deleted',
          _EditorKind.profile => '',
        },
        alreadyBusy: true,
      );
    } catch (error) {
      if (mounted) {
        _notify(friendlyError(error, context.read<AppSettings>().isArabic));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _afterChange(
    String arMessage,
    String enMessage, {
    bool alreadyBusy = false,
  }) async {
    if (!mounted) return;
    if (!alreadyBusy) setState(() => _busy = true);
    try {
      await _load();
      if (mounted) {
        _notify(context.read<AppSettings>().tr(arMessage, enMessage));
      }
    } catch (error) {
      if (mounted) {
        _notify(friendlyError(error, context.read<AppSettings>().isArabic));
      }
    } finally {
      if (mounted && !alreadyBusy) setState(() => _busy = false);
    }
  }

  Future<void> _deleteLink(Map<String, dynamic> link) =>
      _delete(_EditorKind.link, link);

  Widget _sectionHeading(
    String title,
    IconData icon,
    VoidCallback onAdd,
    AppSettings settings,
  ) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 4, top: 22, bottom: 8),
    child: Row(
      children: [
        Icon(icon, color: AppTheme.gold, size: 22),
        const SizedBox(width: 9),
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        IconButton.filledTonal(
          tooltip: settings.tr('إضافة', 'Add'),
          onPressed: _busy || _loading ? null : onAdd,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    ),
  );

  Widget _empty(String text) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          const Icon(Icons.inbox_outlined, color: AppTheme.gold),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );

  Widget _publishChip(bool published, AppSettings settings) => Chip(
    avatar: Icon(
      published ? Icons.public_rounded : Icons.edit_note_rounded,
      size: 17,
      color: published ? Colors.green.shade700 : Colors.orange.shade800,
    ),
    label: Text(
      published
          ? settings.tr('منشور', 'Published')
          : settings.tr('مسودة', 'Draft'),
    ),
    visualDensity: VisualDensity.compact,
    side: BorderSide.none,
    backgroundColor: published
        ? Colors.green.withValues(alpha: 0.09)
        : Colors.orange.withValues(alpha: 0.10),
  );

  Widget _actions(
    VoidCallback onEdit,
    VoidCallback onDelete,
    AppSettings settings,
  ) => Wrap(
    spacing: 0,
    children: [
      IconButton(
        tooltip: settings.tr('تعديل', 'Edit'),
        onPressed: _busy || _loading ? null : onEdit,
        icon: const Icon(Icons.edit_outlined),
      ),
      IconButton(
        tooltip: settings.tr('حذف', 'Delete'),
        onPressed: _busy || _loading ? null : onDelete,
        color: Theme.of(context).colorScheme.error,
        icon: const Icon(Icons.delete_outline_rounded),
      ),
    ],
  );

  String _platformName(String platform, AppSettings settings) =>
      switch (platform) {
        'facebook' => 'Facebook',
        'instagram' => 'Instagram',
        'tiktok' => 'TikTok',
        'telegram' => 'Telegram',
        'youtube' => 'YouTube',
        'x' => 'X',
        'snapchat' => 'Snapchat',
        'whatsapp' => 'WhatsApp',
        'website' => settings.tr('الموقع الإلكتروني', 'Website'),
        _ => settings.tr('أخرى', 'Other'),
      };

  Widget _linkCard(
    Map<String, dynamic> link,
    AppSettings settings, {
    String? parentName,
  }) {
    final label = _localized(link, 'label_ar', 'label_en', settings.isArabic);
    return Card(
      margin: const EdgeInsetsDirectional.only(start: 12, top: 4, bottom: 4),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: AppTheme.ivory,
          foregroundColor: AppTheme.gold,
          child: Icon(switch (link['platform']) {
            'facebook' => Icons.facebook_rounded,
            'instagram' => Icons.camera_alt_outlined,
            'tiktok' => Icons.music_note_rounded,
            'telegram' => Icons.send_rounded,
            'youtube' => Icons.smart_display_outlined,
            'whatsapp' => Icons.chat_rounded,
            'website' => Icons.language_rounded,
            _ => Icons.link_rounded,
          }),
        ),
        title: Text(
          label.isNotEmpty
              ? label
              : _platformName('${link['platform']}', settings),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${_platformName('${link['platform']}', settings)}${parentName == null ? '' : ' · $parentName'}\n${link['url'] ?? ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            _publishChip(link['is_published'] == true, settings),
          ],
        ),
        isThreeLine: true,
        trailing: SizedBox(
          width: 96,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                tooltip: settings.tr('تعديل', 'Edit'),
                onPressed: _busy || _loading
                    ? null
                    : () => _edit(_EditorKind.link, item: link),
                icon: const Icon(Icons.edit_outlined, size: 20),
              ),
              IconButton(
                tooltip: settings.tr('حذف', 'Delete'),
                onPressed: _busy || _loading ? null : () => _deleteLink(link),
                color: Theme.of(context).colorScheme.error,
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
              ),
            ],
          ),
        ),
        contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 4),
        dense: true,
        subtitleTextStyle: Theme.of(context).textTheme.bodySmall,
        titleAlignment: ListTileTitleAlignment.center,
        // The state chip is shown in a compact second row on smaller screens.
        // Keep the link actions accessible without truncating its URL.
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final snapshot = _snapshot;
    final locked = _busy || _loading;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          settings.tr('إدارة معلومات المتجر', 'Manage store information'),
        ),
        actions: [
          IconButton(
            tooltip: settings.tr('تحديث', 'Refresh'),
            onPressed: _checking || _busy ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _checking
          ? const Center(child: CircularProgressIndicator())
          : _error != null && snapshot == null
          ? _errorState(settings)
          : !_authorized
          ? _accessDenied(settings)
          : snapshot == null
          ? _errorState(settings)
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
                children: [
                  if (_loading || locked)
                    const LinearProgressIndicator(minHeight: 2),
                  if (_error != null) _inlineError(settings),
                  _profileCard(snapshot.profile, settings),
                  _sectionHeading(
                    settings.tr('أقسام «من نحن»', 'About sections'),
                    Icons.auto_awesome_outlined,
                    () => _edit(_EditorKind.section),
                    settings,
                  ),
                  if (snapshot.sections.isEmpty)
                    _empty(
                      settings.tr(
                        'لا توجد أقسام بعد. أضف أول قسم.',
                        'No sections yet. Add the first section.',
                      ),
                    )
                  else
                    for (final section in snapshot.sections)
                      _contentCard(
                        title: _localized(
                          section,
                          'title_ar',
                          'title_en',
                          settings.isArabic,
                        ),
                        body: _localized(
                          section,
                          'body_ar',
                          'body_en',
                          settings.isArabic,
                        ),
                        published: section['is_published'] == true,
                        settings: settings,
                        onEdit: () => _edit(_EditorKind.section, item: section),
                        onDelete: () => _delete(_EditorKind.section, section),
                      ),
                  _sectionHeading(
                    settings.tr('الفروع', 'Branches'),
                    Icons.location_on_outlined,
                    () => _edit(_EditorKind.location),
                    settings,
                  ),
                  if (snapshot.locations.isEmpty)
                    _empty(
                      settings.tr(
                        'لم تتم إضافة فروع بعد.',
                        'No branches have been added yet.',
                      ),
                    )
                  else
                    for (final location in snapshot.locations)
                      _locationCard(location, snapshot, settings),
                  _sectionHeading(
                    settings.tr('روابط المتجر العامة', 'General store links'),
                    Icons.public_rounded,
                    () => _edit(_EditorKind.link),
                    settings,
                  ),
                  ...snapshot.links
                      .where((link) => link['location_id'] == null)
                      .map((link) => _linkCard(link, settings)),
                  if (snapshot.links.every(
                    (link) => link['location_id'] != null,
                  ))
                    _empty(
                      settings.tr(
                        'لا توجد روابط عامة. الروابط داخل الفروع تُدار في بطاقة كل فرع.',
                        'No general links yet. Branch-specific links are managed under each branch.',
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _errorState(AppSettings settings) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_outlined, size: 44, color: AppTheme.gold),
          const SizedBox(height: 12),
          Text(
            _error == null
                ? settings.tr(
                    'تعذر تحميل معلومات المتجر.',
                    'Could not load store information.',
                  )
                : friendlyError(_error!, settings.isArabic),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(settings.tr('إعادة المحاولة', 'Retry')),
          ),
        ],
      ),
    ),
  );

  Widget _inlineError(AppSettings settings) => Card(
    color: Theme.of(context).colorScheme.errorContainer,
    child: ListTile(
      leading: const Icon(Icons.error_outline_rounded),
      title: Text(friendlyError(_error!, settings.isArabic)),
      trailing: IconButton(
        tooltip: settings.tr('إعادة المحاولة', 'Retry'),
        onPressed: _refresh,
        icon: const Icon(Icons.refresh_rounded),
      ),
    ),
  );

  Widget _accessDenied(AppSettings settings) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.lock_outline_rounded,
            size: 44,
            color: AppTheme.gold,
          ),
          const SizedBox(height: 12),
          Text(
            settings.tr(
              'هذه الصفحة متاحة للمدير فقط.',
              'This page is available to administrators only.',
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(settings.tr('إعادة التحقق', 'Check again')),
          ),
        ],
      ),
    ),
  );

  Widget _profileCard(Map<String, dynamic> profile, AppSettings settings) {
    final name = _localized(
      profile,
      'store_name_ar',
      'store_name_en',
      settings.isArabic,
    );
    final owner = _localized(
      profile,
      'owner_name_ar',
      'owner_name_en',
      settings.isArabic,
    );
    final description = _localized(
      profile,
      'description_ar',
      'description_en',
      settings.isArabic,
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsetsDirectional.fromSTEB(18, 16, 10, 16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.topStart,
                end: AlignmentDirectional.bottomEnd,
                colors: [AppTheme.navy, Color(0xFF345264)],
              ),
            ),
            child: Row(
              children: [
                const CircleAvatar(
                  backgroundColor: AppTheme.gold,
                  foregroundColor: Colors.white,
                  child: Icon(Icons.storefront_rounded),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name.isEmpty
                            ? settings.tr('ملف المتجر', 'Store profile')
                            : name,
                        style: Theme.of(
                          context,
                        ).textTheme.titleMedium?.copyWith(color: Colors.white),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        settings.tr(
                          'الملف الأساسي ومعلومات التواصل',
                          'Core profile and contact information',
                        ),
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: settings.tr(
                    'تعديل ملف المتجر',
                    'Edit store profile',
                  ),
                  onPressed: _busy || _loading
                      ? null
                      : () => _edit(_EditorKind.profile, item: profile),
                  icon: const Icon(Icons.edit_outlined, color: Colors.white),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (owner.isNotEmpty) ...[
                      const Icon(
                        Icons.person_outline_rounded,
                        size: 19,
                        color: AppTheme.gold,
                      ),
                      const SizedBox(width: 7),
                      Expanded(child: Text(owner)),
                      const SizedBox(width: 8),
                    ],
                    _publishChip(profile['is_published'] == true, settings),
                  ],
                ),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    description,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const Divider(height: 22),
                Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  children: [
                    if ('${profile['phone'] ?? ''}'.trim().isNotEmpty)
                      _detail(Icons.call_outlined, '${profile['phone']}'),
                    if ('${profile['whatsapp_phone'] ?? ''}'.trim().isNotEmpty)
                      _detail(
                        Icons.chat_outlined,
                        '${profile['whatsapp_phone']}',
                      ),
                    if ('${profile['email'] ?? ''}'.trim().isNotEmpty)
                      _detail(Icons.email_outlined, '${profile['email']}'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _detail(IconData icon, String value) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16, color: AppTheme.gold),
      const SizedBox(width: 5),
      Text(value),
    ],
  );

  Widget _contentCard({
    required String title,
    required String body,
    required bool published,
    required AppSettings settings,
    required VoidCallback onEdit,
    required VoidCallback onDelete,
  }) => Card(
    child: Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 13, 8, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              _actions(onEdit, onDelete, settings),
            ],
          ),
          Text(body, maxLines: 5, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 8),
          _publishChip(published, settings),
        ],
      ),
    ),
  );

  Widget _locationCard(
    Map<String, dynamic> location,
    StoreAboutSnapshot snapshot,
    AppSettings settings,
  ) {
    final id = location['id'];
    final name = _localized(
      location,
      'label_ar',
      'label_en',
      settings.isArabic,
    );
    final address = _localized(
      location,
      'address_ar',
      'address_en',
      settings.isArabic,
    );
    final links = snapshot.links.where((link) => link['location_id'] == id);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const CircleAvatar(
                  backgroundColor: AppTheme.ivory,
                  foregroundColor: AppTheme.gold,
                  child: Icon(Icons.store_mall_directory_outlined),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(address),
                        if ('${location['phone'] ?? ''}'.trim().isNotEmpty) ...[
                          const SizedBox(height: 5),
                          _detail(Icons.call_outlined, '${location['phone']}'),
                        ],
                      ],
                    ),
                  ),
                ),
                _actions(
                  () => _edit(_EditorKind.location, item: location),
                  () => _delete(_EditorKind.location, location),
                  settings,
                ),
              ],
            ),
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 52),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  _publishChip(location['is_published'] == true, settings),
                  if (location['latitude'] != null &&
                      location['longitude'] != null)
                    Text(
                      '${location['latitude']}, ${location['longitude']}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            const Divider(height: 20),
            Row(
              children: [
                Expanded(
                  child: Text(
                    settings.tr('روابط هذا الفرع', 'Branch links'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextButton.icon(
                  onPressed: _busy || _loading
                      ? null
                      : () =>
                            _edit(_EditorKind.link, item: {'location_id': id}),
                  icon: const Icon(Icons.add_link_rounded, size: 18),
                  label: Text(settings.tr('إضافة رابط', 'Add link')),
                ),
              ],
            ),
            if (links.isEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8, bottom: 4),
                child: Text(
                  settings.tr(
                    'لا توجد روابط لهذا الفرع.',
                    'No links for this branch.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else
              for (final link in links)
                _linkCard(link, settings, parentName: name),
          ],
        ),
      ),
    );
  }
}

enum _EditorKind { profile, section, location, link }

typedef _SaveEditor = Future<void> Function(Map<String, dynamic> values);

class _AboutEditorDialog extends StatefulWidget {
  const _AboutEditorDialog({
    required this.kind,
    required this.initial,
    required this.locations,
    required this.onSave,
  });

  final _EditorKind kind;
  final Map<String, dynamic> initial;
  final List<Map<String, dynamic>> locations;
  final _SaveEditor onSave;

  @override
  State<_AboutEditorDialog> createState() => _AboutEditorDialogState();
}

class _AboutEditorDialogState extends State<_AboutEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _controllers = {};
  bool _published = true;
  bool _saving = false;
  String? _platform;
  String? _locationId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _published = widget.initial['is_published'] != false;
    _platform = widget.initial['platform'] as String? ?? 'instagram';
    _locationId = widget.initial['location_id'] as String?;
    for (final field in _fields) {
      final value = widget.initial[field.key];
      _controllers[field.key] = TextEditingController(
        text: value == null ? '' : '$value',
      );
    }
  }

  List<_EditorField> get _fields {
    const profile = <_EditorField>[
      _EditorField(
        'store_name_ar',
        'اسم المتجر بالعربية',
        'Store name in Arabic',
        required: true,
      ),
      _EditorField(
        'store_name_en',
        'اسم المتجر بالإنجليزية',
        'Store name in English',
      ),
      _EditorField(
        'owner_name_ar',
        'اسم المالك بالعربية',
        'Owner name in Arabic',
      ),
      _EditorField(
        'owner_name_en',
        'اسم المالك بالإنجليزية',
        'Owner name in English',
      ),
      _EditorField(
        'description_ar',
        'وصف المتجر بالعربية',
        'Store description in Arabic',
        multiline: true,
      ),
      _EditorField(
        'description_en',
        'وصف المتجر بالإنجليزية',
        'Store description in English',
        multiline: true,
      ),
      _EditorField('phone', 'الهاتف', 'Phone'),
      _EditorField('whatsapp_phone', 'هاتف واتساب', 'WhatsApp phone'),
      _EditorField('email', 'البريد الإلكتروني', 'Email', email: true),
      _EditorField(
        'opening_hours_ar',
        'ساعات العمل بالعربية',
        'Opening hours in Arabic',
        multiline: true,
      ),
      _EditorField(
        'opening_hours_en',
        'ساعات العمل بالإنجليزية',
        'Opening hours in English',
        multiline: true,
      ),
    ];
    const section = <_EditorField>[
      _EditorField(
        'title_ar',
        'عنوان القسم بالعربية',
        'Section title in Arabic',
        required: true,
      ),
      _EditorField(
        'title_en',
        'عنوان القسم بالإنجليزية',
        'Section title in English',
      ),
      _EditorField(
        'body_ar',
        'محتوى القسم بالعربية',
        'Section text in Arabic',
        required: true,
        multiline: true,
      ),
      _EditorField(
        'body_en',
        'محتوى القسم بالإنجليزية',
        'Section text in English',
        multiline: true,
      ),
    ];
    const location = <_EditorField>[
      _EditorField(
        'label_ar',
        'اسم الفرع بالعربية',
        'Branch name in Arabic',
        required: true,
      ),
      _EditorField(
        'label_en',
        'اسم الفرع بالإنجليزية',
        'Branch name in English',
      ),
      _EditorField(
        'address_ar',
        'العنوان بالعربية',
        'Address in Arabic',
        required: true,
        multiline: true,
      ),
      _EditorField(
        'address_en',
        'العنوان بالإنجليزية',
        'Address in English',
        multiline: true,
      ),
      _EditorField('phone', 'هاتف الفرع', 'Branch phone'),
      _EditorField(
        'map_url',
        'رابط الخريطة (HTTPS)',
        'Map URL (HTTPS)',
        url: true,
      ),
      _EditorField('latitude', 'خط العرض', 'Latitude', number: true),
      _EditorField('longitude', 'خط الطول', 'Longitude', number: true),
    ];
    const link = <_EditorField>[
      _EditorField('label_ar', 'اسم الرابط بالعربية', 'Link label in Arabic'),
      _EditorField(
        'label_en',
        'اسم الرابط بالإنجليزية',
        'Link label in English',
      ),
      _EditorField('url', 'رابط HTTPS', 'HTTPS URL', required: true, url: true),
    ];
    return switch (widget.kind) {
      _EditorKind.profile => profile,
      _EditorKind.section => section,
      _EditorKind.location => location,
      _EditorKind.link => link,
    };
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _title(AppSettings s) {
    final editing =
        widget.kind != _EditorKind.profile && widget.initial['id'] != null;
    return switch (widget.kind) {
      _EditorKind.profile => s.tr('تعديل ملف المتجر', 'Edit store profile'),
      _EditorKind.section => s.tr(
        editing ? 'تعديل القسم' : 'إضافة قسم',
        editing ? 'Edit section' : 'Add section',
      ),
      _EditorKind.location => s.tr(
        editing ? 'تعديل الفرع' : 'إضافة فرع',
        editing ? 'Edit branch' : 'Add branch',
      ),
      _EditorKind.link => s.tr(
        editing ? 'تعديل الرابط' : 'إضافة رابط',
        editing ? 'Edit link' : 'Add link',
      ),
    };
  }

  String? _validate(_EditorField field, String? raw, AppSettings settings) {
    final value = (raw ?? '').trim();
    if (field.required && value.isEmpty) {
      return settings.tr('هذا الحقل مطلوب.', 'This field is required.');
    }
    if (value.isEmpty) return null;
    if (field.email && !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value)) {
      return settings.tr(
        'أدخل بريداً إلكترونياً صالحاً.',
        'Enter a valid email address.',
      );
    }
    if (field.url) {
      final uri = Uri.tryParse(value);
      if (uri == null ||
          uri.scheme.toLowerCase() != 'https' ||
          uri.host.isEmpty) {
        return settings.tr(
          'أدخل رابطاً صالحاً يبدأ بـ https://.',
          'Enter a valid URL starting with https://.',
        );
      }
    }
    if (field.number) {
      final number = double.tryParse(value);
      if (number == null || !number.isFinite) {
        return settings.tr('أدخل رقماً صالحاً.', 'Enter a valid number.');
      }
      final isLatitude = field.key == 'latitude';
      if ((isLatitude && (number < -90 || number > 90)) ||
          (!isLatitude && (number < -180 || number > 180))) {
        return settings.tr(
          'القيمة خارج النطاق الجغرافي المسموح.',
          'The value is outside the valid geographic range.',
        );
      }
    }
    return null;
  }

  Future<void> _submit(AppSettings settings) async {
    if (_saving || !_formKey.currentState!.validate()) return;
    if (widget.kind == _EditorKind.location) {
      final latitude = _controllers['latitude']!.text.trim();
      final longitude = _controllers['longitude']!.text.trim();
      if (latitude.isEmpty != longitude.isEmpty) {
        setState(
          () => _error = settings.tr(
            'أدخل خط العرض وخط الطول معاً أو اتركهما فارغين.',
            'Enter both latitude and longitude, or leave both empty.',
          ),
        );
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final values = <String, dynamic>{
      for (final field in _fields)
        field.key: field.number
            ? (_controllers[field.key]!.text.trim().isEmpty
                  ? null
                  : double.parse(_controllers[field.key]!.text.trim()))
            : _controllers[field.key]!.text.trim(),
      'is_published': _published,
    };
    if (widget.kind == _EditorKind.link) {
      values['platform'] = _platform;
      values['location_id'] = _locationId;
    }
    try {
      await widget.onSave(values);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = friendlyError(error, settings.isArabic);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final screen = MediaQuery.sizeOf(context);
    final textFields = _fields.map((field) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          controller: _controllers[field.key],
          enabled: !_saving,
          keyboardType: field.email
              ? TextInputType.emailAddress
              : field.url
              ? TextInputType.url
              : field.number
              ? const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                )
              : field.multiline
              ? TextInputType.multiline
              : TextInputType.text,
          minLines: field.multiline ? 3 : 1,
          maxLines: field.multiline ? 5 : 1,
          textDirection: field.number || field.url || field.email
              ? TextDirection.ltr
              : null,
          decoration: InputDecoration(
            labelText: settings.tr(field.ar, field.en),
            alignLabelWithHint: field.multiline,
          ),
          validator: (value) => _validate(field, value, settings),
        ),
      );
    }).toList();

    return AlertDialog(
      title: Text(_title(settings)),
      content: SizedBox(
        width: 520,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: screen.height * 0.66),
          child: Form(
            key: _formKey,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (widget.kind == _EditorKind.link) ...[
                  DropdownButtonFormField<String>(
                    initialValue: _platform,
                    decoration: InputDecoration(
                      labelText: settings.tr('المنصة', 'Platform'),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'facebook',
                        child: Text('Facebook'),
                      ),
                      DropdownMenuItem(
                        value: 'instagram',
                        child: Text('Instagram'),
                      ),
                      DropdownMenuItem(value: 'tiktok', child: Text('TikTok')),
                      DropdownMenuItem(
                        value: 'telegram',
                        child: Text('Telegram'),
                      ),
                      DropdownMenuItem(
                        value: 'youtube',
                        child: Text('YouTube'),
                      ),
                      DropdownMenuItem(value: 'x', child: Text('X')),
                      DropdownMenuItem(
                        value: 'snapchat',
                        child: Text('Snapchat'),
                      ),
                      DropdownMenuItem(
                        value: 'whatsapp',
                        child: Text('WhatsApp'),
                      ),
                      DropdownMenuItem(
                        value: 'website',
                        child: Text('Website'),
                      ),
                      DropdownMenuItem(value: 'other', child: Text('Other')),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _platform = value),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: _locationId,
                    decoration: InputDecoration(
                      labelText: settings.tr('مكان الرابط', 'Link scope'),
                    ),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          settings.tr('عام للمتجر', 'General store link'),
                        ),
                      ),
                      for (final location in widget.locations)
                        DropdownMenuItem<String?>(
                          value: location['id'] as String,
                          child: Text(
                            _locationTitle(location, settings),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _locationId = value),
                  ),
                  const SizedBox(height: 12),
                ],
                ...textFields,
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    settings.tr(
                      'منشور على صفحة المتجر',
                      'Published on the store page',
                    ),
                  ),
                  subtitle: Text(
                    _published
                        ? settings.tr('يظهر للزوار', 'Visible to visitors')
                        : settings.tr(
                            'مسودة، لن يظهر للزوار',
                            'Draft, hidden from visitors',
                          ),
                  ),
                  value: _published,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _published = value),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(settings.tr('إلغاء', 'Cancel')),
        ),
        FilledButton.icon(
          onPressed: _saving ? null : () => _submit(settings),
          icon: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
          label: Text(
            _saving
                ? settings.tr('جارٍ الحفظ...', 'Saving...')
                : settings.tr('حفظ', 'Save'),
          ),
        ),
      ],
    );
  }

  String _locationTitle(Map<String, dynamic> location, AppSettings settings) {
    final preferred =
        '${location[settings.isArabic ? 'label_ar' : 'label_en'] ?? ''}'.trim();
    if (preferred.isNotEmpty) return preferred;
    return '${location[settings.isArabic ? 'label_en' : 'label_ar'] ?? ''}'
        .trim();
  }
}

class _EditorField {
  const _EditorField(
    this.key,
    this.ar,
    this.en, {
    this.required = false,
    this.multiline = false,
    this.email = false,
    this.url = false,
    this.number = false,
  });

  final String key;
  final String ar;
  final String en;
  final bool required;
  final bool multiline;
  final bool email;
  final bool url;
  final bool number;
}
