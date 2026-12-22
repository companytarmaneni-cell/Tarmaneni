import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import 'language_action.dart';

class UpdatePasswordPage extends StatefulWidget {
  const UpdatePasswordPage({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<UpdatePasswordPage> createState() => _UpdatePasswordPageState();
}

class _UpdatePasswordPageState extends State<UpdatePasswordPage> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool _busy = false;
  Object? _error;

  Future<void> _update() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: _password.text),
      );
      if (!mounted) return;
      final settings = context.read<AppSettings>();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            settings.tr('تم تحديث كلمة المرور', 'Password updated'),
          ),
        ),
      );
      widget.onFinished();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(settings.tr('كلمة مرور جديدة', 'New password')),
          actions: [LanguageAction(enabled: !_busy)],
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      settings.tr(
                        'اختر كلمة مرور قوية لحسابك.',
                        'Choose a strong password for your account.',
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: _password,
                      enabled: !_busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      autofillHints: const [AutofillHints.newPassword],
                      decoration: InputDecoration(
                        labelText: settings.tr(
                          'كلمة المرور الجديدة',
                          'New password',
                        ),
                      ),
                      validator: (value) =>
                          (value ?? '').length < 8 || value!.length > 128
                          ? settings.tr(
                              'استخدم من 8 إلى 128 حرفاً',
                              'Use 8 to 128 characters',
                            )
                          : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _confirmation,
                      enabled: !_busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: settings.tr(
                          'تأكيد كلمة المرور',
                          'Confirm password',
                        ),
                      ),
                      validator: (value) => value != _password.text
                          ? settings.tr(
                              'كلمتا المرور غير متطابقتين',
                              'Passwords do not match',
                            )
                          : null,
                      onFieldSubmitted: (_) => _update(),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text(
                          friendlyError(_error!, settings.isArabic),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _busy ? null : _update,
                      child: Text(
                        _busy
                            ? settings.tr('يرجى الانتظار...', 'Please wait…')
                            : settings.tr('حفظ كلمة المرور', 'Save password'),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _cancel,
                      child: Text(
                        settings.tr(
                          'إلغاء وتسجيل الخروج',
                          'Cancel and sign out',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
