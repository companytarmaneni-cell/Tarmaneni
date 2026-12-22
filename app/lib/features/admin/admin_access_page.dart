import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/admin_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../auth/auth_actions.dart';
import 'admin_page.dart';

class AdminAccessPage extends StatefulWidget {
  const AdminAccessPage({super.key});

  @override
  State<AdminAccessPage> createState() => _AdminAccessPageState();
}

class _AdminAccessPageState extends State<AdminAccessPage> {
  bool _busy = false;

  Future<void> _continue() async {
    if (_busy) return;
    final settings = context.read<AppSettings>();
    setState(() => _busy = true);
    try {
      final authenticated = await requireAuthentication(
        context,
        prompt: settings.tr(
          'يرجى تسجيل الدخول بحساب المدير للتحقق من صلاحية الوصول إلى لوحة التحكم.',
          'Sign in with the administrator account so we can verify access to the dashboard.',
        ),
      );
      if (!authenticated || !mounted) return;

      final authorized = await AdminService(Supabase.instance.client).isAdmin();
      if (!mounted) return;
      if (!authorized) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              settings.tr(
                'هذا الحساب لا يملك صلاحية المدير.',
                'This account does not have administrator access.',
              ),
            ),
          ),
        );
        return;
      }

      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute<void>(builder: (_) => const AdminPage()));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(error, settings.isArabic))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    return Scaffold(
      appBar: AppBar(
        title: Text(settings.tr('دخول المدير', 'Administrator access')),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF4EFE6),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 40,
                    color: Color(0xFF806032),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  settings.tr(
                    'لوحة إدارة متجر ترمانيني',
                    'Tarmani Store Admin',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  settings.tr(
                    'هذا المدخل متاح من داخل التطبيق. سنطلب تسجيل الدخول عند الحاجة ثم نتحقق من صلاحية المدير قبل فتح لوحة التحكم.',
                    'This entry is available inside the app. Sign in if needed; administrator permissions are verified before the dashboard opens.',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 26),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _continue,
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.lock_open_rounded),
                    label: Text(
                      settings.tr('التحقق والمتابعة', 'Verify and continue'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
