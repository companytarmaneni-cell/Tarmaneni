# بناء APK Release لـARM32 وARM64 عبر GitHub Actions

يعمل `.github/workflows/build-android-apks.yml` على Linux x86_64 لدى GitHub، ويبني **Release فقط** وينتج ملفين منفصلين: ARM 32-bit (`armeabi-v7a`) وARM 64-bit (`arm64-v8a`). لا يبني Debug ولا ينفذ ترحيلات Supabase. تُرفع APKات غير موقعة كـArtifacts لمدة 30 يوماً، لأن المفتاح الجديد لا يُرسل إلى GitHub.

## تشغيل البناء وتنزيل الملفات الأولية

1. ادفع مصدر الإصدار إلى `main` أو `master`، أو شغّل **Build Android Release APKs (32-bit and 64-bit)** يدوياً من تبويب **Actions**.
2. تحقق من نجاح خطوات البناء واكتشاف ABI لكل ملف.
3. نزّل `Store-Tarmanini-1.2.9-ARM32-Release-Unsigned` و`Store-Tarmanini-1.2.9-ARM64-Release-Unsigned` من **Artifacts**. هذه ليست ملفات تثبيت نهائية إلى أن تُوقّع.

## إنشاء المفتاح الجديد وتوقيع APK

احتفظ بملف keystore الجديد وكلمات مروره في مخزن آمن خارج المستودع. بعد تنزيل الملفين، استخدم أدوات Android SDK على Linux أو Windows أو macOS:

```bash
zipalign -p -f 4 Store_Tarmanini_1.2.9_32bit_Release_UNSIGNED.apk Store_Tarmanini_1.2.9_32bit_aligned.apk
zipalign -p -f 4 Store_Tarmanini_1.2.9_64bit_Release_UNSIGNED.apk Store_Tarmanini_1.2.9_64bit_aligned.apk

apksigner sign --ks /path/to/new-release-key.jks --ks-key-alias tarmanini-release-1-2-9 --out Store_Tarmanini_1.2.9_32bit_Release.apk Store_Tarmanini_1.2.9_32bit_aligned.apk
apksigner sign --ks /path/to/new-release-key.jks --ks-key-alias tarmanini-release-1-2-9 --out Store_Tarmanini_1.2.9_64bit_Release.apk Store_Tarmanini_1.2.9_64bit_aligned.apk

apksigner verify --verbose Store_Tarmanini_1.2.9_32bit_Release.apk
apksigner verify --verbose Store_Tarmanini_1.2.9_64bit_Release.apk
sha256sum Store_Tarmanini_1.2.9_*_Release.apk
```

عند مطالبة `apksigner` بكلمات المرور، أدخلها محلياً ولا تضعها في سطر الأوامر أو المستودع. تحقق من المفتاح والشهادة، ثم اختبر كل APK على جهاز مناسب قبل التوزيع.

## تنبيه المفتاح الجديد

التوقيع بالمفتاح الجديد ينتج شهادة مختلفة عن APKات موقعة بمفتاح سابق. قد يرفض Android تثبيت النسخة الجديدة كتحديث فوق التطبيق القديم؛ وقد يلزم حذف النسخة السابقة، مما قد يمسح بياناتها المحلية. بيانات الطلبات في Supabase لا تتأثر. احتفظ بنسخة احتياطية مشفرة من keystore وكلمات مروره؛ فقدانه يمنع تحديث هذا المسار مستقبلاً.

هذا المسار يبني لمعمارية ARM32 وARM64 فقط؛ لا يشمل x86 أو x86_64. يحتاج إصدار Flutter 3.38.9 وJava 17 على عامل البناء. لا ترفع ملفات keystore أو `key.properties` إلى Git.
