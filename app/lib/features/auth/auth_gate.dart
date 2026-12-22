import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../../core/state/cart_controller.dart';
import '../home/home_page.dart';
import 'language_action.dart';
import 'update_password_page.dart';

/// Owns the subscription for the lifetime of the root authentication boundary.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  StreamSubscription<AuthState>? _subscription;
  Future<void> _cartWork = Future<void>.value();
  String? _identity;
  Object? _loadError;
  bool _ready = false;
  bool _everReady = false;
  bool _recovering = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    final auth = Supabase.instance.client.auth;
    _subscription = auth.onAuthStateChange.listen(
      (state) => _acceptIdentity(
        state.session?.user.id,
        recovery: state.event == AuthChangeEvent.passwordRecovery,
      ),
      onError: (Object error, StackTrace stack) => _notifyAuthError(error),
    );
    _acceptIdentity(auth.currentUser?.id, force: true);
  }

  void _acceptIdentity(
    String? uid, {
    bool recovery = false,
    bool force = false,
  }) {
    if (!mounted) return;
    final changed = uid != _identity;
    if (recovery || (changed && _identity != null)) _resetRootNavigator();
    if (!changed && !force && _ready) {
      if (recovery) setState(() => _recovering = true);
      return;
    }
    final revision = ++_revision;
    final cart = context.read<CartController>();
    setState(() {
      _identity = uid;
      _ready = false;
      _loadError = null;
      if (changed || uid == null) _recovering = false;
      if (recovery && uid != null) _recovering = true;
    });
    // Serialize identity loads: an older preference read must not overwrite the
    // cart belonging to a later account. Never render Home until the latest load.
    _cartWork = _cartWork.then((_) async {
      if (!mounted || revision != _revision) return;
      try {
        await cart.loadForUser(uid);
        if (!mounted || revision != _revision) return;
        setState(() {
          _ready = true;
          _everReady = true;
        });
      } catch (error) {
        if (!mounted || revision != _revision) return;
        setState(() => _loadError = error);
      }
    });
  }

  void _resetRootNavigator() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.maybeOf(context)?.popUntil((route) => route.isFirst);
    });
  }

  void _notifyAuthError(Object error) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final settings = context.read<AppSettings>();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(friendlyError(error, settings.isArabic))),
      );
    });
  }

  @override
  void dispose() {
    ++_revision;
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(actions: const [LanguageAction()]),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(friendlyError(_loadError!, settings.isArabic)),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => _acceptIdentity(_identity, force: true),
                  child: Text(settings.tr('إعادة المحاولة', 'Retry')),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (!_ready && !_everReady) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                settings.tr('جارٍ تجهيز حسابك...', 'Preparing your account…'),
              ),
            ],
          ),
        ),
      );
    }
    if (_recovering) {
      return UpdatePasswordPage(
        onFinished: () {
          if (!mounted) return;
          _resetRootNavigator();
          setState(() => _recovering = false);
        },
      );
    }
    return HomePage(userId: _identity);
  }
}
