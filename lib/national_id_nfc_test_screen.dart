import 'emis_page_design.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'td1_access_fields.dart';
import 'national_id_form_import.dart';

/// Local reader. Only non-personal NFC preferences are persisted.
class NationalIdNfcTestScreen extends StatefulWidget {
  const NationalIdNfcTestScreen({super.key, this.forImport = false, this.forFather = false, this.guestLocalOnly = false, this.studentFatherName = '', this.studentGrandfatherName = ''})
      : assert(!forFather || forImport);
  final bool forImport;
  final bool forFather;
  final bool guestLocalOnly;
  final String studentFatherName;
  final String studentGrandfatherName;

  @override
  State<NationalIdNfcTestScreen> createState() =>
      _NationalIdNfcTestScreenState();
}

class _NationalIdNfcTestScreenState extends State<NationalIdNfcTestScreen> {
  static const _channel = MethodChannel('emis.national_id_nfc');
  final _document = TextEditingController();
  final _birth = TextEditingController();
  final _expiry = TextEditingController();
  final _can = TextEditingController();
  bool _capturingMrz = false;
  Timer? _progressTimer;
  bool _progressPollActive = false;
  String _nativeStage = 'WAITING_FOR_TAG';
  int _progressPercent = 0;
  int _groupsChecked = 0;
  int _groupsPlanned = 0;
  int _groupsRead = 0;
  String _mrzSource = 'MANUAL';
  String _ocrChecks = 'NONE';
  bool _nativeReadStarted = false;
  String _status = 'جارٍ التحقق من NFC…';
  bool _ready = false;
  bool _initializing = true;
  bool _returning = false;
  SharedPreferences? _nfcPrefs;
  bool _consent = false;
  bool _busy = false;
  Map<String, String> _data = {};
  Uint8List? _faceImage;
  int _generation = 0;
  String _mode = '';
  bool _hasAttempt = false;
  int _presenceDelayMs = 3000;
  String _authChoice = 'BAC';
  String _dispatchMode = 'READER';
  int _transceiveTimeoutMs = 10000;
  static const _diagnosticKeys = <String>{
    'mode', 'stage', 'outcome', 'chipDetected', 'technologies',
    'connection', 'cardAccess', 'paceAdvertised', 'paceCount',
    'authentication', 'dg1', 'dg11', 'errorType', 'directOutcome',
    'cryptoProvider', 'cryptoMac', 'cryptoCipher', 'errorCauseTypes', 'errorFrames',
    'androidApi', 'androidRelease', 'deviceModel', 'jmrtdVersion', 'scubaVersion',
    'bcDependency', 'registeredBcClass', 'bundledBcClass', 'cryptoProviderVersion',
    'cryptoAes', 'cryptoSha1', 'cryptoEcdh', 'registeredBcMac', 'maxTransceiveBytes',
    'extendedApdu', 'defaultTimeoutMs', 'effectiveTimeoutMs', 'isoDepConnected', 'elapsedMs',
    'presenceDelayMs', 'cardAccessStartMs', 'authenticationStartMs', 'paceOids',
    'paceParameters', 'cardAccessCause', 'tagLost', 'cryptoDiagnosticError',
    'authChoice', 'statusWords', 'connectedAtFailure',
    'dispatchMode', 'requestedTimeoutMs', 'mrzSource', 'ocrOutcome', 'ocrChecks',
    'progressPercent', 'groupsChecked', 'groupsPlanned', 'groupsRead',
    'com', 'sod', 'comGroups', 'sodGroups', 'advertisedGroups', 'groupIndex',
    'authenticityVerified', 'dg11Parse', 'faceImageStatus', 'faceImageFormat',
    'nationalNumberStatus', 'nationalNumberSource',
    'dg11FieldLayout', 'dg13FieldLayout', 'dg11NameCandidates', 'dg13NameCandidates',
    'dg11NameParse', 'dg13NameParse', 'motherNameStatus', 'motherNameSource',
    'maternalGrandfatherNameStatus', 'maternalGrandfatherNameSource',
    'motherAndFatherNameStatus', 'motherAndFatherNameSource',
    'dg2', 'dg3', 'dg4', 'dg5', 'dg6', 'dg7', 'dg8', 'dg9', 'dg10',
    'dg12', 'dg13', 'dg14', 'dg15', 'dg16',
  };

  @override
  void initState() {
    super.initState();
    _consent = widget.forImport;
    _dispatchMode = 'FOREGROUND';
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      // Share only the non-personal preferences across reader entry points.
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _nfcPrefs = prefs;
      final dispatch = prefs.getString('national_id_nfc_dispatch');
      final auth = prefs.getString('national_id_nfc_auth');
      final delay = prefs.getInt('national_id_nfc_presence');
      final timeout = prefs.getInt('national_id_nfc_timeout');
      setState(() {
        if (['READER', 'FOREGROUND'].contains(dispatch)) _dispatchMode = dispatch!;
        if (['BAC', 'PACE'].contains(auth)) _authChoice = auth!;
        if ([125, 500, 1000, 3000, 5000].contains(delay)) _presenceDelayMs = delay!;
        if ([10000, 12000, 15000].contains(timeout)) _transceiveTimeoutMs = timeout!;
      });
      await _channel.invokeMethod<void>('enter');
      if (!mounted) {
        await _channel.invokeMethod<void>('leave');
        return;
      }
      await _check();
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر تهيئة قارئ NFC.');
    } finally {
      if (mounted) setState(() => _initializing = false);
    }
    if (mounted && widget.forImport && _ready) {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && await _authorizeQuickImport() && mounted) await _captureMrz();
    }
  }

  Future<void> _savePreference(String key, Object value) async {
    if (widget.forImport) return;
    final prefs = _nfcPrefs;
    if (prefs == null) return;
    try {
      final saved = value is int ? await prefs.setInt(key, value)
          : await prefs.setString(key, value as String);
      if (!saved && mounted) setState(() => _status = 'تعذر حفظ إعداد NFC.');
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر حفظ إعداد NFC.');
    }
  }

  Future<bool> _authorizeQuickImport() async {
    if (!widget.forImport || widget.guestLocalOnly) return true;
    final prefs = _nfcPrefs;
    const key = 'national_id_nfc_disclosure_v1';
    if (prefs?.getBool(key) == true) return true;
    if (!mounted) return false;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('استخدام البطاقة الوطنية والكاميرا'),
        content: const Text('يستخدم التطبيق الكاميرا لمسح MRZ ويقرأ البطاقة عبر NFC محلياً لتعبئة بيانات الهوية والصورة. عند حفظ الاستمارة في الحساب الحقيقي تُرسل الحقول والصورة المختارة إلى خادم EMIS. لا تُرسل مفاتيح المصادقة أو محتوى الشريحة الخام. اقرأ فقط بطاقة لديك صلاحية التعامل معها. يمكنك الإلغاء والإدخال يدوياً.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('موافق والمتابعة')),
        ],
      ),
    );
    if (!mounted) return false;
    if (accepted != true) {
      Navigator.of(context).pop();
      return false;
    }
    try { await prefs?.setBool(key, true); } catch (_) {}
    return mounted;
  }

  Future<void> _retryQuickImport() async {
    if (_busy || _initializing || _returning) return;
    await _check();
    if (mounted && _ready && await _authorizeQuickImport() && mounted) await _captureMrz();
  }

  Future<void> _check() async {
    try {
      final value = await _channel.invokeMethod<String>('availability');
      if (!mounted) return;
      setState(() {
        _ready = value == 'enabled';
        _status = _ready
            ? 'NFC مفعّل. اختر القراءة المباشرة أو القراءة باستخدام MRZ.'
            : value == 'disabled'
                ? 'فعّل NFC من إعدادات الهاتف ثم أعد التحقق.'
                : 'هذا الجهاز لا يدعم NFC.';
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر التحقق من NFC.');
    }
  }

  String _normalized(String value) {
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    for (var i = 0; i < 10; i++) {
      value = value.replaceAll(arabic[i], '$i').replaceAll(persian[i], '$i');
    }
    return value.replaceAll(RegExp(r'\s+'), '').toUpperCase();
  }

  void _evictPortrait() {
    final bytes = _faceImage;
    if (bytes != null) {
      // Do not retain decoded identity photos in Flutter's shared image cache.
      MemoryImage(bytes).evict();
    }
  }

  void _fillValidatedMrz(Td1AccessFields fields, String source, {String checks = '4'}) {
    _document.text = fields.document;
    _birth.text = fields.birth;
    _expiry.text = fields.expiry;
    _mrzSource = source;
    _ocrChecks = checks;
  }

  void _beginOcr(String source) {
    _evictPortrait();
    setState(() {
      _busy = true;
      _capturingMrz = true;
      _mode = 'OCR';
      _data = {};
      _faceImage = null;
      _hasAttempt = false;
      _mrzSource = 'MANUAL';
      _ocrChecks = 'NONE';
      _document.clear();
      _birth.clear();
      _expiry.clear();
      _status = source == 'LIVE'
          ? 'جارٍ تشغيل ماسح MRZ المباشر…'
          : 'صوّر ظهر البطاقة بوضوح.';
    });
  }

  void _ocrFailure(String code, String message, String source) {
    setState(() {
      _mode = 'OCR';
      _hasAttempt = true;
      _data = {
        'stage': 'OCR',
        'outcome': code,
        'ocrOutcome': code,
        'mrzSource': source,
        'chipDetected': 'NO',
      };
      _status = message;
    });
  }

  Future<void> _captureMrz() async {
    if (!_ready || !_consent || _busy) return;
    final generation = ++_generation;
    FocusScope.of(context).unfocus();
    _beginOcr('LIVE');
    Td1AccessFields? fields;
    try {
      final data = await _channel.invokeMapMethod<String, String>('scanLiveMrz');
      if (!mounted || generation != _generation) return;
      final document = data?['document'] ?? '';
      final birth = data?['birth'] ?? '';
      final expiry = data?['expiry'] ?? '';
      final checks = data?['checks'] ?? '';
      if (!['3', '4'].contains(checks) || !RegExp(r'^[A-Z0-9<]{9}$').hasMatch(document) ||
          !RegExp(r'^[0-9]{6}$').hasMatch(birth) ||
          !RegExp(r'^[0-9]{6}$').hasMatch(expiry)) {
        _ocrFailure('INVALID_MRZ', 'لم يكتمل التحقق من MRZ؛ لم يبدأ اتصال NFC.', 'LIVE_OCR');
        return;
      }
      fields = Td1AccessFields(document, birth, expiry);
      final verified = fields;
      setState(() {
        _fillValidatedMrz(verified, 'OCR_LIVE_VALIDATED', checks: checks);
        _status = 'نجح مسح MRZ. قرّب البطاقة من ظهر الهاتف.';
      });
    } on PlatformException catch (e) {
      if (!mounted || generation != _generation) return;
      final messages = {
        'OCR_CANCELLED': 'أُلغي مسح MRZ. لم يبدأ اتصال NFC.',
        'CAMERA_PERMISSION': 'لم تُمنح صلاحية الكاميرا. لم يبدأ اتصال NFC.',
        'CAMERA_START_FAILED': 'تعذر فتح الكاميرا المباشرة. جرّب التصوير اليدوي أو الإدخال اليدوي.',
        'OCR_ENGINE_FAILED': 'تعذر تشغيل محرك التعرف الضوئي. لم يبدأ اتصال NFC.',
        'INVALID_MRZ': 'لم يتم التحقق من MRZ. لم يبدأ اتصال NFC.',
        'BUSY': 'الماسح غير جاهز. أعد المحاولة.',
      };
      final code = messages.containsKey(e.code) ? e.code : 'OCR_FAILED';
      _ocrFailure(code, messages[code] ?? 'تعذر مسح MRZ. لم يبدأ اتصال NFC.', 'LIVE_OCR');
      fields = null;
    } catch (_) {
      if (!mounted || generation != _generation) return;
      _ocrFailure('OCR_FAILED', 'تعذر مسح MRZ. لم يبدأ اتصال NFC.', 'LIVE_OCR');
      fields = null;
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _busy = false;
          _capturingMrz = false;
        });
      }
    }
    if (fields != null && mounted && generation == _generation && _consent) {
      // Android delivers the camera result only after the parent resumes.
      // Render the NFC waiting screen before enabling the reader.
      await _scan();
    }
  }

  Future<void> _captureMrzPhoto() async {
    if (!_ready || !_consent || _busy) return;
    final generation = ++_generation;
    FocusScope.of(context).unfocus();
    _beginOcr('PHOTO');
    XFile? photo;
    Td1AccessFields? fields;
    try {
      photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 95,
      );
      if (!mounted || generation != _generation) return;
      if (photo == null) {
        _ocrFailure('OCR_CANCELLED', 'أُلغي تصوير البطاقة. لم يبدأ NFC.', 'PHOTO_OCR');
        return;
      }
      final text = await _channel.invokeMethod<String>(
        'recognizeMrzImage', {'path': photo.path},
      );
      if (!mounted || generation != _generation) return;
      fields = Td1AccessFields.parse(text ?? '');
      if (fields == null) {
        _ocrFailure('MRZ_CHECK_FAILED', 'لم يتم التحقق من أرقام التدقيق في MRZ. لم يبدأ NFC. أعد التصوير أو أدخل البيانات يدوياً.', 'PHOTO_OCR');
        return;
      }
      final validated = fields;
      setState(() {
        _fillValidatedMrz(validated, 'OCR_VALIDATED');
        _status = 'تم التحقق من MRZ من الصورة. اضغط اختبار القراءة باستخدام MRZ للمتابعة.';
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        _ocrFailure('OCR_FAILED', 'تعذر تصوير MRZ أو التعرف عليه محلياً. لم يبدأ NFC.', 'PHOTO_OCR');
      }
      fields = null;
    } finally {
      if (photo != null) {
        try {
          await File(photo.path).delete();
        } catch (_) {
          // Camera plugin uses a temporary cache; no persistent app copy is created.
        }
      }
      if (mounted && generation == _generation) {
        setState(() {
          _busy = false;
          _capturingMrz = false;
        });
      }
    }
  }

  Future<void> _pasteMrz() async {
    if (!_ready || !_consent || _busy) return;
    try {
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || !_consent || _busy) return;
      final fields = Td1AccessFields.parse(clipboard?.text ?? '');
      setState(() {
        if (fields == null) {
          _status = 'النص المنسوخ ليس MRZ عراقياً كاملاً بأرقام تدقيق صحيحة.';
        } else {
          _fillValidatedMrz(fields, 'PASTE_VALIDATED');
          _status = 'تم التحقق من النص وتعبئة الحقول. اختر بدء القراءة باستخدام MRZ.';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر قراءة النص المنسوخ.');
    }
  }

  void _startProgressPoll(int generation) {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      if (!mounted || generation != _generation || !_busy ||
          _capturingMrz || _progressPollActive) return;
      _progressPollActive = true;
      try {
        final progress = await _channel.invokeMapMethod<String, String>('scanProgress');
        final stage = progress?['stage'];
        if (mounted && generation == _generation && _busy &&
            !_capturingMrz && stage != null && stage != 'IDLE' && progress != null) {
          final percent = (int.tryParse(progress['progressPercent'] ?? '') ?? _progressPercent)
              .clamp(0, 100).toInt();
          final total = (int.tryParse(progress['groupsPlanned'] ?? '') ?? 0).clamp(0, 16).toInt();
          final checked = (int.tryParse(progress['groupsChecked'] ?? '') ?? 0).clamp(0, total).toInt();
          final read = (int.tryParse(progress['groupsRead'] ?? '') ?? 0).clamp(0, checked).toInt();
          if (stage != _nativeStage || percent != _progressPercent ||
              total != _groupsPlanned || checked != _groupsChecked || read != _groupsRead) {
            setState(() {
              _nativeStage = stage;
              if (percent >= _progressPercent) _progressPercent = percent;
              _groupsPlanned = total;
              _groupsChecked = checked;
              _groupsRead = read;
            });
          }
        }
      } catch (_) {
        // Progress is supplemental. The actual read has its own result.
      } finally {
        _progressPollActive = false;
      }
    });
  }

  Future<void> _scan({bool direct = false, bool linkOnly = false, bool canMode = false}) async {
    if (!_ready || !_consent || _busy) return;
    _evictPortrait();
    setState(() {
      _mode = linkOnly ? 'LINK_ONLY' : direct ? 'DIRECT' : canMode ? 'CAN' : 'MRZ';
      _hasAttempt = true;
      _data = {};
      _faceImage = null;
    });
    final document = _normalized(_document.text);
    final birth = _normalized(_birth.text);
    final expiry = _normalized(_expiry.text);
    final can = _normalized(_can.text);
    if (canMode && !RegExp(r'^[0-9]{6}$').hasMatch(can)) {
      setState(() {
        _data = {'outcome': 'INVALID_CAN', 'stage': 'INPUT_VALIDATION'};
        _status = 'أدخل فقط رمز CAN الحقيقي المطبوع على الوثيقة إن وُجد، والمؤلف من ستة أرقام.';
      });
      return;
    }
    if (!linkOnly && !direct && !canMode && (!RegExp(r'^[A-Z0-9<]{9}$').hasMatch(document) ||
        !RegExp(r'^[0-9]{6}$').hasMatch(birth) ||
        !RegExp(r'^[0-9]{6}$').hasMatch(expiry))) {
      setState(() {
        _data = {'outcome': 'INVALID_MRZ', 'stage': 'INPUT_VALIDATION'};
        _status = 'تحقق من رقم وثيقة MRZ (9 خانات) والتاريخين (6 أرقام لكل منهما).';
      });
      return;
    }
    final generation = ++_generation;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _nativeStage = 'WAITING_FOR_TAG';
      _progressPercent = 0;
      _groupsChecked = 0;
      _groupsPlanned = 0;
      _groupsRead = 0;
      _data = {};
      _status = 'بانتظار تقريب البطاقة من الهاتف. لن تبدأ القراءة قبل اكتشاف الشريحة.';
    });
    final source = _mrzSource;
    final checks = _ocrChecks;
    _nativeReadStarted = false;
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || generation != _generation || !_busy) return;
      _nativeReadStarted = true;
      _startProgressPoll(generation);
      final data = await _channel.invokeMapMethod<String, String>(
        linkOnly ? 'testConnection' : direct ? 'readDirect' : 'read',
        <String, Object>{
          'presenceDelayMs': _presenceDelayMs,
          if (widget.forFather) 'fatherOnly': true,
          'dispatchMode': _dispatchMode,
          'transceiveTimeoutMs': _transceiveTimeoutMs,
          if (!direct && !linkOnly && !canMode) ...{
            'authChoice': _authChoice,
            'document': document,
            'birth': birth,
            'expiry': expiry,
          },
          if (canMode) ...{
            'authChoice': 'CAN',
            'can': can,
          },
        },
      );
      if (!mounted || generation != _generation) return;
      final report = Map<String, String>.of(data ?? <String, String>{});
      if (!direct && !linkOnly && !canMode) {
        report['mrzSource'] = source;
        if (source.startsWith('OCR_')) {
          report['ocrOutcome'] = 'VALIDATED';
          report['ocrChecks'] = checks;
        }
      }
      final encodedImage = report.remove('faceImageBase64');
      Uint8List? faceImage;
      if (encodedImage != null && encodedImage.length <= 8 * 1024 * 1024) {
        try {
          faceImage = base64Decode(encodedImage);
        } on FormatException {
          report['faceImageStatus'] = 'CLIENT_DECODE_FAILED';
        }
      } else if (encodedImage != null) {
        report['faceImageStatus'] = 'CLIENT_SIZE_LIMIT';
      }
      setState(() {
        _data = report;
        _faceImage = faceImage;
        _status = _data['outcome'] == 'LINK_OK'
            ? 'نجح اتصال Android بالشريحة دون استخدام محرك قراءة الهوية.'
            : _data['outcome'] == 'TAG_LOST'
            ? 'فُقد اتصال NFC أثناء القراءة. ارفع البطاقة ثم أعد وضعها وثبّتها. يمكنك اختيار طريقة استقبال NFC الأخرى دون إعادة البناء.'
            : _data['outcome'] == 'IDENTITY_PARTIAL'
            ? 'تمت قراءة جزء من بيانات الهوية. توقفت قراءة بعض المجموعات؛ راجع التشخيص أدناه.'
            : _data['outcome'] == 'IDENTITY_READ'
            ? 'تمت قراءة بيانات الهوية المتاحة. راجعها مع البطاقة.'
            : 'لم تكتمل قراءة بيانات الهوية. راجع مرحلة التوقف في التقرير أدناه.';
      });
    } on PlatformException catch (e) {
      if (!mounted || generation != _generation) return;
      final messages = {
        'TIMEOUT': 'تم اكتشاف البطاقة، لكن انتهت مهلة الاتصال أو القراءة. أعد المحاولة مع تثبيت البطاقة.',
        'CANCELLED': 'تم إيقاف البحث أو القراءة.',
        'NFC_OFF': 'NFC غير مفعّل.',
        'NFC_NOT_RESUMED': 'لم تعد شاشة التطبيق إلى المقدمة. أعد بدء قراءة NFC بعد الرجوع إلى التطبيق.',
        'UNSUPPORTED_TAG': 'الشريحة المكتشفة لا تدعم ISO-DEP.',
        'BUSY': 'القراءة السابقة لم تنتهِ بعد. حاول مجدداً.',
        'INVALID_MRZ': 'بيانات الوصول غير صالحة.',
        'INVALID_CAN': 'رمز CAN غير صالح.',
        'DIRECT_READ_FAILED': 'تعذر الوصول المباشر إلى تطبيق الهوية في الشريحة. قد تكون محمية أو غير متوافقة. جرّب MRZ.',
      };
      setState(() {
        final details = e.details;
        _data = {
          'outcome': e.code,
          if (!direct && !linkOnly && !canMode) 'mrzSource': source,
          if (!direct && !linkOnly && !canMode && source.startsWith('OCR_')) 'ocrOutcome': 'VALIDATED',
          if (!direct && !linkOnly && !canMode && source.startsWith('OCR_')) 'ocrChecks': checks,
          if (details is Map)
            for (final entry in details.entries)
              if (_diagnosticKeys.contains(entry.key.toString()))
                entry.key.toString(): entry.value.toString(),
        };
        _status = messages[e.code] ??
            'تعذرت قراءة الشريحة. راجع التقرير التشخيصي.';
      });
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() {
          _data = {'outcome': 'CLIENT_ERROR', 'errorType': e.runtimeType.toString()};
          _status = 'تعذرت قراءة البطاقة.';
        });
      }
    } finally {
      if (generation == _generation) {
        _nativeReadStarted = false;
        _progressTimer?.cancel();
        _progressTimer = null;
        if (mounted) setState(() => _busy = false);
      }
    }
    if (mounted && generation == _generation && widget.forImport) {
      _completeQuickImport();
    }
  }

  void _completeQuickImport() {
    if (_returning || _busy || !_consent || _data['outcome'] != 'IDENTITY_READ') return;
    final Object? imported = widget.forFather
        ? FatherNationalIdImport.fromCard(_data,
            fatherName: widget.studentFatherName,
            grandfatherName: widget.studentGrandfatherName)
        : NationalIdFormImport.fromCard(_data, _faceImage);
    if (imported == null) {
      setState(() => _status = 'لم تكتمل بيانات الهوية المطلوبة. أعد القراءة.');
      return;
    }
    _returning = true;
    Navigator.of(context).pop(imported);
  }

  Future<void> _stopSearch() async {
    if (!_busy || _capturingMrz) return;
    if (!_nativeReadStarted) {
      ++_generation;
      _progressTimer?.cancel();
      _progressTimer = null;
      setState(() {
        _busy = false;
        _data = {'outcome': 'CANCELLED', 'stage': 'WAITING_FOR_TAG', 'chipDetected': 'NO'};
        _status = 'تم إيقاف البحث قبل بدء اتصال NFC.';
      });
      return;
    }
    try {
      // The pending read returns CANCELLED and retains its diagnostic report.
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {
      if (mounted && _busy) {
        setState(() => _status = 'تعذر إيقاف البحث. حاول مجدداً أو أغلق شاشة الاختبار.');
      }
    }
  }

  Future<void> _clear() async {
    ++_generation;
    _progressTimer?.cancel();
    _progressTimer = null;
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
    if (!mounted) return;
    _evictPortrait();
    _document.clear();
    _birth.clear();
    _expiry.clear();
    _can.clear();
    _mrzSource = 'MANUAL';
    _ocrChecks = 'NONE';
    _nativeReadStarted = false;
    setState(() {
      _busy = false;
      _data = {};
      _faceImage = null;
      _consent = false;
      _hasAttempt = false;
      _mode = '';
      _status = 'تم مسح بيانات الاختبار.';
    });
  }

  @override
  void dispose() {
    ++_generation;
    _progressTimer?.cancel();
    _data.clear();
    _evictPortrait();
    _faceImage = null;
    _document.dispose();
    _birth.dispose();
    _expiry.dispose();
    _can.dispose();
    _channel.invokeMethod<void>('leave').catchError((Object _) {});
    super.dispose();
  }

  Widget _field(TextEditingController controller, String label, int length,
      {bool numeric = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        enabled: !_busy && _consent,
        maxLength: length,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (_) {
          if (controller != _can) {
            _mrzSource = 'MANUAL';
            _ocrChecks = 'NONE';
          }
        },
        textDirection: TextDirection.ltr,
        keyboardType: numeric ? TextInputType.number : TextInputType.text,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  String _report({required bool redact}) {
    final lines = <String>[
      'EMIS NFC diagnostic v9',
      'mode: $_mode',
      'status: $_status',
      for (final entry in _data.entries)
        if (entry.key != 'faceImageBase64' &&
            !entry.key.startsWith('nameCandidate.') && entry.value.trim().isNotEmpty)
          '${entry.key}: ${redact && !_diagnosticKeys.contains(entry.key) ? "[REDACTED]" : entry.value}',
    ];
    return lines.join('\n');
  }

  Future<void> _copyReport({bool full = false}) async {
    if (full) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('نسخ البيانات الشخصية'),
          content: const Text('قد يتضمن النص أسماء وأرقام وثائق وتواريخ ميلاد. لا تشاركه مع الآخرين أو خدمات الإنترنت. للتشخيص استخدم زر نسخ التقرير الآمن.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('نسخ محلياً')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await Clipboard.setData(ClipboardData(text: _report(redact: !full)));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم نسخ التقرير.')),
      );
    }
  }

  Future<void> _returnImport() async {
    if (_busy || !_consent || !NationalIdFormImport.eligible(_data)) return;
    if (widget.forFather) {
      final father = await FatherNationalIdImport.review(context, Map.of(_data),
        fatherName: widget.studentFatherName, grandfatherName: widget.studentGrandfatherName);
      if (father != null && mounted) Navigator.of(context).pop(father);
      return;
    }
    final result = await showDialog<NationalIdFormImport>(
      context: context,
      barrierDismissible: false,
      builder: (_) => NationalIdImportReview(data: Map.of(_data), portrait: _faceImage),
    );
    if (result != null && mounted) Navigator.of(context).pop(result);
  }

  static const _maternalLabels = <String, String>{
    'motherName': 'اسم الأم',
    'maternalGrandfatherName': 'اسم والد الأم',
    'motherAndFatherName': 'اسم الأم ووالدها كما وردا في البطاقة',
  };

  Widget _familyNameView() {
    final candidates = _data.entries
        .where((entry) => entry.key.startsWith('nameCandidate.')).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_data['fullName'] != null) ...[
          const SizedBox(height: 12),
          const Text('اسم صاحب البطاقة بالعربية كما ورد في DG11'),
          SelectableText(_data['fullName']!,
              style: Theme.of(context).textTheme.titleLarge),
          const Text('لا يُعد اللقب اسماً رابعاً من سلسلة الآباء.'),
        ],
        const SizedBox(height: 12),
        for (final field in _maternalLabels.entries)
          if (_data[field.key] != null) ...[
            Text(field.value),
            SelectableText(_data[field.key]!),
            Text(_data['${field.key}Status'] == 'USER_CONFIRMED'
                ? 'تم التأكيد بعد المطابقة مع البطاقة'
                : _data['${field.key}Status'] == 'IRAQI_PROFILE_CANDIDATE'
                    ? 'اقتراح تلقائي من بنية DG11 العراقية؛ طابقه مع البطاقة'
                    : 'مستخرج من حقل ذي تسمية صريحة'),
            if (_data['${field.key}Status'] == 'IRAQI_PROFILE_CANDIDATE')
              OutlinedButton.icon(
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('تأكيد مطابقة الاسم مع البطاقة'),
                onPressed: () {
                  if (_data['${field.key}Status'] != 'IRAQI_PROFILE_CANDIDATE') return;
                  setState(() => _data['${field.key}Status'] = 'USER_CONFIRMED');
                },
              ),
            const SizedBox(height: 8),
          ],
        if (_data['motherName'] == null && _data['motherAndFatherName'] == null)
          const Text('لم يُحدد حقل اسم الأم تلقائياً بعد.'),
        if (candidates.isNotEmpty)
          ExpansionTile(
            title: const Text('حقول الأسماء الإضافية (عرض محلي)'),
            subtitle: const Text('طابق الاسم مع البطاقة قبل تعيينه. لا تُنسخ هذه القيم غير المصنفة إلى التقارير.'),
            children: [
              for (final entry in candidates)
                ListTile(
                  title: Text(entry.value),
                  subtitle: Text(entry.key.substring('nameCandidate.'.length),
                      textDirection: TextDirection.ltr),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'تعيين بعد المطابقة مع البطاقة',
                    onSelected: (field) async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(_maternalLabels[field]!),
                          content: Text('هل طابقت هذه القيمة مع البطاقة؟\n${entry.value}'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(context, false),
                                child: const Text('إلغاء')),
                            TextButton(onPressed: () => Navigator.pop(context, true),
                                child: const Text('تأكيد')),
                          ],
                        ),
                      );
                      if (confirmed != true || !mounted ||
                          _data[entry.key] != entry.value) return;
                      setState(() {
                        _data[field] = entry.value;
                        _data['${field}Source'] = entry.key.substring('nameCandidate.'.length);
                        _data['${field}Status'] = 'USER_CONFIRMED';
                      });
                    },
                    itemBuilder: (context) => [
                      for (final field in _maternalLabels.entries)
                        PopupMenuItem(value: field.key, child: Text(field.value)),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _quickImportView() {
    final waiting = _nativeStage == 'WAITING_FOR_TAG';
    final reading = _busy && !_capturingMrz;
    final active = _initializing || _capturingMrz || _returning;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(reading ? Icons.nfc : Icons.camera_alt_outlined,
                size: 76, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 22),
            Text(reading
                ? waiting ? 'قرّب البطاقة من الهاتف' : 'جارٍ قراءة البطاقة…'
                : active ? 'جارٍ فتح الكاميرا…' : _status,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 20),
            if (reading) ...[
              if (!waiting) Text('$_progressPercent%', textDirection: TextDirection.ltr,
                style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: waiting ? null : _progressPercent / 100.0,
                minHeight: 9),
              const SizedBox(height: 12),
              if (!waiting) const Text('ثبّت البطاقة حتى اكتمال القراءة.'),
            ] else if (active)
              const LinearProgressIndicator()
            else
              FilledButton.icon(
                onPressed: _retryQuickImport,
                icon: const Icon(Icons.refresh),
                label: const Text('إعادة المحاولة'),
              ),
            const SizedBox(height: 20),
            TextButton(
              onPressed: _returning ? null : () {
                Navigator.of(context).pop();
              },
              child: const Text('إلغاء'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _nfcWaitingView() {
    final waiting = _nativeStage == 'WAITING_FOR_TAG';
    final group = RegExp(r'^READ_DG([0-9]+)$').firstMatch(_nativeStage)?.group(1);
    final phase = waiting
        ? 'بانتظار البطاقة…'
        : group != null
            ? 'جارٍ قراءة مجموعة البيانات DG$group…'
            : _nativeStage.contains('AUTHENTICATION')
                ? 'جارٍ المصادقة الآمنة…'
                : _nativeStage == 'READ_COM' || _nativeStage == 'READ_SOD'
                    ? 'جارٍ قراءة فهرس البطاقة…'
                    : _nativeStage == 'FINALIZE_RESULT'
                        ? 'جارٍ تجهيز النتائج والصورة…'
                        : 'تم اكتشاف الشريحة، جارٍ الاتصال والقراءة…';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(waiting ? Icons.nfc : Icons.contactless, size: 88,
                color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 20),
            Text(phase, textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            if (_mode == 'MRZ' && _mrzSource == 'OCR_LIVE_VALIDATED')
              Text('نجح مسح MRZ والتحقق من $_ocrChecks أرقام تدقيق.',
                  textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Text(waiting
                ? 'ضع البطاقة خلف الهاتف وحرّكها ببطء حتى يتم اكتشافها. سيبقى البحث مستمراً حتى تضغط إيقاف.'
                : 'لا تحرّك البطاقة ولا ترفعها حتى تظهر نتيجة القراءة.',
                textAlign: TextAlign.center),
            const SizedBox(height: 24),
            if (waiting) ...[
              const LinearProgressIndicator(minHeight: 8),
              const SizedBox(height: 10),
              const Text('لم تبدأ قراءة الشريحة بعد', textAlign: TextAlign.center),
            ] else ...[
              Text('$_progressPercent%',
                  textDirection: TextDirection.ltr,
                  style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: _progressPercent / 100.0,
                minHeight: 10,
                borderRadius: BorderRadius.circular(8),
                semanticsLabel: 'تقدم مراحل قراءة البطاقة',
                semanticsValue: '$_progressPercent%',
              ),
              const SizedBox(height: 10),
              const Text('تقدم مراحل القراءة، وليس نسبة البايتات أو الوقت.',
                  textAlign: TextAlign.center),
              if (_groupsPlanned > 0) ...[
                const SizedBox(height: 8),
                Text('تم فحص $_groupsChecked من $_groupsPlanned مجموعة مقررة. نجحت قراءة $_groupsRead.',
                    textAlign: TextAlign.center),
              ],
            ],
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: _stopSearch,
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('إيقاف البحث أو القراءة'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: EmisPageScaffold(
        appBar: EmisPageAppBar(icon: Icons.nfc_rounded, title: Text(widget.forFather ? 'قراءة البطاقة الوطنية للأب' : widget.forImport ? 'استيراد بيانات البطاقة الوطنية' : 'اختبار قراءة البطاقة الوطنية NFC')),
        body: SafeArea(
          child: widget.forImport ? _quickImportView() : _busy && !_capturingMrz ? _nfcWaitingView() : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              EmisSection(
                title: 'حالة قراءة البطاقة الوطنية',
                icon: Icons.nfc_rounded,
                children: [Text(_status, textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium)],
              ),
              const SizedBox(height: 12),
              Text(widget.forFather
                ? 'تُقرأ هوية الأب محلياً بعد الموافقة. يُنقل الرقم الوطني واسم جد الأب فقط بعد مراجعتك. لا تُقرأ صورة الأب ولا يُحفظ شيء قبل حفظ استمارة الطالب.'
                : widget.forImport
                ? 'تُقرأ البيانات محلياً بعد الموافقة، ثم تراجعها قبل تعبئة الاستمارة. لا تُرفع الصورة أو تُحفظ الاستمارة قبل الضغط على الحفظ. القراءة لا تثبت الأصالة.'
                : 'اختبار محلي فقط. لا تُحفظ البيانات ولا تُرسل إلى EMIS. استخدم بطاقتك أو بطاقة صاحبها بعد موافقته. هذه القراءة لا تثبت أصالة البطاقة.'),
              CheckboxListTile(
                value: _consent,
                onChanged: _busy ? null : (value) {
                  if (value != true) {
                    _clear();
                  } else {
                    setState(() => _consent = true);
                  }
                },
                title: Text(widget.forImport ? 'أوافق على قراءة البطاقة لأغراض التسجيل المصرح بها.' : 'أوافق على قراءة بيانات البطاقة للاختبار المحلي.'),
              ),
              if (widget.forImport) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _ready && _consent && !_busy ? _captureMrz : null,
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('مسح البطاقة الوطنية تلقائياً'),
                ),
                if (NationalIdFormImport.eligible(_data))
                  FilledButton.icon(
                    onPressed: _busy ? null : _returnImport,
                    icon: const Icon(Icons.playlist_add_check),
                    label: Text(widget.forFather ? 'مراجعة هوية الأب وتعبئة الحقلين' : 'مراجعة البيانات وتعبئة الاستمارة'),
                  ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _dispatchMode,
                decoration: const InputDecoration(
                  labelText: 'طريقة استقبال بطاقة NFC',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'FOREGROUND', child: Text('Foreground Dispatch')),
                  DropdownMenuItem(value: 'READER', child: Text('Reader Mode')),
                ],
                onChanged: _busy ? null : (value) {
                  if (value != null) {
                    setState(() => _dispatchMode = value);
                    unawaited(_savePreference('national_id_nfc_dispatch', value));
                  }
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _transceiveTimeoutMs,
                decoration: const InputDecoration(
                  labelText: 'مهلة إرسال الأمر (ميلي ثانية)',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 10000, child: Text('10000')),
                  DropdownMenuItem(value: 12000, child: Text('12000')),
                  DropdownMenuItem(value: 15000, child: Text('15000')),
                ],
                onChanged: _busy ? null : (value) {
                  if (value != null) {
                    setState(() => _transceiveTimeoutMs = value);
                    unawaited(_savePreference('national_id_nfc_timeout', value));
                  }
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _presenceDelayMs,
                decoration: const InputDecoration(
                  labelText: 'فاصل التحقق من وجود البطاقة (ميلي ثانية)',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 125, child: Text('125 — القياسي في AOSP')),
                  DropdownMenuItem(value: 500, child: Text('500')),
                  DropdownMenuItem(value: 1000, child: Text('1000')),
                  DropdownMenuItem(value: 3000, child: Text('3000 — موصى به للاختبار')),
                  DropdownMenuItem(value: 5000, child: Text('5000')),
                ],
                onChanged: _busy || _dispatchMode != 'READER' ? null : (value) {
                  if (value != null) {
                    setState(() => _presenceDelayMs = value);
                    unawaited(_savePreference('national_id_nfc_presence', value));
                  }
                },
              ),
              const Text('فاصل التحقق خاص بوضع Reader Mode؛ أما Foreground Dispatch فيستخدم إعداد النظام.'),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _ready && _consent && !_busy
                    ? () => _scan(linkOnly: true)
                    : null,
                icon: const Icon(Icons.developer_board),
                label: const Text('فحص اتصال NFC فقط'),
              ),
              const Text('يفحص الاتصال بالشريحة دون مصادقة أو قراءة البيانات الشخصية.'),
              FilledButton.icon(
                onPressed: _ready && _consent && !_busy
                    ? () => _scan(direct: true)
                    : null,
                icon: const Icon(Icons.nfc),
                label: const Text('اختبار القراءة المباشرة دون MRZ'),
              ),
              const Text('لا يتطلب هذا الخيار إدخال أي بيانات. يختبر فقط الوصول العادي الذي تسمح به البطاقة.'),
              const Divider(height: 32),
              const Text(
                'من المنطقة المقروءة آلياً MRZ على ظهر البطاقة، أدخل رقم الوثيقة '
                '(9 محارف بما فيها علامة < عند وجودها، دون رقم التحقق)، '
                'وتاريخ الولادة والانتهاء بصيغة YYMMDD دون رقم التحقق.',
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _ready && _consent && !_busy ? _captureMrz : null,
                icon: const Icon(Icons.camera_alt),
                label: const Text('مسح MRZ بالكاميرا وبدء NFC تلقائياً'),
              ),
              const Text('وجّه الكاميرا نحو الأسطر الأفقية؛ يلتقط الماسح MRZ تلقائياً من الفيديو بعد التحقق. لا تُحفظ صور المسح الحي.'),
              OutlinedButton.icon(
                onPressed: _ready && _consent && !_busy ? _captureMrzPhoto : null,
                icon: const Icon(Icons.add_a_photo),
                label: const Text('تصوير MRZ يدوياً (بديل)'),
              ),
              const Text('في التصوير اليدوي تُحذف النسخة المؤقتة قدر الإمكان ثم اضغط بدء NFC.'),
              OutlinedButton.icon(
                onPressed: _ready && _consent && !_busy ? _pasteMrz : null,
                icon: const Icon(Icons.content_paste),
                label: const Text('تعبئة MRZ من نص منسوخ'),
              ),
              const SizedBox(height: 12),
              _field(_document, 'رقم وثيقة MRZ', 9),
              _field(_birth, 'تاريخ الولادة YYMMDD', 6, numeric: true),
              _field(_expiry, 'تاريخ الانتهاء YYMMDD', 6, numeric: true),
              DropdownButtonFormField<String>(
                initialValue: _authChoice,
                decoration: const InputDecoration(
                  labelText: 'بروتوكول المصادقة باستخدام MRZ',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'BAC', child: Text('BAC')),
                  DropdownMenuItem(value: 'PACE', child: Text('PACE')),
                ],
                onChanged: _busy ? null : (value) {
                  if (value != null) {
                    setState(() => _authChoice = value);
                    unawaited(_savePreference('national_id_nfc_auth', value));
                  }
                },
              ),
              const Text('تتطلب الطريقتان بيانات الوثيقة الصحيحة. لا توجد إعادة محاولة تلقائية عند رفض المصادقة.'),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _ready && _consent && !_busy ? () => _scan() : null,
                icon: const Icon(Icons.nfc),
                label: Text('اختبار القراءة باستخدام MRZ ($_authChoice)'),
              ),
              const Divider(height: 32),
              const Text('بديل دون MRZ: PACE-CAN. استخدمه فقط إن كانت البطاقة تحمل رمز CAN مطبوعاً ومحدداً. لا تستخدم الرقم الوطني أو رمزاً مخمناً.'),
              const SizedBox(height: 12),
              _field(_can, 'رمز CAN (6 أرقام)', 6, numeric: true),
              FilledButton.icon(
                onPressed: _ready && _consent && !_busy ? () => _scan(canMode: true) : null,
                icon: const Icon(Icons.nfc),
                label: const Text('اختبار PACE-CAN دون MRZ'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : _check,
                child: const Text('إعادة التحقق من NFC'),
              ),
              if (_busy)
                const LinearProgressIndicator()
              else
                TextButton(
                  onPressed: _clear,
                  child: const Text('مسح البيانات'),
                ),
              const SizedBox(height: 12),
              Text(_status),
              if (_hasAttempt) ...[
                const Divider(),
                const Text('نتيجة القراءة والتشخيص'),
                if (widget.forImport && NationalIdFormImport.eligible(_data)) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(onPressed: _returnImport,
                    icon: const Icon(Icons.playlist_add_check),
                    label: Text(widget.forFather ? 'مراجعة هوية الأب وتعبئة الحقلين' : 'مراجعة البيانات وتعبئة الاستمارة')),
                ] else if (widget.forImport)
                  const Text('لا يمكن الاستيراد قبل قراءة الهوية والاسم والرقم الوطني بنجاح.'),
                if (_data['progressPercent'] != null) ...[
                  const SizedBox(height: 8),
                  Text('تقدم مراحل العملية عند انتهائها: ${_data['progressPercent']}%'),
                  if ((int.tryParse(_data['groupsPlanned'] ?? '') ?? 0) > 0)
                    Text('تم فحص ${_data['groupsChecked']} من ${_data['groupsPlanned']} مجموعة مقررة، ونجحت قراءة ${_data['groupsRead']}.'),
                ],
                if (_data['nationalNumber'] != null) ...[
                  const SizedBox(height: 12),
                  const Text('الرقم الوطني الموحد (12 رقماً)'),
                  SelectableText(
                    _data['nationalNumber']!,
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ] else if (_data['nationalNumberStatus'] == 'SOURCE_CONFLICT')
                  const Text('يوجد اختلاف بين مصدري الرقم الوطني. تحقق من البطاقة قبل استخدام الرقم.'),
                if (!widget.forFather && (_data['dg11'] == 'OK' || _data['dg13'] == 'OK'))
                  _familyNameView(),
                if (!widget.forFather && _faceImage != null) ...[
                  const SizedBox(height: 12),
                  const Text('صورة صاحب الوثيقة من DG2 (عرض محلي فقط)'),
                  Center(
                    child: Image.memory(
                      _faceImage!,
                      height: 220,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) =>
                          const Text('تعذر عرض الصورة.'),
                    ),
                  ),
                  Text(widget.forImport ? 'تبقى الصورة محلية إلى حين تأكيد الاستيراد وحفظ الاستمارة.' : 'لا تُضمّن الصورة في أي تقرير منسوخ ولا تُرسل إلى EMIS.'),
                ],
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(color: Theme.of(context).dividerColor),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    _report(redact: widget.forImport),
                    textDirection: TextDirection.ltr,
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : () => _copyReport(),
                  icon: const Icon(Icons.copy),
                  label: const Text('نسخ تقرير التشخيص الآمن'),
                ),
                if (!widget.forImport && _data.keys.any((key) => !_diagnosticKeys.contains(key)))
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _copyReport(full: true),
                    icon: const Icon(Icons.copy_all),
                    label: const Text('نسخ البيانات كاملة (شخصية)'),
                  ),
                const Text('التقرير الآمن يخفي القيم الشخصية ويحتفظ بمراحل القراءة والأخطاء اللازمة للتشخيص.'),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
