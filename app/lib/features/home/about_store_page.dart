import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_theme.dart';
import '../../core/services/store_about_service.dart';
import '../../core/settings/app_settings.dart';

class AboutStorePage extends StatefulWidget {
  const AboutStorePage({super.key});

  @override
  State<AboutStorePage> createState() => _AboutStorePageState();
}

class _AboutStorePageState extends State<AboutStorePage> {
  late final StoreAboutService _service;
  StoreAboutSnapshot? _snapshot;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _service = StoreAboutService(Supabase.instance.client);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _service.loadPublic();
      if (!mounted) return;
      setState(() {
        _snapshot = data;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  String _localized(
    Map<String, dynamic> row,
    String arabicKey,
    String englishKey,
    bool isArabic, {
    String fallback = '',
  }) {
    final preferred = (row[isArabic ? arabicKey : englishKey] as String? ?? '')
        .trim();
    if (preferred.isNotEmpty) return preferred;
    final other = (row[isArabic ? englishKey : arabicKey] as String? ?? '')
        .trim();
    return other.isNotEmpty ? other : fallback;
  }

  Future<void> _open(Uri uri) async {
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
          mounted) {
        _message(
          context.read<AppSettings>().tr(
            'تعذر فتح الرابط على هذا الجهاز.',
            'This device could not open the link.',
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        _message(
          context.read<AppSettings>().tr(
            'تعذر فتح الرابط على هذا الجهاز.',
            'This device could not open the link.',
          ),
        );
      }
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  IconData _platformIcon(String platform) => switch (platform) {
    'facebook' => Icons.facebook_rounded,
    'instagram' => Icons.camera_alt_outlined,
    'tiktok' => Icons.music_note_rounded,
    'telegram' => Icons.send_rounded,
    'youtube' => Icons.smart_display_outlined,
    'x' => Icons.alternate_email_rounded,
    'snapchat' => Icons.camera_outlined,
    'whatsapp' => Icons.chat_rounded,
    'website' => Icons.language_rounded,
    _ => Icons.open_in_new_rounded,
  };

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
        _ => settings.tr('رابط تواصل', 'Contact link'),
      };

  Widget _sectionTitle(String text, IconData icon) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 4, top: 22, bottom: 8),
    child: Row(
      children: [
        Icon(icon, color: AppTheme.gold, size: 22),
        const SizedBox(width: 9),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.titleLarge),
        ),
      ],
    ),
  );

  Widget _contactButton({
    required IconData icon,
    required String label,
    required Uri uri,
  }) => OutlinedButton.icon(
    onPressed: () => _open(uri),
    icon: Icon(icon),
    label: Text(label),
  );

  String _phoneDigits(String value) {
    var digits = value.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('00')) digits = digits.substring(2);
    return digits;
  }

  Widget _socialButton(Map<String, dynamic> link, AppSettings settings) {
    final platform = link['platform'] as String? ?? 'other';
    final label = _localized(
      link,
      'label_ar',
      'label_en',
      settings.isArabic,
      fallback: _platformName(platform, settings),
    );
    final url = Uri.tryParse(link['url'] as String? ?? '');
    if (url == null ||
        url.scheme.toLowerCase() != 'https' ||
        url.host.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8, bottom: 8),
      child: OutlinedButton.icon(
        onPressed: () => _open(url),
        icon: Icon(_platformIcon(platform), size: 18),
        label: Text(label),
      ),
    );
  }

  Widget _emptyNote(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
  );

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final snapshot = _snapshot;
    final profile = snapshot?.profile;
    final storeName = profile == null
        ? settings.tr('متجر ترمانيني', 'Tarmanini Store')
        : _localized(
            profile,
            'store_name_ar',
            'store_name_en',
            settings.isArabic,
            fallback: settings.tr('متجر ترمانيني', 'Tarmanini Store'),
          );
    final description = profile == null
        ? ''
        : _localized(
            profile,
            'description_ar',
            'description_en',
            settings.isArabic,
          );
    final owner = profile == null
        ? ''
        : _localized(
            profile,
            'owner_name_ar',
            'owner_name_en',
            settings.isArabic,
          );
    final generalLinks =
        snapshot?.links.where((link) => link['location_id'] == null).toList() ??
        <Map<String, dynamic>>[];
    final hoursKey = settings.isArabic
        ? 'opening_hours_ar'
        : 'opening_hours_en';

    return Scaffold(
      appBar: AppBar(title: Text(settings.tr('من نحن', 'About us'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
          children: [
            Container(
              padding: const EdgeInsets.all(21),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: AlignmentDirectional.topStart,
                  end: AlignmentDirectional.bottomEnd,
                  colors: [AppTheme.navy, Color(0xFF345264)],
                ),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: AppTheme.gold,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(
                      Icons.storefront_rounded,
                      color: Colors.white,
                      size: 31,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          storeName,
                          style: Theme.of(
                            context,
                          ).textTheme.titleLarge?.copyWith(color: Colors.white),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          settings.tr(
                            'معلومات المتجر وفروعه',
                            'Store and branch information',
                          ),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Colors.white.withValues(alpha: 0.8),
                              ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (_error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Text(
                        settings.tr(
                          'تعذر تحميل معلومات المتجر. تحقق من الاتصال ثم أعد المحاولة.',
                          'Could not load store information. Check your connection and retry.',
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: Text(settings.tr('إعادة المحاولة', 'Retry')),
                      ),
                    ],
                  ),
                ),
              ),
            if (!_loading && _error == null && profile == null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: _emptyNote(
                    settings.tr(
                      'معلومات المتجر قيد الإعداد.',
                      'Store information is being prepared.',
                    ),
                  ),
                ),
              ),
            if (profile != null && owner.isNotEmpty) ...[
              _sectionTitle(
                settings.tr('صاحب المتجر', 'Store owner'),
                Icons.person_outline_rounded,
              ),
              Card(
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFF4EFE6),
                    foregroundColor: AppTheme.gold,
                    child: Icon(Icons.person_rounded),
                  ),
                  title: Text(settings.tr('صاحب المتجر', 'Store owner')),
                  subtitle: Text(owner),
                ),
              ),
            ],
            if (profile != null && description.isNotEmpty) ...[
              _sectionTitle(
                settings.tr('نبذة عن المتجر', 'About the store'),
                Icons.auto_awesome_outlined,
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    description,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
            ],
            if (profile != null && snapshot!.sections.isNotEmpty) ...[
              for (final section in snapshot.sections)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _localized(
                              section,
                              'title_ar',
                              'title_en',
                              settings.isArabic,
                            ),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 9),
                          Text(
                            _localized(
                              section,
                              'body_ar',
                              'body_en',
                              settings.isArabic,
                            ),
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
            if (profile != null) ...[
              _sectionTitle(
                settings.tr('التواصل مع المتجر', 'Contact the store'),
                Icons.contact_phone_outlined,
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: [
                      if ((profile['phone'] as String? ?? '').trim().isNotEmpty)
                        _contactButton(
                          icon: Icons.call_outlined,
                          label: settings.tr('اتصال', 'Call'),
                          uri: Uri(
                            scheme: 'tel',
                            path: profile['phone'] as String,
                          ),
                        ),
                      if ((profile['whatsapp_phone'] as String? ?? '')
                              .trim()
                              .isNotEmpty &&
                          _phoneDigits(
                            profile['whatsapp_phone'] as String,
                          ).isNotEmpty)
                        _contactButton(
                          icon: Icons.chat_outlined,
                          label: 'WhatsApp',
                          uri: Uri.parse(
                            'https://wa.me/${_phoneDigits(profile['whatsapp_phone'] as String)}',
                          ),
                        ),
                      if ((profile['email'] as String? ?? '').trim().isNotEmpty)
                        _contactButton(
                          icon: Icons.email_outlined,
                          label: settings.tr('البريد الإلكتروني', 'Email'),
                          uri: Uri(
                            scheme: 'mailto',
                            path: profile['email'] as String,
                          ),
                        ),
                      if ((profile[hoursKey] as String? ?? '')
                          .trim()
                          .isNotEmpty)
                        Chip(
                          avatar: const Icon(Icons.schedule_outlined, size: 18),
                          label: Text(
                            _localized(
                              profile,
                              'opening_hours_ar',
                              'opening_hours_en',
                              settings.isArabic,
                            ),
                          ),
                        ),
                      if ((profile['phone'] as String? ?? '').trim().isEmpty &&
                          (profile['whatsapp_phone'] as String? ?? '')
                              .trim()
                              .isEmpty &&
                          (profile['email'] as String? ?? '').trim().isEmpty)
                        _emptyNote(
                          settings.tr(
                            'سيتم إضافة بيانات التواصل عند توفرها.',
                            'Contact details will appear when provided.',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            if (profile != null) ...[
              _sectionTitle(
                settings.tr('فروعنا وعناويننا', 'Branches and addresses'),
                Icons.location_on_outlined,
              ),
              if (snapshot!.locations.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: _emptyNote(
                      settings.tr(
                        'لم تتم إضافة عناوين الفروع بعد.',
                        'Branch addresses have not been added yet.',
                      ),
                    ),
                  ),
                ),
              for (final location in snapshot.locations)
                _branchCard(location, snapshot, settings),
              if (generalLinks.isNotEmpty) ...[
                _sectionTitle(
                  settings.tr('روابط التواصل العامة', 'Store social links'),
                  Icons.public_rounded,
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      children: generalLinks
                          .map((link) => _socialButton(link, settings))
                          .toList(),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _branchCard(
    Map<String, dynamic> location,
    StoreAboutSnapshot snapshot,
    AppSettings settings,
  ) {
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
    final phone = (location['phone'] as String? ?? '').trim();
    final branchLinks = snapshot.links
        .where((link) => link['location_id'] == location['id'])
        .toList();
    final mapUrl = (location['map_url'] as String? ?? '').trim();
    final latitude = location['latitude'];
    final longitude = location['longitude'];
    Uri? mapUri;
    if (mapUrl.isNotEmpty) {
      mapUri = Uri.tryParse(mapUrl);
    } else if (latitude != null && longitude != null) {
      mapUri = Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': '$latitude,$longitude',
      });
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const CircleAvatar(
                  backgroundColor: Color(0xFFF4EFE6),
                  foregroundColor: AppTheme.gold,
                  child: Icon(Icons.store_mall_directory_outlined),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 5),
                      Text(address),
                    ],
                  ),
                ),
              ],
            ),
            if (phone.isNotEmpty) ...[
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () => _open(Uri(scheme: 'tel', path: phone)),
                icon: const Icon(Icons.call_outlined),
                label: Text(phone),
              ),
            ],
            if (mapUri != null && mapUri.scheme.toLowerCase() == 'https')
              TextButton.icon(
                onPressed: () => _open(mapUri!),
                icon: const Icon(Icons.directions_outlined),
                label: Text(settings.tr('عرض على الخريطة', 'Open map')),
              ),
            if (branchLinks.isNotEmpty) ...[
              const Divider(height: 16),
              Wrap(
                spacing: 6,
                runSpacing: 2,
                children: branchLinks
                    .map((link) => _socialButton(link, settings))
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
