# تجهيز وبناء تطبيق EMIS لنظام iOS

هذا الفرع مخصص لإعداد iOS مع إبقاء إعدادات Android وWindows كما هي.

## متطلبات المشروع

- Flutter 3.47.6 (stable).
- macOS مع Xcode حديث وCocoaPods.
- الحد الأدنى المستهدف: iOS 15.5 بسبب اعتماد `google_mlkit_selfie_segmentation 0.12.1`.
- معرف الحزمة الافتراضي الذي ينشئه إعداد iOS: `iq.moedu.emis.emisapp` (مع الحفاظ على اسم حزمة Dart الحالية).

## بناء IPA تجريبي

1. افتح GitHub Actions.
2. اختر **Build EMIS iOS IPA**.
3. اضغط **Run workflow** واختر الفرع `ios-app`.
4. بعد نجاح البناء، نزّل artifact باسم `emis-ios-unsigned-ipa`.

يُنشأ مجلد iOS عند تشغيل سير العمل بواسطة `flutter create` ثم يضبط ملف Info.plist وPodfile وXcode لمتطلبات ML Kit. يحفظ سير العمل ملفات iOS المُولّدة تلقائياً في الفرع `ios-app` قبل متابعة البناء، حتى تصبح متاحة للتعديلات اللاحقة. لا يتم تعديل ملفات Android أو حزمة Dart الحالية.

## ملاحظة التوقيع والتوزيع

البناء الحالي ينتج IPA غير موقّع لاختبار نجاح التوافق والبناء فقط. لا يمكن تثبيته على iPhone أو إرساله إلى TestFlight/App Store قبل توقيعه بشهادة توزيع Apple وملف Provisioning Profile مناسبين، وربط Team ID ومعرف Bundle ID المسجلين في حساب Apple Developer. لا تضع كلمات المرور أو الشهادات داخل ملفات المستودع؛ تُضاف لاحقاً إلى GitHub Actions Secrets عند تجهيز التوقيع.

## خصائص iOS

- أذونات الكاميرا والصور والميكروفون والتعرف على الكلام موضحة في Info.plist.
- خدمة الإملاء تستخدم `speech_to_text` على iOS بدلاً من قناة Android الأصلية.
- يستخدم التطبيق WebKit عبر `webview_flutter` لواجهات الويب، بينما يظل `webview_windows` خاصاً بمنصة Windows.
