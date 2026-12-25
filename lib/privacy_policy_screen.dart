import 'emis_page_design.dart';
import 'package:flutter/material.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  static const Color _accent = Color(0xFF6D5CE8);

  Widget _section(BuildContext context, {
    required String title,
    required String body,
    required bool isArabic,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: EmisDesign.panelDecoration(Theme.of(context).brightness == Brightness.dark),
      child: Column(
        crossAxisAlignment:
            isArabic ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(
            title,
            textAlign: isArabic ? TextAlign.right : TextAlign.left,
            style: TextStyle(fontFamily: 'Cairo', 
              fontSize: 17,
              fontWeight: FontWeight.w900,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(height: 7),
          SelectableText(
            body,
            textAlign: isArabic ? TextAlign.right : TextAlign.left,
            textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14, height: 1.65, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? Colors.white : const Color(0xFF172033);
    return EmisPageScaffold(
      appBar: EmisPageAppBar(icon: Icons.privacy_tip_outlined, 
        title: const Text('سياسة الخصوصية | Privacy Policy'),
        centerTitle: true,
        backgroundColor: _accent,
        foregroundColor: Colors.white,
      ),
      body: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'سياسة الخصوصية',
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Cairo', 
                color: foreground,
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'مساعد EMIS — آخر تحديث: 18 كانون الأول 2026',
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, fontSize: 12),
            ),
            const SizedBox(height: 20),
            _section(context,
              isArabic: true,
              title: '1. نطاق التطبيق وطبيعته',
              body:
                  'مساعد EMIS تطبيق مساعد مستقل وغير رسمي يتيح للمستخدمين المخوّلين الوصول إلى وظائف نظام EMIS. لا يمثل وزارة التربية العراقية أو أي جهة حكومية ولا يصدر هويات أو يتحقق رسمياً من أصالتها. المصدر الحكومي للنظام هو https://emis.moedu.gov.iq. تتطلب العمليات الحقيقية حساباً وصلاحيات صالحة وتفويضاً مناسباً من الجهة المسؤولة. وضع الضيف بيئة تجريبية منفصلة لا تتطلب حساب EMIS.',
            ),
            _section(context,
              isArabic: true,
              title: '2. البيانات التي يتعامل معها التطبيق',
              body:
                  'بحسب الوظيفة المستخدمة، قد يتعامل التطبيق مع بيانات الحساب والمصادقة وجلسة الدخول ومعرّف المدرسة؛ أسماء الطلاب وأولياء الأمور والمعلمين والموظفين، وأرقام الهوية الوطنية ومعرّفات السجلات، وتواريخ الميلاد والجنس والعناوين وبيانات الاتصال وبيانات تعليمية ووظيفية وإدارية؛ صور الأشخاص؛ درجات الطلاب؛ سجلات الحضور والغياب والإجازات وتواريخها وأسبابها والوثائق التي يختار المستخدم إرفاقها. وقد تتضمن أسباب الإجازات أو وثائقها معلومات صحية أو شخصية حساسة. يتعامل التطبيق أيضاً مع الإعدادات المحلية وتفضيلات الواجهة. لا تدخل بيانات لا تملك صلاحية التعامل معها.',
            ),
            _section(context,
              isArabic: true,
              title: '3. كيفية استخدام البيانات ومشاركتها',
              body:
                  'تُستخدم البيانات لتعبئة الاستمارات وإدارة السجلات الدراسية والإدارية والحضور والإجازات وتنفيذ العمليات التي يطلبها المستخدم. يتصل التطبيق بنظام EMIS على النطاق emis.moedu.gov.iq عبر HTTPS، باستخدام بيانات المصادقة الخاصة بالجلسة وبحسب صلاحيات الحساب. عند الحفظ أو الإرسال الصريح، تُرسل الحقول والصور ووثائق الإجازات المختارة إلى واجهات EMIS المعنية. لا يوفّر التطبيق خادماً مستقلاً لتجميع سجلات EMIS. تخضع البيانات بعد وصولها إلى EMIS لسياسات الجهة المالكة ومزودي خدماتها. وقد تنتقل البيانات إلى مزود التعرف الصوتي أو إلى تطبيقات المشاركة التي يختارها المستخدم، وفق ما توضحه هذه السياسة.',
            ),
            _section(context,
              isArabic: true,
              title: '4. تسجيل الدخول ورموز المصادقة',
              body:
                  'يعرض التطبيق موقع EMIS داخل WebView، ويقرأ بيانات المصادقة اللازمة من تخزين الموقع داخل جلسة WebView لتمريرها إلى مكونات التطبيق التي تنفذ طلبات EMIS. تُستخدم هذه البيانات لتوثيق الطلبات فقط. لا تشارك جهازك أو جلسة الدخول، وسجّل الخروج عند الانتهاء. لا ترسل رموز المصادقة أو كلمات المرور إلى فريق الدعم أو أي شخص آخر.',
            ),
            _section(context,
              isArabic: true,
              title: '5. الميكروفون والتعرف الصوتي',
              body:
                  'قبل أول استخدام للميكروفون يعرض التطبيق إفصاحاً واضحاً يشرح الغرض من التسجيل والجهة المحتمل معالجتها للصوت، ولا يطلب إذن النظام ولا يبدأ الاستماع إذا رفض المستخدم. يطلب التطبيق إذن الميكروفون عند استخدام الإدخال الصوتي. يُرسل الصوت إلى خدمة التعرف الصوتي المتاحة على الجهاز. في Android يستخدم التطبيق SpeechRecognizer ومزود التعرف المحدد على الجهاز (وقد يكون Google)، وفي Windows يستخدم التعرف الصوتي عبر Google Chrome. قد تتم معالجة الصوت بواسطة مزود نظام التشغيل أو خدمة التعرف التابعة له وفق إعداداتها وسياساتها؛ ولا يضمن التطبيق أن المعالجة الصوتية تتم محلياً أو دون اتصال. لا يبدأ الاستماع إلا عند تشغيل ميزة الصوت، ويمكن إيقافه من واجهة التطبيق أو سحب إذن الميكروفون من إعدادات الجهاز.',
            ),
            _section(context,
              isArabic: true,
              title: '6. الذكاء الاصطناعي المحلي',
              body:
                  'لا يتضمن الإصدار الحالي نموذجاً محلياً بصيغة GGUF أو ميزة استدلال لغوي محلية. تقتصر الوظائف الصوتية الحالية على تحويل الكلام إلى نص عبر خدمة التعرف الصوتي الموضحة أعلاه، ثم استخدام النص الناتج في حقول التطبيق.',
            ),
            _section(context,
              isArabic: true,
              title: '7. التخزين والاحتفاظ',
              body:
                  'يخزن التطبيق محلياً إعدادات المستخدم وتفضيلاته والقيم الافتراضية، كما قد يخزن قوائم خيارات مسترجعة من EMIS، وبيانات مساعدة للعرض مثل ربط معرّفات الطلاب بروابط صورهم. وفي ميزة تصوير الطلاب على دفعات، قد يحفظ التطبيق معرّفات الطلاب وحالة تقدم الجلسة (مثل الصف والمرحلة وقوائم من تم تصويرهم أو تخطيهم ومؤشر الطالب الحالي ووقت التحديث) لاستئناف العمل لاحقاً. تُحفظ بعض هذه البيانات في SharedPreferences أو ملفات مساحة التطبيق، ويحتفظ WebView ببيانات جلسة موقع EMIS. وقد ينشئ التطبيق أثناء معالجة الصور ملفات صور مشتقة أو ملفات تجهيز مؤقتة، كما قد ينشئ تقارير Excel تتضمن بيانات طلاب في مساحة الملفات المؤقتة عند تصديرها أو مشاركتها. لا يحدد التطبيق مدة احتفاظ ثابتة لهذه الملفات المؤقتة ولا يضمن حذف كل ملف مشتق أو تقرير تلقائياً فور انتهاء الاستخدام. عُطّل النسخ الاحتياطي التلقائي لبيانات التطبيق على Android لتقليل احتمال انتقال بيانات الجلسة والبيانات المحلية إلى نسخ احتياطية للنظام. قد تبقى البيانات المحلية إلى أن تُمسح بيانات التطبيق أو يُحذف التطبيق، وقد يحذف النظام بعض الملفات المؤقتة وفق إدارته لمساحة التخزين. وقد تحتفظ خوادم EMIS بسجلاتها وفق سياساتها الخاصة. لا يتضمن التطبيق حالياً آلية مستقلة لطلب حذف بيانات من خوادم EMIS.',
            ),
            _section(context,
              isArabic: true,
              title: '8. الصور والملفات والمشاركة',
              body:
                  'قبل أول استخدام للكاميرا يعرض التطبيق إفصاحاً عن الغرض من استخدامها. في ميزة استيراد البطاقة الوطنية على Android، يختار المستخدم قراءة الهوية ويوافق على الإفصاح قبل القراءة. تُستخدم الكاميرا لمسح منطقة القراءة الآلية MRZ وتُعالج بيانات المسح محلياً، ثم تُقرأ البيانات المتاحة من الشريحة عبر NFC بعد مصادقة الوصول. تُعبأ الحقول والصورة تلقائياً في الاستمارة المحلية للطالب أو المعلم أو الموظف، ويمكن مراجعتها وتصحيحها قبل الحفظ. عند قراءة هوية الأب تُنقل الحقول المخصصة لها فقط. لا يُرسل محتوى الشريحة الخام أو مفاتيح المصادقة إلى EMIS، ولا تُقرأ البصمات. لا تعني القراءة إثبات أصالة الوثيقة. يمكنك رفض القراءة والإدخال يدوياً. عند الحفظ الصريح في الحساب الحقيقي تُرسل حقول الاستمارة والصورة المختارة إلى EMIS. لا تقرأ إلا بطاقة مصرحاً لك بالتعامل معها، ولا تكشف أرقام الهوية علناً. في وضع الضيف توجد محاكاة معلنة ببيانات وصورة افتراضيتين دون كاميرا أو بطاقة، وقراءة فعلية اختيارية بعد الإفصاح على الأجهزة المدعومة. تُحفظ سجلات الضيف وصورها محلياً عند الحفظ ولا تُرسل إلى EMIS؛ وقد تبقى حتى مسح بيانات التطبيق أو إزالته. استخدم المحاكاة للمراجعة بدلاً من بيانات أشخاص حقيقيين. يمكن أيضاً اختيار صور وملفات حسب الوظيفة، وإرفاق وثيقة PDF أو صورة لدعم الإجازة وإرسالها إلى EMIS عند حفظها صراحة. قد تتضمن الوثائق معلومات صحية؛ لا ترفق إلا ما يلزم وبموجب التفويض. قد تُنشأ ملفات مؤقتة وتقارير Excel ونسخ صور مشتقة، ولا يضمن التطبيق حذفها فور انتهاء العملية. عند مشاركة الملفات تنتقل إلى الوجهة المختارة وتخضع لسياساتها. احمِ الملفات واحذف النسخ غير اللازمة.',
            ),
            _section(context,
              isArabic: true,
              title: '9. الأمان ومسؤولية المستخدم',
              body:
                  'يستخدم التطبيق HTTPS عند الاتصال بنطاق EMIS المعروف، لكن لا يمكن ضمان أمن أي جهاز أو شبكة أو خدمة خارجية بصورة مطلقة. حافظ على تحديث جهازك، واستخدم كلمة مرور قوية، ولا تمنح الآخرين الوصول إلى جلسة EMIS. استخدم التطبيق فقط وفق التفويض والسياسات المعمول بها، ولا تصدّر أو تشارك بيانات الطلاب والموظفين إلا عند وجود مسوغ وصلاحية.',
            ),
            _section(context,
              isArabic: true,
              title: '10. الأطفال والبيانات التعليمية',
              body:
                  'التطبيق موجّه إلى الموظفين والمعلمين والإداريين المخوّلين، وليس موجهاً للأطفال. قد يتعامل المستخدمون المخوّلون مع بيانات قاصرين ضمن سجلات EMIS؛ ويجب التعامل معها بسرية تامة ووفق القوانين والتعليمات وسياسات الجهة المالكة للنظام.',
            ),
            _section(context,
              isArabic: true,
              title: '11. خدمات وروابط الجهات الأخرى',
              body:
                  'قد يتصل التطبيق بنظام EMIS ومزود التعرف الصوتي الذي يحدده الجهاز، كما قد يفتح روابط أو يشارك ملفات عبر تطبيقات خارجية. تخضع هذه الخدمات لسياسات الخصوصية وشروط الجهات المشغّلة لها، ولا يتحكم مطوّر التطبيق في ممارساتها.',
            ),
            _section(context,
              isArabic: true,
              title: '12. التغييرات والتواصل',
              body:
                  'قد تُحدّث هذه السياسة عند تغيير وظائف التطبيق أو طريقة معالجة البيانات. يجب نشر النسخة الأحدث قبل توزيع إصدار يتضمن تغييرات مؤثرة. للاستفسارات المتعلقة بالتطبيق، تواصل مع مطوّر التطبيق: alijasiim@gmail.com. أما طلبات الوصول إلى بيانات EMIS أو تصحيحها أو حذفها فتُوجّه إلى الجهة المسؤولة عن نظام EMIS وفق إجراءاتها.',
            ),
            _section(context,
              isArabic: true,
              title: '13. حذف البيانات المحلية وطلبات الحذف',
              body:
                  'لا ينشئ التطبيق حساب EMIS ولا يملك صلاحية حذف حساب المستخدم أو سجلات EMIS من خوادم الجهة المالكة. لحذف البيانات المحلية المخزنة على جهاز Android، استخدم إعدادات النظام ← التطبيقات ← مساعد EMIS ← التخزين ← مسح البيانات، أو أزل التطبيق. يؤدي ذلك إلى إزالة بيانات التطبيق المحلية وجلسة WebView على الجهاز؛ وقد تحتاج إلى تسجيل الدخول مجدداً. لا يؤدي ذلك إلى حذف السجلات الموجودة على خوادم EMIS. لطلب الوصول إلى سجلات EMIS أو تصحيحها أو حذفها، تواصل مع الجهة المالكة للنظام وفق إجراءاتها الرسمية. للاستفسار عن بيانات التطبيق المحلية: alijasiim@gmail.com.',
            ),
            const Divider(height: 36),
            Text(
              'English version — updated 18 December 2026',
              textAlign: TextAlign.left,
              style: TextStyle(fontFamily: 'Cairo', 
                color: foreground,
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 16),
            _section(context,
              isArabic: false,
              title: '1. Scope and app status',
              body:
                  'EMIS Assistant is an independent, unofficial companion app for authorized users of EMIS. It does not represent the Iraqi Ministry of Education or any government authority, issue identity documents, or officially verify their authenticity. The government source is https://emis.moedu.gov.iq. Live operations require a valid EMIS account, appropriate permissions and authorization from the responsible authority. Guest mode is a separate demonstration environment that does not require an EMIS account.',
            ),
            _section(context,
              isArabic: false,
              title: '2. Data handled',
              body:
                  'Depending on the feature, the app may handle account, authentication and session information and school identifiers; names of students, parents, teachers and employees, national identification numbers and record identifiers, dates of birth, sex, addresses, contact details, educational, employment and administrative information; portraits; grades; attendance and absence records; leave dates, reasons and documents selected for attachment. Leave reasons or supporting documents may contain health or other sensitive personal information. The app also handles local settings and preferences. Only process data you are authorized to handle.',
            ),
            _section(context,
              isArabic: false,
              title: '3. How data is used and shared',
              body:
                  'Data is used to populate forms, manage academic and administrative records, attendance and leave, and carry out user-requested operations. The app communicates with EMIS at emis.moedu.gov.iq over HTTPS using session credentials and account permissions. When users explicitly save or submit, the relevant form fields, selected portraits and leave documents are transmitted to EMIS endpoints. The app does not operate a separate server to aggregate EMIS records. Data received by EMIS is subject to the system owner’s and its service providers’ policies. Data may also reach the speech-recognition provider or user-selected sharing destinations as described in this policy.',
            ),
            _section(context,
              isArabic: false,
              title: '4. Sign-in and authentication tokens',
              body:
                  'The app displays the EMIS website in an embedded WebView and reads the authentication information needed from that website session storage so app components can make EMIS requests. These credentials are used to authenticate requests. Keep your device and session secure, and sign out when finished. Never share authentication tokens or passwords.',
            ),
            _section(context,
              isArabic: false,
              title: '5. Microphone and speech recognition',
              body:
                  'Before the first microphone use, the app displays a clear disclosure describing why audio is used and that it may be processed by the device speech-recognition provider. If the user declines, the app does not request microphone permission or start listening. When voice input is activated, Android requests microphone permission and uses SpeechRecognizer with the device-selected recognition provider (which may be Google); Windows uses speech recognition through Google Chrome and its own browser/operating-system permission controls. Audio may be processed by the provider under its terms and settings. The app does not guarantee fully on-device or offline speech recognition. Listening starts only after the user activates voice input and can be stopped in the app or by revoking microphone permission.',
            ),
            _section(context,
              isArabic: false,
              title: '6. On-device AI',
              body:
                  'The current version does not include a local GGUF model or on-device language-model inference. Its voice features use the speech-recognition service described above to transcribe speech into text for app fields.',
            ),
            _section(context,
              isArabic: false,
              title: '7. Local storage and retention',
              body:
                  'The app stores user settings, preferences and default values locally. It may also cache option lists retrieved from EMIS and display-support data such as mappings between student identifiers and photo URLs. The batch student-photo feature may persist student identifiers and session progress (including stage/class, photographed or skipped student lists, the current index and an update timestamp) so work can be resumed. Some of this information is stored in SharedPreferences or the app file area, while the embedded WebView retains EMIS website session data. Image processing may create derived images or prepared temporary image files. Exporting or sharing may create Excel reports containing student information in temporary app storage. The app does not define a fixed retention period for these temporary files and does not guarantee that every derived image or report is automatically deleted immediately after use. Automatic Android app-data backup is disabled to reduce the risk of local data being copied into system backups. Local data may remain until app data is cleared or the app is uninstalled; the operating system may remove some temporary files as part of its storage management. EMIS servers may retain their own records under their policies. The app currently has no separate mechanism to request deletion of records from EMIS servers.',
            ),
            _section(context,
              isArabic: false,
              title: '8. Photos, files and sharing',
              body:
                  'Before the first camera use, the app displays a disclosure about its purpose. For national ID import on Android, the user chooses identity reading and accepts the disclosure before reading. The camera scans the machine-readable zone (MRZ), which is processed locally, and available chip data is read through NFC after access authentication. Identity fields and a portrait are automatically populated in the local student, teacher or employee form and can be reviewed and corrected before saving. Reading a father’s card imports only the designated father-related fields. Raw chip contents and authentication keys are not sent to EMIS, and fingerprints are not read. Reading does not establish document authenticity. Users may decline reading and enter information manually. On explicit saving in a live account, the form fields and selected portrait are sent to EMIS. Only read cards you are authorized to handle; never publicly disclose government identification numbers. Guest mode includes a clearly labeled simulation with fictional data and an illustration, without a physical card or camera, and optional actual reading on supported Android devices after disclosure. Saved guest records and images remain on the device, are not sent to EMIS, and may remain until app data is cleared or the app is removed. Use the simulation for review instead of real personal data. Users may also select photos and files as needed, attach a PDF or image as evidence for leave, and send it to EMIS when explicitly saving the leave. Documents may contain health information; attach only necessary and authorized information. Temporary files, derived images and Excel reports may be created and are not guaranteed to be removed immediately. Files shared with user-selected destinations are subject to those destinations’ policies. Protect exported files and remove unnecessary copies.',
            ),
            _section(context,
              isArabic: false,
              title: '9. Security and user responsibilities',
              body:
                  'The app uses HTTPS for its known EMIS service connection, but no device, network or external service can be guaranteed absolutely secure. Keep your device updated, use a strong password and protect your EMIS session. Use the app only with appropriate authorization and in accordance with applicable rules. Do not export or share student or employee information unless you have a valid basis and permission.',
            ),
            _section(context,
              isArabic: false,
              title: '10. Children and education records',
              body:
                  'The app is designed for authorized employees, teachers and administrators, not for children. Authorized users may handle records relating to minors as part of EMIS. Such records must be treated as confidential and handled according to applicable laws, instructions and the system owner’s policies.',
            ),
            _section(context,
              isArabic: false,
              title: '11. Third-party services',
              body:
                  'The app may connect to EMIS, the speech-recognition provider selected by the device, and external apps used to open links or share files. Those services are governed by their own privacy policies and terms. The app developer does not control their practices.',
            ),
            _section(context,
              isArabic: false,
              title: '12. Changes and contact',
              body:
                  'This policy may be updated when app functionality or data practices change. The latest version should be published before distributing a release with material changes. Developer contact: alijasiim@gmail.com. Requests concerning access to, correction of or deletion of EMIS records should be directed to the authority responsible for EMIS through its official procedures.',
            ),
            _section(context,
              isArabic: false,
              title: '13. Local data deletion and deletion requests',
              body:
                  'The app does not create a separate account for EMIS Assistant; users sign in with an existing EMIS account. The app cannot delete an EMIS account or records from the system owner’s servers. To remove locally stored app data on Android, use Android Settings → Apps → EMIS Assistant → Storage → Clear data, or uninstall the app. This removes local app data and the WebView session on the device; you may need to sign in again. It does not delete records held on EMIS servers. Requests to access, correct or delete EMIS records must be directed to the system owner through its official procedures. For questions about local app data, contact alijasiim@gmail.com.',
            ),
          ],
        ),
      ),
    );
  }
}
