import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';

class LanguageAction extends StatelessWidget {
  const LanguageAction({super.key, this.enabled = true});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    return TextButton.icon(
      onPressed: enabled
          ? () async {
              try {
                await settings.setLanguage(settings.isArabic ? 'en' : 'ar');
              } catch (error) {
                if (!context.mounted) return;
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(
                    content: Text(friendlyError(error, settings.isArabic)),
                  ),
                );
              }
            }
          : null,
      icon: const Icon(Icons.language),
      label: Text(settings.tr('English', 'العربية')),
    );
  }
}
