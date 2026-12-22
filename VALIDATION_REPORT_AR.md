# تقرير التحقق — SYP والتوصيل بالاتفاق الهاتفي

تاريخ التحقق النهائي: 22 ديسمبر 2026. شملت الفحوص تطبيق Flutter وقاعدة Supabase الحية وبناء Android Release.

## تطبيق Flutter وقاعدة Supabase

بيئة فحوص Flutter: Flutter 3.38.9 وDart 3.10.8.

| الفحص | النتيجة |
|---|---|
| `dart format --output=none --set-exit-if-changed lib test` | نجح؛ لا ملفات تحتاج تنسيقاً |
| `flutter analyze --fatal-infos` | نجح دون ملاحظات |
| `flutter test` | نجح: 100 اختبار |
| `python3 supabase/tests/run_syp_only.py` | نجح: 22 تحققاً للإعداد الجديد و22 للترقية |
| `python3 supabase/tests/run_private_product_costs.py` | نجح |
| `python3 supabase/tests/run_admin_sales_reports.py` | نجح: 62 تحققاً لكل من الإعداد والترقية |

طُبّق على Supabase الحي الترحيلان بالترتيب: `202612200001_syp_only_pricing` ثم `202612210001_delivery_by_phone`. بقيت بصمة الطلبات التاريخية مطابقة قبل الترحيل وبعده: 4 طلبات و4 عناصر طلب، مجموع إجمالي تاريخي 172,918؛ لا تحويل ولا تعديل للمبالغ أو اللقطات. الكتالوج الحي فارغ. أزيلت جداول الصرف وإعداد أجرة التوصيل؛ الطلبات الجديدة تقبل SYP، تسجل `delivery_fee=0`، وتجعل `total=subtotal`.

## APK Release — ARM 32-bit وARM 64-bit

بُنيت نسختا Release على GitHub-hosted Linux x86_64 باستخدام Flutter 3.38.9 وJava 17 في تشغيل Actions رقم `51027045888`. لم تُبنَ أي نسخة Debug. نُزّلت ملفات البناء غير الموقّعة ثم حُوذيت ووقّعت محلياً بالمفتاح الجديد المحفوظ خارج المشروع.

| الملف | ABI | package | versionName | versionCode | minSdk | SHA-256 |
|---|---|---|---|---:|---:|---|
| `Store_Tarmanini_1.2.9_32bit_Release.apk` | `armeabi-v7a` | `com.lvctarmani.lvc_tarmani` | `1.2.9` | `1013` | `24` | `92f1e86697a3955fa0f68bb9e7a2a40dcb95e804675af81fae55194776faf307` |
| `Store_Tarmanini_1.2.9_64bit_Release.apk` | `arm64-v8a` | `com.lvctarmani.lvc_tarmani` | `1.2.9` | `2013` | `24` | `771b624b4fe64d0a6002e804ef77ac421bbb76ad1687a45b7508e52fe17cbc1d` |

اجتاز الملفان `apksigner verify`، وطابقت بصمة شهادة كل منهما بصمة المفتاح الجديد. كما تحقق وجود مكتبة التطبيق الخاصة بكل ABI وبيانات الحزمة والإصدار. بصمات SHA-256 متاحة في `Store_Tarmanini_1.2.9_Release_SHA256SUMS.txt`.

لم يُختبر التثبيت على جهاز Android فعلي. المفتاح جديد وشهادته تختلف عن المفتاح السابق؛ قد يتطلب التثبيت فوق نسخة سابقة إلغاء تثبيت التطبيق القديم أولاً، وقد يؤدي ذلك إلى فقدان بياناته المحلية. بيانات الطلبات على Supabase لا تتأثر. احتفظ بملف keystore وبيانات اعتماده في نسخة احتياطية آمنة؛ لا ترفعها إلى Git أو تضمّنها في ZIP المصدر.
