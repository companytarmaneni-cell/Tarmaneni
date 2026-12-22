import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_config.dart';
import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import 'language_action.dart';

String get authEmailRedirect =>
    kIsWeb ? '${Uri.base.origin}/' : AppConfig.callbackUrl;

enum _AuthMode { signIn, register, forgotPassword }

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.prompt});

  final String? prompt;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  final _name = TextEditingController();
  _AuthMode _mode = _AuthMode.signIn;
  bool _busy = false;
  bool _passwordVisible = false;
  Object? _error;
  bool _confirmationNotice = false;
  bool _recoveryNotice = false;

  String? _validateEmail(String? value) {
    final settings = context.read<AppSettings>();
    final email = (value ?? '').trim();
    if (email.length > 254 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      return settings.tr(
        'أدخل بريداً إلكترونياً صالحاً',
        'Enter a valid email address',
      );
    }
    return null;
  }

  void _changeMode(_AuthMode mode) {
    if (_busy) return;
    setState(() {
      _mode = mode;
      _error = null;
      _confirmationNotice = false;
      _recoveryNotice = false;
      _password.clear();
      _confirmPassword.clear();
    });
    _form.currentState?.reset();
  }

  Future<void> _submit() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    final mode = _mode;
    setState(() {
      _busy = true;
      _error = null;
      _confirmationNotice = false;
      _recoveryNotice = false;
    });
    try {
      final auth = Supabase.instance.client.auth;
      if (mode == _AuthMode.register) {
        final response = await auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
          data: {'full_name': _name.text.trim()},
          emailRedirectTo: authEmailRedirect,
        );
        // Confirmation may be required; a successful signup is not a session.
        if (!mounted) return;
        if (response.session != null) {
          Navigator.of(context).pop(true);
          return;
        }
        setState(() {
          _confirmationNotice = true;
          _mode = _AuthMode.signIn;
          _password.clear();
          _confirmPassword.clear();
        });
      } else if (mode == _AuthMode.forgotPassword) {
        await auth.resetPasswordForEmail(
          _email.text.trim(),
          redirectTo: authEmailRedirect,
        );
        if (!mounted) return;
        setState(() => _recoveryNotice = true);
      } else {
        await auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
        if (!mounted) return;
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) return;
      // Do not reveal whether an email address is registered on recovery/signup.
      if (error is AuthException &&
          (error.code == 'user_already_exists' ||
              error.code == 'email_exists' ||
              error.code == 'user_not_found')) {
        setState(() {
          _confirmationNotice = mode == _AuthMode.register;
          _recoveryNotice = mode == _AuthMode.forgotPassword;
          if (mode == _AuthMode.signIn) _error = error;
        });
      } else {
        setState(() => _error = error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendConfirmation() async {
    if (_busy) return;
    if (_validateEmail(_email.text) != null) {
      _form.currentState?.validate();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.resend(
        type: OtpType.signup,
        email: _email.text.trim(),
        emailRedirectTo: authEmailRedirect,
      );
      if (mounted) setState(() => _confirmationNotice = true);
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.code == 'user_not_found' ||
          error.code == 'email_not_confirmed' ||
          error.code == 'email_exists') {
        setState(() => _confirmationNotice = true);
      } else {
        setState(() => _error = error);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final register = _mode == _AuthMode.register;
    final forgot = _mode == _AuthMode.forgotPassword;
    final title = register
        ? settings.tr('إنشاء حساب جديد', 'Create an account')
        : forgot
        ? settings.tr('استعادة كلمة المرور', 'Reset your password')
        : settings.tr('مرحباً بعودتك', 'Welcome back');
    final subtitle = register
        ? settings.tr(
            'أنشئ حسابك لتتابع اختياراتك وتتمّم طلباتك بسهولة.',
            'Create an account to save your picks and shop with ease.',
          )
        : forgot
        ? settings.tr(
            'أدخل بريدك الإلكتروني وسنساعدك على استعادة حسابك.',
            'Enter your email and we will help you recover your account.',
          )
        : settings.tr(
            'سجّل دخولك واكتشف أحدث الإطلالات المختارة لك.',
            'Sign in to discover the latest styles selected for you.',
          );

    return Scaffold(
      backgroundColor: const Color(0xFFF5F3EE),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: const Color(0xFFE8E3D9)),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: LanguageAction(enabled: !_busy),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _StoreBrandBanner(isArabic: settings.isArabic),
                      if (widget.prompt != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF6F0E5),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE7D8BD)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.lock_open_rounded,
                                color: Color(0xFF806032),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  widget.prompt!,
                                  style: const TextStyle(height: 1.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 26),
                      Text(
                        title,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              color: const Color(0xFF172632),
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: const Color(0xFF697176),
                          height: 1.6,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(26),
                          border: Border.all(color: const Color(0xFFEAE6DE)),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x0D172632),
                              blurRadius: 24,
                              offset: Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (register) ...[
                              TextFormField(
                                controller: _name,
                                enabled: !_busy,
                                autofillHints: const [AutofillHints.name],
                                textInputAction: TextInputAction.next,
                                maxLength: 100,
                                decoration: _loginFieldDecoration(
                                  label: settings.tr(
                                    'الاسم الكامل',
                                    'Full name',
                                  ),
                                  icon: Icons.person_outline_rounded,
                                ),
                                validator: (value) =>
                                    (value ?? '').trim().length < 2
                                    ? settings.tr(
                                        'أدخل الاسم الكامل (حرفان على الأقل)',
                                        'Enter your full name (at least 2 characters)',
                                      )
                                    : null,
                              ),
                              const SizedBox(height: 14),
                            ],
                            TextFormField(
                              controller: _email,
                              enabled: !_busy,
                              keyboardType: TextInputType.emailAddress,
                              textDirection: TextDirection.ltr,
                              autofillHints: const [AutofillHints.email],
                              autocorrect: false,
                              textInputAction: forgot
                                  ? TextInputAction.done
                                  : TextInputAction.next,
                              decoration: _loginFieldDecoration(
                                label: settings.tr(
                                  'البريد الإلكتروني',
                                  'Email address',
                                ),
                                icon: Icons.alternate_email_rounded,
                              ),
                              validator: _validateEmail,
                              onFieldSubmitted: forgot
                                  ? (_) => _submit()
                                  : null,
                            ),
                            if (!forgot) ...[
                              const SizedBox(height: 14),
                              TextFormField(
                                controller: _password,
                                enabled: !_busy,
                                obscureText: !_passwordVisible,
                                autocorrect: false,
                                enableSuggestions: false,
                                autofillHints: [
                                  register
                                      ? AutofillHints.newPassword
                                      : AutofillHints.password,
                                ],
                                textInputAction: register
                                    ? TextInputAction.next
                                    : TextInputAction.done,
                                decoration: _loginFieldDecoration(
                                  label: settings.tr('كلمة المرور', 'Password'),
                                  icon: Icons.lock_outline_rounded,
                                  suffixIcon: IconButton(
                                    tooltip: _passwordVisible
                                        ? settings.tr(
                                            'إخفاء كلمة المرور',
                                            'Hide password',
                                          )
                                        : settings.tr(
                                            'إظهار كلمة المرور',
                                            'Show password',
                                          ),
                                    onPressed: () => setState(
                                      () =>
                                          _passwordVisible = !_passwordVisible,
                                    ),
                                    icon: Icon(
                                      _passwordVisible
                                          ? Icons.visibility_off_rounded
                                          : Icons.visibility_rounded,
                                    ),
                                  ),
                                ),
                                validator: (value) {
                                  if ((value ?? '').isEmpty) {
                                    return settings.tr(
                                      'أدخل كلمة المرور',
                                      'Enter your password',
                                    );
                                  }
                                  if (register && value!.length < 8) {
                                    return settings.tr(
                                      'استخدم 8 أحرف على الأقل',
                                      'Use at least 8 characters',
                                    );
                                  }
                                  if (value!.length > 128) {
                                    return settings.tr(
                                      'الحد الأقصى 128 حرفاً',
                                      'Maximum 128 characters',
                                    );
                                  }
                                  return null;
                                },
                                onFieldSubmitted: register
                                    ? null
                                    : (_) => _submit(),
                              ),
                              if (register) ...[
                                const SizedBox(height: 14),
                                TextFormField(
                                  controller: _confirmPassword,
                                  enabled: !_busy,
                                  obscureText: true,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  decoration: _loginFieldDecoration(
                                    label: settings.tr(
                                      'تأكيد كلمة المرور',
                                      'Confirm password',
                                    ),
                                    icon: Icons.lock_reset_rounded,
                                  ),
                                  validator: (value) => value != _password.text
                                      ? settings.tr(
                                          'كلمتا المرور غير متطابقتين',
                                          'Passwords do not match',
                                        )
                                      : null,
                                  onFieldSubmitted: (_) => _submit(),
                                ),
                              ],
                            ],
                            if (_confirmationNotice || _recoveryNotice) ...[
                              const SizedBox(height: 16),
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF4F8F4),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: const Color(0xFFD7E7D8),
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(
                                      Icons.mark_email_read_outlined,
                                      color: Color(0xFF52745A),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        _recoveryNotice
                                            ? settings.tr(
                                                'إذا كان الحساب مؤهلاً، أُرسلت تعليمات الاستعادة. راجع البريد ومجلد الرسائل غير المرغوب فيها.',
                                                'If the account is eligible, reset instructions have been sent. Check your inbox and spam folder.',
                                              )
                                            : settings.tr(
                                                'إذا كان البريد مؤهلاً، أُرسل رابط التأكيد. راجع البريد والرسائل غير المرغوب فيها ثم سجّل الدخول بعد التأكيد.',
                                                'If the email is eligible, a confirmation link has been sent. Check your inbox and spam folder, then sign in after confirming.',
                                              ),
                                        style: const TextStyle(height: 1.5),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (_error != null) ...[
                              const SizedBox(height: 16),
                              Semantics(
                                liveRegion: true,
                                child: Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFF3F1),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    friendlyError(_error!, settings.isArabic),
                                    style: TextStyle(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.error,
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            if (!register) ...[
                              const SizedBox(height: 2),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _changeMode(
                                          forgot
                                              ? _AuthMode.signIn
                                              : _AuthMode.forgotPassword,
                                        ),
                                  child: Text(
                                    forgot
                                        ? settings.tr(
                                            'العودة لتسجيل الدخول',
                                            'Back to sign in',
                                          )
                                        : settings.tr(
                                            'نسيت كلمة المرور؟',
                                            'Forgot password?',
                                          ),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 56,
                              child: FilledButton(
                                onPressed: _busy ? null : _submit,
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF172632),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                child: _busy
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Text(
                                            register
                                                ? settings.tr(
                                                    'إنشاء الحساب',
                                                    'Create account',
                                                  )
                                                : forgot
                                                ? settings.tr(
                                                    'إرسال رابط الاستعادة',
                                                    'Send reset link',
                                                  )
                                                : settings.tr(
                                                    'تسجيل الدخول',
                                                    'Sign in',
                                                  ),
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Icon(
                                            forgot
                                                ? Icons.mark_email_read_outlined
                                                : Icons.arrow_forward_rounded,
                                            size: 19,
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                            if (!forgot) ...[
                              const SizedBox(height: 8),
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _changeMode(
                                        register
                                            ? _AuthMode.signIn
                                            : _AuthMode.register,
                                      ),
                                child: Text(
                                  register
                                      ? settings.tr(
                                          'لديك حساب؟ تسجيل الدخول',
                                          'Already have an account? Sign in',
                                        )
                                      : settings.tr(
                                          'إنشاء حساب جديد',
                                          'Create an account',
                                        ),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (!register)
                                TextButton.icon(
                                  onPressed: _busy ? null : _resendConfirmation,
                                  icon: const Icon(
                                    Icons.mark_email_unread_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    settings.tr(
                                      'إعادة إرسال رابط تأكيد البريد',
                                      'Resend email confirmation',
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.local_mall_outlined,
                            size: 17,
                            color: Color(0xFF806032),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              settings.tr(
                                'تسوّقك يبدأ بخطوة بسيطة',
                                'A more personal shopping experience starts here',
                              ),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xFF747A7D),
                                fontSize: 12,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StoreBrandBanner extends StatelessWidget {
  const _StoreBrandBanner({required this.isArabic});

  final bool isArabic;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: AlignmentDirectional.topStart,
        end: AlignmentDirectional.bottomEnd,
        colors: [Color(0xFF172632), Color(0xFF2C414D)],
      ),
      borderRadius: BorderRadius.circular(26),
    ),
    child: Stack(
      children: [
        PositionedDirectional(
          end: -52,
          top: -66,
          child: Container(
            width: 160,
            height: 160,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.045),
            ),
          ),
        ),
        PositionedDirectional(
          start: -44,
          bottom: -92,
          child: Container(
            width: 165,
            height: 165,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: const Color(0xFFC3A26C).withValues(alpha: 0.24),
                width: 22,
              ),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFC3A26C).withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      isArabic ? 'أزياء • أسلوب • ترمانيني' : 'FASHION • STYLE',
                      style: const TextStyle(
                        color: Color(0xFFE7D4AF),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    isArabic ? 'متجر ترمانيني' : 'TARMANI STORE',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    isArabic ? 'أناقة تُشبهك' : 'Style that feels like you',
                    style: const TextStyle(
                      color: Color(0xFFD9DEE0),
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              width: 82,
              height: 82,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: const Color(0xFFC3A26C).withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(23),
                border: Border.all(
                  color: const Color(0xFFD6BE94).withValues(alpha: 0.4),
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Image.asset(
                  'assets/brand/store_tarmanini_icon.png',
                  width: 76,
                  height: 76,
                  fit: BoxFit.cover,
                  cacheWidth: 192,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

InputDecoration _loginFieldDecoration({
  required String label,
  required IconData icon,
  Widget? suffixIcon,
}) => InputDecoration(
  labelText: label,
  prefixIcon: Icon(icon, color: const Color(0xFF727B7F)),
  suffixIcon: suffixIcon,
  filled: true,
  fillColor: const Color(0xFFFBFAF7),
  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: Color(0xFFE3E0D8)),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: Color(0xFFE3E0D8)),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: Color(0xFF806032), width: 1.5),
  ),
  errorBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: Color(0xFFB3261E)),
  ),
  focusedErrorBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: Color(0xFFB3261E), width: 1.5),
  ),
);
