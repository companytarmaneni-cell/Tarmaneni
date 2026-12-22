import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Return only curated user-facing text. Never echo SQL, identifiers or details.
String friendlyError(Object error, bool isArabic) {
  if (error is TimeoutException) {
    return isArabic
        ? 'انتهت مهلة الاتصال. تحقق من الإنترنت وحاول مجدداً.'
        : 'The connection timed out. Check your internet and try again.';
  }

  String? message;
  String? code;
  if (error is PostgrestException) {
    message = error.message;
    code = error.code;
  } else if (error is AuthException) {
    message = error.message;
    code = error.code;
    if (error.statusCode == '429') code = 'too_many_requests';
  } else if (error is StorageException) {
    message = error.message;
    code = error.statusCode;
  } else if (error is StateError) {
    message = error.message;
  } else if (error is ArgumentError) {
    final value = error.message;
    if (value is String) message = value;
  } else if (error is FormatException) {
    message = error.message;
  }

  final messageKey = message?.trim().toLowerCase();
  final codeKey = code?.trim().toLowerCase();
  final key =
      _aliases[codeKey] ?? _aliases[messageKey] ?? messageKey ?? codeKey;
  final translated = _messages[key] ?? _messages[codeKey];
  if (translated != null) return isArabic ? translated.$1 : translated.$2;
  return isArabic
      ? 'تعذر إتمام العملية. يرجى المحاولة مجدداً.'
      : 'Unable to complete the operation. Please try again.';
}

const _aliases = <String, String>{
  'auth_required': 'authentication_required',
  'not_authenticated': 'authentication_required',
  'email_not_confirmed': 'account_unverified',
  'email_not_verified': 'account_unverified',
  'email not confirmed': 'account_unverified',
  'invalid_credentials': 'invalid_login',
  'invalid login credentials': 'invalid_login',
  'user_already_exists': 'account_exists',
  'email_exists': 'account_exists',
  'user already registered': 'account_exists',
  'weak_password': 'weak_password',
  'over_request_rate_limit': 'too_many_requests',
  'over_email_send_rate_limit': 'too_many_requests',
  'email rate limit exceeded': 'too_many_requests',
  'otp_expired': 'link_expired',
  'bad_jwt': 'link_expired',
  'session_not_found': 'link_expired',
  'same_password': 'same_password',
  'new password should be different from the old password.': 'same_password',
  'request_conflict': 'request_conflict',
  'idempotency_conflict': 'request_conflict',
  'invalid_status': 'invalid_transition',
  'invalid_status_transition': 'invalid_transition',
  'variant_product_mismatch': 'variant_unavailable',
  'invalid_input': 'invalid_input',
  'invalid_customer_details': 'invalid_input',
  'invalid_request_id': 'invalid_input',
  'invalid_pagination': 'invalid_input',
  'invalid_amount': 'invalid_input',
  'invalid_price': 'invalid_input',
  'invalid_stock': 'invalid_input',
  'invalid_image_path': 'invalid_input',
  'invalid_image_paths': 'invalid_input',
  'invalid_images': 'invalid_input',
  'duplicate_variants': 'invalid_input',
  'invalid_variants': 'invalid_input',
  'invalid_variant': 'variant_unavailable',
  'category_unavailable': 'category_unavailable',
  'product_has_unsettled_orders': 'unsettled_orders',
  'product_has_open_orders': 'unsettled_orders',
  'demo_products_have_unsettled_orders': 'unsettled_orders',
  'demo_product_unavailable': 'product_unavailable',
  'demo_categories_unavailable': 'category_unavailable',
  'unsettled_orders': 'unsettled_orders',
  'orders_unsettled': 'unsettled_orders',
  '42501': 'forbidden',
  '23505': 'already_exists',
  '23503': 'related_record_unavailable',
  '23514': 'invalid_input',
  '22p02': 'invalid_input',
  'pgrst116': 'record_not_found',
  '403': 'forbidden',
  '404': 'record_not_found',
  '429': 'too_many_requests',
};

const _messages = <String, (String, String)>{
  'authentication_required': (
    'يرجى تسجيل الدخول أولاً.',
    'Please sign in first.',
  ),
  'account_unverified': (
    'يرجى تأكيد حسابك قبل إتمام الطلب.',
    'Please verify your account before placing an order.',
  ),
  'invalid_login': (
    'البريد الإلكتروني أو كلمة المرور غير صحيحة.',
    'The email or password is incorrect.',
  ),
  'account_exists': (
    'يوجد حساب بهذا البريد الإلكتروني بالفعل.',
    'An account with this email already exists.',
  ),
  'weak_password': (
    'يرجى اختيار كلمة مرور أقوى.',
    'Please choose a stronger password.',
  ),
  'same_password': (
    'يجب أن تختلف كلمة المرور الجديدة عن القديمة.',
    'The new password must differ from the old password.',
  ),
  'too_many_requests': (
    'محاولات كثيرة. يرجى الانتظار قليلاً ثم المحاولة مجدداً.',
    'Too many attempts. Please wait a moment and try again.',
  ),
  'link_expired': (
    'انتهت صلاحية الرابط أو الجلسة. يرجى طلب رابط جديد أو تسجيل الدخول.',
    'The link or session expired. Request a new link or sign in again.',
  ),
  'forbidden': (
    'ليس لديك صلاحية لتنفيذ هذه العملية.',
    'You do not have permission to perform this operation.',
  ),
  'insufficient_stock': (
    'الكمية المطلوبة غير متوفرة. يرجى تحديث السلة.',
    'The requested quantity is unavailable. Please update your cart.',
  ),
  'product_unavailable': (
    'هذا المنتج غير متوفر حالياً. يرجى تحديث السلة.',
    'This product is currently unavailable. Please update your cart.',
  ),
  'variant_unavailable': (
    'خيار المنتج المحدد غير متوفر. يرجى اختيار خيار آخر.',
    'The selected product option is unavailable. Please choose another.',
  ),
  'variant_required': (
    'يرجى اختيار المقاس أو اللون قبل إضافة المنتج.',
    'Please select a size or color before adding this product.',
  ),
  'invalid_quantity': (
    'يرجى إدخال كمية صحيحة ضمن الحد المسموح والمخزون المتاح.',
    'Please enter a valid quantity within the limit and available stock.',
  ),
  'invalid_items': (
    'السلة غير صالحة لإتمام الطلب. يرجى مراجعة المنتجات والكميات.',
    'The cart cannot be ordered. Please review the items and quantities.',
  ),
  'duplicate_items': (
    'يوجد منتج مكرر في الطلب. يرجى تحديث السلة.',
    'The order contains a duplicate item. Please update your cart.',
  ),
  'invalid_input': (
    'يرجى مراجعة البيانات المدخلة والمحاولة مجدداً.',
    'Please check the entered information and try again.',
  ),
  'request_conflict': (
    'تغيرت بيانات الطلب السابق. يرجى تحديث الطلب والمحاولة مجدداً.',
    'The previous order request has changed. Please refresh and try again.',
  ),
  'orders_closed': (
    'المتجر لا يستقبل طلبات حالياً. يرجى المحاولة لاحقاً.',
    'The store is not accepting orders right now. Please try later.',
  ),
  'order_not_found': (
    'الطلب غير موجود أو غير متاح.',
    'The order was not found or is unavailable.',
  ),
  'invalid_transition': (
    'لا يمكن تغيير حالة هذا الطلب أو إلغاؤه في مرحلته الحالية.',
    'This order cannot be changed or cancelled in its current state.',
  ),
  'unsettled_orders': (
    'لا يمكن حذف منتج مرتبط بطلبات غير مكتملة. يمكنك إيقاف عرضه بدلاً من ذلك.',
    'A product with unsettled orders cannot be deleted. You can archive it instead.',
  ),
  'stock_reference_missing': (
    'تعذر تحديث المخزون لهذا الطلب. يرجى التواصل مع إدارة المتجر.',
    'Inventory could not be updated for this order. Please contact the store.',
  ),
  'order_total_out_of_range': (
    'قيمة الطلب تتجاوز الحد المسموح. يرجى تقليل الكميات.',
    'The order total exceeds the allowed limit. Please reduce the quantities.',
  ),
  'category_unavailable': (
    'الفئة المحددة غير متوفرة. يرجى اختيار فئة أخرى.',
    'The selected category is unavailable. Please choose another.',
  ),
  'already_exists': (
    'هذه البيانات موجودة بالفعل. يرجى مراجعتها.',
    'This information already exists. Please review it.',
  ),
  'related_record_unavailable': (
    'بعض البيانات المرتبطة لم تعد متوفرة. يرجى تحديث الصفحة.',
    'Some related information is no longer available. Please refresh.',
  ),
  'record_not_found': (
    'البيانات المطلوبة غير موجودة أو غير متاحة.',
    'The requested information was not found or is unavailable.',
  ),
  'cart_item_not_found': (
    'لم يعد المنتج موجوداً في السلة. يرجى تحديثها.',
    'This item is no longer in your cart. Please refresh it.',
  ),
  'cart_loading': (
    'جارٍ تحميل سلتك. يرجى الانتظار قليلاً.',
    'Your cart is loading. Please wait a moment.',
  ),
  'persistence_failed': (
    'تعذر حفظ التغييرات على هذا الجهاز. يرجى المحاولة مجدداً.',
    'Changes could not be saved on this device. Please try again.',
  ),
};
