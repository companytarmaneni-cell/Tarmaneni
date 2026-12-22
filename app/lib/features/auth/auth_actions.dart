import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../../core/state/cart_controller.dart';
import 'login_page.dart';

Future<bool> requireAuthentication(
  BuildContext context, {
  required String prompt,
}) async {
  final auth = Supabase.instance.client.auth;
  var user = auth.currentUser;
  if (user == null) {
    final signedIn = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => LoginPage(prompt: prompt)),
    );
    if (!context.mounted || signedIn != true) return false;
    user = auth.currentUser;
  }
  if (!context.mounted || user == null) return false;

  try {
    await context.read<CartController>().waitUntilReadyForUser(user.id);
  } catch (error) {
    if (context.mounted) {
      final settings = context.read<AppSettings>();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(friendlyError(error, settings.isArabic))),
      );
    }
    return false;
  }

  return context.mounted && auth.currentUser?.id == user.id;
}
