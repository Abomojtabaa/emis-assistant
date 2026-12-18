# Google Play review instructions — EMIS Assistant / NFC

## English (paste into App access / sign-in details)

From the sign-in screen, choose **دخول كضيف** (Guest access). No school credentials are required for the local demo. Open Students (بيانات الطلاب), Teachers (بيانات المعلمين), or Employees (بيانات الموظفين), then select Add or open a record and edit it. Choose **إضافة البيانات بواسطة NFC**, then **محاكاة ببيانات افتراضية** (Simulate using fictional data). Choose male/female if desired and tap **بدء المحاكاة** (Start simulation). The progress bar completes and the editable form and illustrative portrait are populated. Tap Save to store a demo record locally.

For the father's identity, open the student add/edit form, choose **البطاقة الوطنية الموحدة** (Unified national ID) as the father's ID type, then tap **قراءة البطاقة الوطنية للأب NFC** and choose the simulation. It fills the father's ID number and student's paternal great-grandfather field.

The simulation is explicitly labeled and does not use the camera or NFC hardware. The Android real-card option uses the same MRZ camera/NFC reader as the signed-in forms, requires an authorized compatible Iraqi national ID card and NFC-capable device, and reads locally. Please use the simulation for review if no authorized test card is available. Guest records and photos are stored locally on Save, and never submitted to EMIS by these forms. Other guest tools may export local records at the user's request. Do not use real personal data for review. The production environment is restricted to authorized EMIS accounts and submits registration data only on explicit Save.

## العربية
- الدخول كضيف من شاشة الدخول، ثم بيانات الطلاب أو المعلمين أو الموظفين.
- إضافة سجل أو فتح سجل وتعديل بياناته، ثم «إضافة البيانات بواسطة NFC» ← «محاكاة ببيانات افتراضية» ← «بدء المحاكاة». يمكن تجربة الجنسين.
- هوية الأب: اختيار البطاقة الوطنية الموحدة ثم زر قراءة البطاقة الوطنية للأب NFC، واختيار المحاكاة.
- تظهر البيانات والصورة الرمزية تلقائياً، ويمكن تعديل الحقول وحفظ السجل محلياً.
- القراءة الفعلية اختيارية على أجهزة أندرويد المتوافقة. لا يلزم أي بطاقة أو صلاحية كاميرا لتجربة المحاكاة.
- المحاكاة لا تثبت نجاح الاتصال بالشريحة الفعلية؛ يمكن إرفاق فيديو للقراءة الفعلية ببطاقة اختبار مصرح بها مع إخفاء المعلومات الشخصية.

## Before submitting the AAB
- Verify actual labels and paths in the built release, both guest and signed-in. Test cancellation, camera permission refusal, disabled NFC, male/female, father mapping, portrait persistence after restart and guest isolation.
- Update the public privacy-policy URL content with the revised bilingual HTML. The private repository is not itself a public policy host.
- Recheck Data safety against the release and actual EMIS/provider practices, not only the source. See GOOGLE_PLAY_DATA_SAFETY_AR.md.
- Update App access instructions in Play Console. Do not upload real identity numbers, MRZ keys, or identity photos for review.
- Official references: https://support.google.com/googleplay/android-developer/answer/15748846 and https://support.google.com/googleplay/android-developer/answer/9859455
