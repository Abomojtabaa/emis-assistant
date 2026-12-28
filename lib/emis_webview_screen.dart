import 'emis_student_scan.dart';
import 'emis_options.dart';
import 'emis_page_design.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart' as android;
import 'package:webview_windows/webview_windows.dart' as win_wv;

import 'loading_data_screen.dart';
import 'emis_api_client.dart';

class EmisWebviewScreen extends StatefulWidget {
  final bool startAtLogin;
  final bool forceLegalDisclaimer;
  final List<String> rejectedTokens;
  final ValueChanged<Widget>? onSilentRestored;
  final bool skipStartupRestore;

  const EmisWebviewScreen({
    super.key,
    this.startAtLogin = false,
    this.forceLegalDisclaimer = false,
    this.rejectedTokens = const [],
    this.onSilentRestored,
    this.skipStartupRestore=false,
  });

  @override
  State<EmisWebviewScreen> createState() => _EmisWebviewScreenState();
}

class _EmisWebviewScreenState extends State<EmisWebviewScreen> {
  WebViewController? _controller;
  final win_wv.WebviewController _winController = win_wv.WebviewController();
  StreamSubscription<dynamic>? _winUrlSub;
  Timer? _scanTimer;
  bool _isLoading = true;
  bool _handoffSent = false;
  bool _webViewInitialized = false;
  bool _checkingLegalAcceptance = true;
  bool _legalAccepted = false;
  bool _validating=false,_scanInFlight=false,_windowsReady=false;
  bool _clearPending=false,_clearing=false,_resetting=false,_blocked=false;
  bool _needsLogin=false,_automaticResetUsed=false;
  bool _restoring=false;
  Timer? _restoreDeadline;
  String? _notice,_candidate;
  EmisApiClient? _candidateSession;
  final Set<String> _rejected={};
  String _normalize(String value)=>value.trim().replaceFirst(
    RegExp(r'^Bearer\s+',caseSensitive:false),'').trim();

  bool get _isWindows => Platform.isWindows;

  bool _isTrustedEmisUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.toLowerCase() == 'emis.moedu.gov.iq' &&
        (uri.port == 443 || !uri.hasPort) && uri.userInfo.isEmpty;
  }

  String get _targetUrl => widget.startAtLogin
      ? 'https://emis.moedu.gov.iq/auth/login'
      : 'https://emis.moedu.gov.iq';

  static const String _tokenScannerJs = r'''
      (function() {
        function cleanBearer(value) {
          if (!value) return null;
          var s = String(value).trim();
          if (/^Bearer\s+/i.test(s)) s = s.replace(/^Bearer\s+/i, '').trim();
          return /^ey[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(s) ? s : null;
        }

        function parseJson(value) {
          try { return JSON.parse(value); } catch (_) { return null; }
        }

        function walk(value, depth) {
          if (depth > 8 || value == null) return null;
          if (typeof value === 'string') return cleanBearer(value);
          if (typeof value !== 'object') return null;
          for (var key in value) {
            try {
              var found = walk(value[key], depth + 1);
              if (found) return found;
            } catch (_) {}
          }
          return null;
        }

        function targetedAuth() {
          var keys = ['auth', 'pinia:auth', 'auth-store'];
          for (var i = 0; i < keys.length; i++) {
            try {
              var raw = localStorage.getItem(keys[i]) || sessionStorage.getItem(keys[i]);
              if (!raw) continue;
              var obj = parseJson(raw);
              if (!obj) continue;
              var tokenObj = obj.token || obj.tokens || {};
              var access = cleanBearer(tokenObj.accessToken || obj.accessToken || obj.token);
              var refresh = tokenObj.refreshToken || obj.refreshToken || null;
              var school = obj.selectedSchoolId || obj.schoolId || null;
              if (access) {
                return {token: access, refreshToken: refresh ? String(refresh) : null, schoolId: school ? String(school) : null};
              }
            } catch (_) {}
          }
          return null;
        }



        function findSchoolId() {
          var sources = [location.href, location.pathname];
          var patterns = [
            /\/centers\/schools\/(\d+)/i,
            /[?&](?:schoolId|schoolID|school_id)=(\d+)/i
          ];
          for (var i = 0; i < sources.length; i++) {
            for (var j = 0; j < patterns.length; j++) {
              var m = String(sources[i]).match(patterns[j]);
              if (m) return m[1];
            }
          }
          try {
            var raw = localStorage.getItem('auth') || sessionStorage.getItem('auth');
            var obj = raw ? parseJson(raw) : null;
            if (obj) {
              if (obj.selectedSchoolId) return String(obj.selectedSchoolId);
              if (obj.schoolId) return String(obj.schoolId);
              var entities = obj.user && Array.isArray(obj.user.entities) ? obj.user.entities : [];
              if (entities.length === 1 && entities[0] && entities[0].id != null) return String(entities[0].id);
            }
          } catch (_) {}
          return null;
        }

        if (location.protocol !== 'https:' || location.hostname !== 'emis.moedu.gov.iq' || (location.port && location.port !== '443')) return null;
        // A redirect to /auth does not prove that persisted credentials expired.
        var auth = targetedAuth();
        var schoolId = findSchoolId() || (auth && auth.schoolId ? auth.schoolId : null);
        var payload = (auth && auth.token && schoolId) ? JSON.stringify({
          schoolId: String(schoolId),
          token: String(auth.token),
          refreshToken: auth.refreshToken ? String(auth.refreshToken) : null
        }) : null;
        if (payload && window.AuthChannel && typeof window.AuthChannel.postMessage === 'function') {
          window.AuthChannel.postMessage(payload);
        }
        return payload;
      })();
    ''';

  @override
  void initState() {
    super.initState();
    _clearPending=widget.startAtLogin;
    _automaticResetUsed=widget.startAtLogin;
    _rejected.addAll(widget.rejectedTokens.map(_normalize));
    _checkLegalAcceptance();
  }

  Future<void> _checkLegalAcceptance() async {
    final prefs = await SharedPreferences.getInstance();
    final legalRequiredAfterLogout =
        prefs.getBool('emis_legal_required_after_logout_v1') ?? false;
    final accepted = !widget.forceLegalDisclaimer &&
        !legalRequiredAfterLogout &&
        (prefs.getBool('emis_legal_disclaimer_accepted_v1') ?? false);
    if (!mounted) return;
    setState(() {
      _legalAccepted = accepted;
      _checkingLegalAcceptance = false;
    });
    if (accepted) _initializeWebView();
  }

  void _initializeWebView() {
    if (_webViewInitialized || !mounted) return;
    _webViewInitialized = true;
    if(!widget.startAtLogin && !widget.skipStartupRestore && widget.onSilentRestored==null){
      setState(()=>_restoring=true);
      _restoreDeadline=Timer(const Duration(seconds:12),(){
        if(mounted&&!_handoffSent)setState(()=>_restoring=false);
      });
    }
    if (_isWindows) {
      _initWindowsWebView();
    } else {
      _initMobileWebView();
    }
    _scanTimer ??= Timer.periodic(const Duration(milliseconds: 900), (_) {
      if (!_handoffSent) _injectTokenScanner();
    });
  }

  Future<void> _acceptLegalDisclaimer() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('emis_legal_disclaimer_accepted_v1', true);
    await prefs.remove('emis_legal_required_after_logout_v1');
    if (!mounted) return;
    setState(() {
      _legalAccepted = true;
      _checkingLegalAcceptance = false;
    });
    _initializeWebView();
  }

  Future<void> _declineLegalDisclaimer() async {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      await SystemNavigator.pop();
    }
  }

  Widget _buildLegalDisclaimer() {
    const disclaimer = '''إخلاء المسؤولية القانونية

يُعدّ هذا التطبيق برنامجاً مستقلاً وغير رسمي، ولا يتبع أو يمثل أي وزارة أو مؤسسة أو جهة حكومية أو غير حكومية، ولا يُعدّ أداة رسمية صادرة عن أي منها.

ويتحمل المستخدم وحده كامل المسؤولية القانونية عن طبيعة استخدامه للتطبيق، وعن أي تصرف أو إجراء أو استعمال غير مشروع أو مخالف للقوانين والأنظمة والتعليمات النافذة يصدر عنه باستخدام التطبيق.

ولا يتحمل المبرمج أو المطوّر أي مسؤولية قانونية أو مدنية أو جزائية عن إساءة استخدام التطبيق أو توظيفه لأغراض غير مشروعة أو مخالفة، أو عن أي نتائج أو أضرار تترتب على تصرفات المستخدم، وذلك في حدود ما يجيزه القانون.

ويُعدّ تثبيت التطبيق أو استخدامه إقراراً من المستخدم باطلاعه على هذا التنويه وموافقته على ما ورد فيه.''';
    return EmisPageScaffold(
      appBar: EmisPageAppBar(
        icon: Icons.gavel_rounded,
        automaticallyImplyLeading: false,
        title: const Text('إقرار وإخلاء المسؤولية القانونية'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: SelectableText(
                    disclaimer,
                    textAlign: TextAlign.justify,
                    style: const TextStyle(fontFamily: 'Cairo', fontSize: 16, height: 1.9),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 22),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _declineLegalDisclaimer,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        foregroundColor: Colors.red,
                      ),
                      child: const Text('أرفض'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _acceptLegalDisclaimer,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                      child: const Text('أوافق وأتابع'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _initWindowsWebView() async {
    try {
      await _winController.initialize();
      await _winController.setBackgroundColor(Colors.white);
      if (widget.startAtLogin) {
        await _winController.clearCookies();
        await _winController.clearCache();
      }
      if(!mounted)return;
      _winUrlSub = _winController.url.listen((_) {
        if (!_handoffSent) _injectTokenScanner();
      });
      await _winController.loadUrl(_targetUrl);
      _windowsReady=true;
      if (mounted) setState(() => _isLoading = false);
      _injectTokenScanner();
    } catch (e) {
      debugPrint('تعذرت تهيئة WebView على Windows.');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _initMobileWebView() async {
    if(widget.startAtLogin){
      try{await WebViewCookieManager().clearCookies();}catch(_){}
    }
    if(!mounted)return;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFFFFFFF))
      ..addJavaScriptChannel(
        'AuthChannel',
        onMessageReceived: (JavaScriptMessage message) {
          _handleAuthMessage(message.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            return _isTrustedEmisUrl(request.url)
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageStarted: (String url) {
            if (!_isTrustedEmisUrl(url)) return;
            if (mounted) setState(() => _isLoading = true);
            _injectTokenScanner();
          },
          onPageFinished: (String url) {
            if (!_isTrustedEmisUrl(url)) return;
            if (mounted) setState(() => _isLoading = false);
            _injectTokenScanner();
          },
          onUrlChange: (UrlChange change) {
            _injectTokenScanner();
          },
          onWebResourceError: (WebResourceError error) {
            if (mounted) setState(() => _isLoading = false);
          },
        ),
      )
      ..loadRequest(Uri.parse(_targetUrl));
  }

  void _rememberRejected(String token,EmisApiClient session){
    _rejected.add(token);
    try{_rejected.add(_normalize(session.authorizationFor(token)));}catch(_){}
    while(_rejected.length>12){_rejected.remove(_rejected.first);}
  }

  Future<void> _freshLogin()async{
    if(!mounted||_validating||_clearing||_resetting||_handoffSent)return;
    setState((){
      _resetting=true;_blocked=false;_needsLogin=false;_clearPending=true;
      _restoring=false;
      _restoreDeadline?.cancel();
      _notice='يرجى تسجيل الدخول مجدداً.';_isLoading=true;
    });
    _automaticResetUsed=true;
    _candidate=null;_candidateSession=null;
    EmisApiClient.resetSession(loggedOut:true);
    try{
      if(_isWindows){
        if(!_windowsReady)throw StateError('WebView2 unavailable');
        await _winController.clearCookies();
        await _winController.clearCache();
        await _winController.loadUrl('https://emis.moedu.gov.iq/auth/login');
      }else{
        await WebViewCookieManager().clearCookies();
        await _controller?.clearCache();
        await _controller?.loadRequest(Uri.parse('https://emis.moedu.gov.iq/auth/login'));
      }
    }catch(_){
      if(mounted)setState((){
        _blocked=true;_needsLogin=true;_isLoading=false;
        _notice='تعذر فتح جلسة جديدة. أعد تسجيل الدخول.';
      });
    }finally{
      _resetting=false;
      if(mounted&&!_blocked)_injectTokenScanner();
    }
  }

  // One-time cleanup on the trusted origin, not a persistent script that
  // clears every new WebView2 document (including successful login pages).
  Future<void> _clearOriginStorage()async{
    if(_clearing||!_clearPending||!mounted)return;
    _clearing=true;
    try{
      const script=r'''
        (function(){
          if(location.protocol!=='https:'||location.hostname!=='emis.moedu.gov.iq'||
              (location.port&&location.port!=='443'))return false;
          try{localStorage.clear();sessionStorage.clear();return true;}
          catch(_){return false;}
        })();
      ''';
      final result=_isWindows?await _winController.executeScript(script):
        await _controller?.runJavaScriptReturningResult(script);
      if(!mounted)return;
      if(result!=true&&result.toString().trim()!='true')return;
      _clearPending=false;
      if(_isWindows){
        await _winController.loadUrl('https://emis.moedu.gov.iq/auth/login');
      }else{
        await _controller?.loadRequest(Uri.parse('https://emis.moedu.gov.iq/auth/login'));
      }
      if(mounted)setState(()=>_isLoading=false);
    }catch(_){
      if(mounted)setState((){
        _blocked=true;_needsLogin=true;_isLoading=false;
        _notice='تعذر تنظيف الجلسة السابقة. أعد تسجيل الدخول.';
      });
    }finally{_clearing=false;}
  }

  Future<void> _handleAuthMessage(String raw)async{
    if(_handoffSent||_validating||_blocked||_clearPending||_clearing||
        _resetting||!mounted||raw.trim().isEmpty)return;
    try{
      final decoded=jsonDecode(raw);
      final data=decoded is String?jsonDecode(decoded):decoded;
      if(data is! Map)return;
      final schoolId=data['schoolId']?.toString().trim();
      final token=_normalize(data['token']?.toString()??'');
      final refreshToken=data['refreshToken']?.toString().trim();
      if(schoolId==null||(int.tryParse(schoolId)??0)<=0||token.isEmpty)return;
      if(_rejected.contains(token)){
        setState((){
          _blocked=true;_needsLogin=true;_isLoading=false;
          _notice='تم رفض هذه الجلسة سابقاً. يرجى إعادة تسجيل الدخول.';
        });
        if(!_automaticResetUsed && widget.onSilentRestored==null)await _freshLogin();
        return;
      }
      setState((){_validating=true;_notice='جاري التحقق من صلاحية الجلسة...';});
      if(_candidate!=token||_candidateSession==null||
          !identical(_candidateSession,EmisApiClient.shared)){
        EmisApiClient.resetSession(token:token,refreshToken:refreshToken);
        _candidate=token;_candidateSession=EmisApiClient.shared;
      }
      final session=_candidateSession!;
      final check=await session.verifyLogin();
      if(!mounted||!identical(session,EmisApiClient.shared))return;
      if(check.status!=EmisLoginStatus.valid){
        final rejected=check.status==EmisLoginStatus.rejected;
        if(rejected){
          _rememberRejected(token,session);
          EmisApiClient.resetSession(loggedOut:true);
          _candidateSession=null;_candidate=null;
        }
        setState((){
          _validating=false;_blocked=true;_needsLogin=rejected;_isLoading=false;
          _restoring=false;
          _restoreDeadline?.cancel();
          _notice=switch(check.status){
            EmisLoginStatus.rejected=>'انتهت الجلسة. يرجى إعادة تسجيل الدخول.',
            EmisLoginStatus.forbidden=>'رفض EMIS الصلاحية (403). تحقق من صلاحيات الحساب.',
            _=>'تعذر التحقق من الجلسة. تحقق من الاتصال ثم اضغط تحديث.',
          };
        });
        if(rejected&&!_automaticResetUsed&&widget.onSilentRestored==null)await _freshLogin();
        return;
      }
      _handoffSent=true;
      _restoreDeadline?.cancel();
      _scanTimer?.cancel();
      final next=LoadingDataScreen(token:token,schoolId:schoolId,
        refreshToken:refreshToken,verifiedUserProfile:check.profile);
      if(widget.onSilentRestored!=null){
        widget.onSilentRestored!(next);
      }else{
        Navigator.pushReplacement(context,MaterialPageRoute(builder:(_)=>next));
      }
    }catch(_){
      if(mounted&&_validating&&!_handoffSent)setState((){
        _blocked=true;_isLoading=false;
        _notice='تعذر التحقق من الجلسة. اضغط تحديث للمحاولة.';
      });
    }finally{
      if(mounted&&_validating&&!_handoffSent)setState(()=>_validating=false);
    }
  }

  Future<void> _injectTokenScanner()async{
    if(!mounted||_handoffSent||_validating||_blocked||_resetting||
        _scanInFlight||(_isWindows&&!_windowsReady))return;
    _scanInFlight=true;
    try{
      if(_clearPending){await _clearOriginStorage();return;}
      if(_isWindows){
        final result=await _winController.executeScript(_tokenScannerJs);
        if(result!=null&&result.toString().trim().isNotEmpty){
          await _handleAuthMessage(result.toString());
        }
      }else{
        await _controller?.runJavaScript(_tokenScannerJs);
      }
    }catch(_){
      // Navigation may be in progress. Never hand off an unverified token.
    }finally{_scanInFlight=false;}
  }

  @override
  void dispose() {
    _restoreDeadline?.cancel();
    _scanTimer?.cancel();
    _winUrlSub?.cancel();
    if (_isWindows) {
      unawaited(_winController.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingLegalAcceptance) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_legalAccepted) return _buildLegalDisclaimer();
    return Scaffold(
      appBar: EmisPageAppBar(
        icon: Icons.lock_outline,
        forceDark: true,
        title: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'تسجيل الدخول إلى نظام EMIS',
              style: TextStyle(fontFamily: 'Cairo', 
                fontWeight: FontWeight.bold,
                color: Colors.white,
                fontSize: 15,
              ),
            ),
            SizedBox(height: 2),
            Text(
              'تطبيق مساعد مستقل غير تابع لوزارة التربية',
              style: TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontWeight: FontWeight.w700, fontSize: 10),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            tooltip:'تحديث والتحقق من الجلسة',
            onPressed:_validating||_clearing||_resetting||_handoffSent?null:()async{
              if(_needsLogin){await _freshLogin();return;}
              setState((){_blocked=false;_notice=null;});
              try{
                if(_candidateSession!=null||_clearPending){await _injectTokenScanner();}
                else if(_isWindows&&_windowsReady){await _winController.reload();}
                else{await _controller?.reload();}
              }catch(_){
                if(mounted)setState(()=>_notice='تعذر تحديث صفحة الدخول.');
              }
            },
          ),
        ],
      ),
      body: Column(children:[
        if(_notice!=null)Padding(padding:const EdgeInsets.all(12),child:Column(children:[
          Text(_notice!,textAlign:TextAlign.center),
          if(_blocked)TextButton(onPressed:_validating||_clearing||_resetting?null:_freshLogin,
            child:const Text('إعادة تسجيل الدخول')),
        ])),
        Expanded(child:Stack(
        children: [
          if (_isWindows)
            _winController.value.isInitialized
                ? win_wv.Webview(_winController)
                : const SizedBox.shrink()
          else if (_controller != null)
            WebViewWidget(controller: _controller!),
          if (_isLoading||_validating) const Center(child: CircularProgressIndicator()),
          if(_restoring||_validating) Positioned.fill(child:ColoredBox(
            color:Theme.of(context).scaffoldBackgroundColor,
            child:Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
              const CircularProgressIndicator(),
              const SizedBox(height:16),
              Text(_validating?'جاري التحقق من صلاحية الجلسة...':'جاري البحث عن الجلسة السابقة...'),
            ])),
          )),
        ],
      )),
      ]),
    );
  }
}

// Keep the notebook separate from the EMIS login token scanner.
enum NotebookPage {
  login('تسجيل الدخول', 'https://edustd.ur.gov.iq/login'),
  students('الطلاب', 'https://edustd.ur.gov.iq/studentssch'),
  staff('كادر المدرسة', 'https://edustd.ur.gov.iq/teachers');

  const NotebookPage(this.label, this.url);
  final String label;
  final String url;

  static const _browser = MethodChannel('emis.notebook');

  static Future<bool> openBrowser() async {
    try {
      return await _browser.invokeMethod<bool>('openLogin') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static String decodeResult(Object? result) {
    // Android wraps the JS string in JSON. WebView2 may have decoded it already.
    dynamic value = result;
    for (var i = 0; i < 2 && value is String; i++) {
      value = jsonDecode(value);
    }
    if (value is Map && value['value'] is String) return value['value'] as String;
    throw const FormatException('Invalid notebook response');
  }

  // The official login POST can return an HTTP Location for the site
  // root. Upgrade that exact redirect locally before issuing a GET.
  static Uri? secureLanding(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http' || uri.host != 'edustd.ur.gov.iq' ||
        uri.port != 80 || uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
        (uri.path != '/' && uri.path.isNotEmpty)) return null;
    return Uri.https('edustd.ur.gov.iq', '/');
  }

  static bool allows(String url) {
    final uri = Uri.tryParse(url);
    return uri != null && uri.scheme == 'https' && uri.port == 443 &&
        uri.userInfo.isEmpty &&
        values.any((page) => Uri.parse(page.url).host == uri.host);
  }
}

class NotebookScreen extends StatefulWidget {
  const NotebookScreen({
    super.key, required this.token, required this.schoolId, required this.schoolName,
  });
  final String token, schoolId, schoolName;

  static List<Map<String, dynamic>> supportedStages(List<Map<String, dynamic>> stages) =>
      stages.where((item) => gradeOf(geoOptionLabel(item)) != 0).toList();

  static int gradeOf(String label) {
    final name = EmisOptions.norm(label).replaceFirst(RegExp(r'^الصف\s+'), '');
    if (name.contains('ابتدائي')) return 0;
    if (RegExp(r'^(الثالث|3|٣)(\s|$)').hasMatch(name) &&
        !name.contains('اعدادي')) return 3;
    if (RegExp(r'^(السادس|6|٦)(\s|$)').hasMatch(name) &&
        !name.contains('متوسط') && !name.contains('ادبي')) return 6;
    return 0;
  }

  static List<String> studentRow(Map<String, dynamic> detail, int grade) {
    final date = (detail['dateOfBirth'] ?? '').toString().trim();
    return [
      for (final key in const ['name', 'fatherName', 'grandFatherName',
          'fathersGrandFatherName', 'motherName', 'mothersFatherName'])
        (detail[key] ?? '').toString().trim(),
      RegExp(r'^[12]\d{3}(?=$|[-/T])').stringMatch(date) ?? '',
      grade == 3 ? 'الثالث متوسط' : 'السادس إعدادي',
      (detail['_classRoomName'] ?? detail['classRoomName'] ?? '').toString().trim(),
    ];
  }

  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends State<NotebookScreen> {
  final _win = win_wv.WebviewController();
  WebViewController? _mobile;
  bool _ready = false;
  bool _working = false;
  String? _error;
  bool _loadingPage = true;
  bool _timedOut = false;
  int _loadProgress = 0;
  bool _pageFinished = false;
  String _probe = '';
  String? _documentUrl;
  bool _plain = false;
  Timer? _deadline;
  int _generation = 0;

  void _beginPage() {
    if (!mounted) return;
    _generation++;
    _timedOut = false;
    _loadProgress = 0;
    _pageFinished = false;
    _probe = '';
    _deadline?.cancel();
    setState(() {
      _error = null;
      _loadingPage = true;
    });
    _deadline = Timer(const Duration(seconds: 25), () {
      _timedOut = true;
      final reason = _probe == 'bridge'
          ? 'تعذّر فحص الصفحة داخل المتصفح المدمج.'
          : _pageFinished
              ? 'انتهى تحميل الموقع دون ظهور محتوى الصفحة.'
              : 'لم يكتمل تحميل الدفتر داخل التطبيق ($_loadProgress٪).';
      _pageError(reason);
    });
  }

  void _pageError(String message) {
    if (!mounted) return;
    _deadline?.cancel();
    setState(() {
      _error = message;
      _loadingPage = false;
    });
  }

  Future<void> _openBrowser() async {
    if (await NotebookPage.openBrowser() || !mounted) return;
    _message('تعذّر فتح المتصفح. افتح ${NotebookPage.login.url}');
  }

  final _number = TextEditingController();
  final _pin = TextEditingController();
  bool _login = Platform.isAndroid;
  String? _loginError;

  void _returnToForm(String? message) {
    _timer?.cancel();
    _deadline?.cancel();
    _generation++;
    _mobile = null;
    setState(() {
      _login = true;
      _ready = false;
      _loginError = message;
      _path = '/login';
      _selected = null;
      _error = null;
    });
  }

  Future<void> _submitLogin() async {
    if (_working) return;
    String normalized(String input) => input.trim().replaceAllMapped(
      RegExp('[٠-٩۰-۹]'), (m) => (m[0]!.codeUnitAt(0) % 16).toString(),
    );
    final number = normalized(_number.text);
    final pin = normalized(_pin.text);
    if (number.isEmpty || !RegExp(r'^\d{6}$').hasMatch(pin)) {
      setState(() => _loginError = 'أدخل رقم المستخدم والرمز السري المكوّن من 6 أرقام.');
      return;
    }
    FocusScope.of(context).unfocus();
    _pin.clear();
    setState(() {
      _working = true;
      _loginError = null;
    });
    try {
      final cookies = await EmisApiClient.notebookLogin(number, pin);
      if (!mounted) return;
      if (cookies.isEmpty) {
        setState(() => _loginError = 'لم يقبل الموقع بيانات الدخول. تحقق من الرقم واستخدم رمزاً جديداً.');
        return;
      }
      final ok = await NotebookPage._browser.invokeMethod<bool>('installSession', cookies);
      if (!mounted) return;
      if (ok != true) throw const HttpException('session');
      setState(() => _login = false);
      await _start();
    } catch (error) {
      if (!mounted) return;
      setState(() => _loginError = error is HttpException && error.message == '403'
          ? 'رفض موقع الدفتر الاتصال (403).'
          : error is TimeoutException || error is SocketException
              ? 'تعذّر الاتصال بموقع الدفتر. حاول مجدداً برمز جديد.'
              : 'تعذّر تأكيد جلسة الدفتر. حاول مجدداً برمز جديد.');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Widget _loginForm(bool dark) {
    return SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 450),
        padding: const EdgeInsets.all(22),
        decoration: EmisDesign.panelDecoration(dark),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.menu_book_rounded, size: 48, color: EmisDesign.purple),
          const SizedBox(height: 12),
          Text('تسجيل الدخول', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 24),
          TextField(
            controller: _number, enabled: !_working,
            keyboardType: TextInputType.number, textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'رقم المستخدم',
              prefixIcon: Icon(Icons.person_outline_rounded)),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _pin, enabled: !_working, obscureText: true,
            autocorrect: false, enableSuggestions: false,
            keyboardType: TextInputType.number, textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitLogin(),
            decoration: const InputDecoration(labelText: 'الرمز السري',
              helperText: 'رمز من 6 أرقام من تطبيق المدرسة',
              prefixIcon: Icon(Icons.lock_outline_rounded)),
          ),
          if (_loginError != null) Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_loginError!, style: TextStyle(fontFamily: 'Cairo',
              color: Theme.of(context).colorScheme.error)),
          ),
          const SizedBox(height: 20),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: _working ? null : _submitLogin,
            icon: const Icon(Icons.login_rounded),
            label: Text(_working ? 'جارٍ التحقق…' : 'تسجيل الدخول'),
          )),
          if (_working) const LinearProgressIndicator(),
        ]),
      ),
    )));
  }

  Future<void> _retryPage() async {
    _plain = true;
    if (!_ready || Platform.isAndroid) {
      // A stalled Android WebView may never complete even its JS calls.
      // Retire the old controller without clearing cookies shared with EMIS.
      _timer?.cancel();
      _mobile = null;
      _ready = false;
      _path = '/login';
      _selected = null;
      _beginPage();
      await _start();
      return;
    }
    await _open(NotebookPage.login);
  }

  Widget _browser() {
    if (!_ready) return const Center(child: CircularProgressIndicator());
    if (Platform.isWindows) return win_wv.Webview(_win);
    // Start with the same widget used for the main EMIS login. If the
    // user retries, use Android hybrid composition with a new controller.
    if (Platform.isAndroid && _plain) {
      return WebViewWidget.fromPlatformCreationParams(
        params: android.AndroidWebViewWidgetCreationParams(
          controller: _mobile!.platform,
          layoutDirection: TextDirection.rtl,
          displayWithHybridComposition: true,
        ),
      );
    }
    return WebViewWidget(controller: _mobile!);
  }

  static const _students = "location.origin==='https://edustd.ur.gov.iq' && "
      "['/studentssch','/studentssch/'].includes(location.pathname)";
  Timer? _timer;
  int? _checkingGeneration;
  String _path = '/login';
  String? _selected;
  String? _css;
  List<Map<String, dynamic>> _stages = [];
  bool _loadingStages = false;
  bool _catalogFailed = false;
  bool get _signedInPage => const {
    '/', '/studentssch', '/studentssch/', '/teachers', '/teachers/',
  }.contains(_path);

  Future<void> _refreshStages() async {
    if (_loadingStages) return;
    setState(() {
      _loadingStages = true;
      _selected = null;
      _catalogFailed = false;
    });
    try {
      final stages = await EmisStudentScan(
        schoolId: widget.schoolId, token: widget.token,
      ).academicStages();
      if (mounted) setState(() => _stages = NotebookScreen.supportedStages(stages));
    } catch (_) {
      if (mounted) setState(() => _catalogFailed = true);
    } finally {
      if (mounted) setState(() => _loadingStages = false);
    }
  }

  // Blazor can change routes without a full navigation. Never read form
  // values or page text. Do not wait on unrelated stylesheets or images.
  static const _pageProbe = r'''(() => {
    if (location.origin !== 'https://edustd.ur.gov.iq') return 'waiting';
    if (document.title.trim() === 'Access Restricted') return 'restricted';
    if (!document.body) return 'waiting';
    const visible = el => el && el.getClientRects().length > 0 &&
        getComputedStyle(el).visibility !== 'hidden';
    const login = document.querySelector('.login-container form, form[action*="/login"], form input[type="password"]');
    if (visible(login)) return '/login';
    const content = document.querySelector('main, article, [role="main"]') || document.body;
    if (!visible(content) || !content.querySelector('h1,h2,form,button,a,table,input:not([type="hidden"]),[role="alert"]')) {
      return 'empty';
    }
    return location.pathname.toLowerCase();
  })()''';

  Future<void> _syncPage() async {
    if (!mounted || !_ready || _checkingGeneration == _generation ||
        (_error != null && !_timedOut)) return;
    final generation = _generation;
    _checkingGeneration = generation;
    try {
      final mode = Theme.of(context).brightness.name;
      final path = await _evaluate(_pageProbe).timeout(const Duration(seconds: 4));
      if (!mounted || generation != _generation || (_error != null && !_timedOut)) return;
      _probe = path;
      if (path == 'waiting' || path == 'empty') return;
      if (path == 'restricted') {
        _pageError('رفض الموقع الوصول من المتصفح المدمج. راجع تفاصيل الرفض أدناه.');
        return;
      }
      if (_loadingPage || _error != null) {
        _deadline?.cancel();
        setState(() {
          _loadingPage = false;
          _error = null;
        });
      }
      if (Platform.isAndroid && (path == '/login' || path == '/login/')) {
        _returnToForm('انتهت جلسة الدفتر. سجّل الدخول مجدداً.');
        return;
      }
      if (_path != path) {
        final wasLogin = !_signedInPage;
        setState(() {
          _path = path;
          if (!_signedInPage) _selected = null;
        });
        if (wasLogin && _signedInPage) unawaited(_refreshStages());
      }
      if (_plain) return;
      final style = await _evaluate('''(() => {
        if(location.origin!=='https://edustd.ur.gov.iq' || !document.head) return '';
        document.documentElement.dataset.notebook='$mode';
        return document.getElementById('emis-theme') ? 'ok' : 'style';
      })()''');
      if (style == 'style') {
        // The site already supplies Cairo and disallows data: web fonts.
        _css ??= await rootBundle.loadString('assets/notebook/theme.css');
        if (!mounted || generation != _generation || _plain) return;
        await _evaluate('''(() => {
          if(location.origin!=='https://edustd.ur.gov.iq') return '';
          const style=document.createElement('style');
          style.id='emis-theme';
          style.textContent=${jsonEncode(_css)};
          document.head.append(style);
          return 'ok';
        })()''');
        return;
      }
    } catch (_) {
      if (mounted && generation == _generation && _loadingPage) _probe = 'bridge';
    } finally {
      if (_checkingGeneration == generation) _checkingGeneration = null;
    }
  }

  String _progress = '';

  @override
  void initState() {
    super.initState();
    if (!_login) _start();
  }

  Future<void> _start() async {
    try {
      if (Platform.isWindows) {
        await _win.initialize();
        if (!mounted) {
          await _win.dispose();
          return;
        }
      } else {
        final controller = WebViewController();
        _mobile = controller;
        await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
        await controller.setNavigationDelegate(NavigationDelegate(
          onProgress: (progress) {
            if (_mobile == controller && mounted && _loadingPage && _loadProgress != progress) {
              setState(() => _loadProgress = progress);
            }
          },
          onPageStarted: (url) {
            if (_mobile != controller || !mounted) return;
            _documentUrl = url;
            _beginPage();
          },
          onPageFinished: (url) {
            if (_mobile != controller || !mounted || !NotebookPage.allows(url)) return;
            _pageFinished = true;
            unawaited(_syncPage());
          },
          onWebResourceError: (error) {
            if (_mobile != controller || !mounted) return;
            if (error.isForMainFrame == true && error.errorCode != -999) {
              _pageError('تعذر تحميل الدفتر. رمز المتصفح ${error.errorCode}');
            }
          },
          onHttpError: (error) {
            if (_mobile != controller || !mounted) return;
            final status = error.response?.statusCode;
            final uri = error.request?.uri;
            if (uri != null && uri.toString() == _documentUrl && status != null && status >= 400) {
              _pageError(status == 403
                  ? 'رفض الموقع الوصول (403). راجع تفاصيل الرفض أدناه أو جرّب شبكة أخرى.'
                  : 'أعاد موقع الدفتر خطأ HTTP $status.');
            }
          },
          onNavigationRequest: (request) {
            if (_mobile != controller || !mounted) return NavigationDecision.prevent;
            if (!request.isMainFrame || NotebookPage.allows(request.url)) {
              return NavigationDecision.navigate;
            }
            final landing = NotebookPage.secureLanding(request.url);
            if (landing != null) {
              unawaited(controller.loadRequest(landing));
            } else {
              _pageError('أوقف التطبيق التحويل إلى عنوان غير معتمد.');
            }
            return NavigationDecision.prevent;
          },
        ));
      }
      if (!mounted) return;
      setState(() => _ready = true);
      // Attach the platform view before navigating on Android.
      if (Platform.isAndroid) await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      _timer?.cancel();
      _timer = Timer.periodic(
        const Duration(milliseconds: 650), (_) => _syncPage(),
      );
      await _open(Platform.isAndroid ? NotebookPage.students : NotebookPage.login);
    } catch (_) {
      _pageError('تعذرت تهيئة المتصفح المدمج. تحقق من تحديث Android System WebView.');
    }
  }

  @override
  void dispose() {
    _number.dispose();
    _pin.dispose();
    _timer?.cancel();
    _deadline?.cancel();
    if (_ready && Platform.isWindows) _win.dispose();
    super.dispose();
  }

  Future<void> _open(NotebookPage page) async {
    _beginPage();
    _documentUrl = page.url;
    if (Platform.isWindows) {
      await _win.loadUrl(page.url);
    } else {
      await _mobile!.loadRequest(Uri.parse(page.url));
    }
  }

  Future<String> _evaluate(String expression) async {
    final script = 'JSON.stringify({value: ($expression)})';
    final Object? result = Platform.isWindows
        ? await _win.executeScript(script)
        : await _mobile!.runJavaScriptReturningResult(script);
    return NotebookPage.decodeResult(result);
  }

  Future<void> _switchPage(NotebookPage page) async {
    final state = await _evaluate(
      "window.emisNotebookBusy?.() ? 'busy' : 'ready'",
    );
    if (state == 'busy') {
      _message('انتظر اكتمال النقل أو أنهِ الدفعة قبل تغيير الصفحة.');
      return;
    }
    if (mounted) await _open(page);
  }

  Future<void> _loadGrade() async {
    final id = _selected;
    if (id == null) return;
    final stages = _stages;
    final stage = stages.singleWhere((item) => geoOptionId(item) == id);
    final grade = NotebookScreen.gradeOf(geoOptionLabel(stage));
    const check = "($_students) ? (window.emisNotebookBusy?.() ? 'busy' : 'ok') : 'wrong'";
    if (await _evaluate(check) == 'wrong') {
      if (!mounted) return;
      await _open(NotebookPage.students);
      for (var attempt = 0; attempt < 40 && mounted; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!mounted) return;
        try {
          if (await _evaluate("($_students) && document.readyState==='complete' ? 'ok' : ''") == 'ok') break;
        } catch (_) {
          // Navigation is still in progress.
        }
      }
    }
    if (!mounted) return;
    final state = await _evaluate(check);
    if (state != 'ok') {
      _message(state == 'busy' ? 'أنه الدفعة الحالية أولاً.' : 'سجّل الدخول وافتح صفحة الطلاب أولاً.');
      return;
    }
    final scanner = EmisStudentScan(schoolId: widget.schoolId, token: widget.token);
    final records = await scanner.scan(
      scope: StudentScanScope.fromCatalogs(
        stageId: id, roomId: '', stages: stages, rooms: const [],
      ),
      cancelled: () => !mounted,
      onProgress: (done, total) {
        if (mounted) setState(() => _progress = 'جلب بيانات الطلاب $done / $total');
      },
    );
    if (!mounted) return;
    if (records.isEmpty) {
      _message('لا يوجد طلاب في الصف المحدد.');
      return;
    }
    if (records.any((row) => row['schoolId']?.toString() != widget.schoolId ||
        NotebookScreen.gradeOf(row['_stageName'].toString()) != grade)) {
      _message('تعذّر التحقق من مدرسة أو صف أحد الطلاب. لم تُنقل البيانات.');
      return;
    }
    if (_selected != id || !_signedInPage) {
      _message('تغيّر الاختيار أو انتهت الجلسة. أعد الجلب.');
      return;
    }
    final rows = records.map((row) => NotebookScreen.studentRow(row, grade)).toList();
    final app = await rootBundle.loadString('assets/notebook/app.js');
    if (!mounted) return;
    final result = await _evaluate('''(() => {
      if (!($_students)) return 'wrong';
      $app
      return window.emisNotebookImport(${jsonEncode(rows)});
    })()''');
    if (result != 'ok') {
      _message(result == 'duplicate'
          ? 'توجد سجلات متطابقة. راجع بيانات الصف في EMIS قبل النقل.'
          : 'تغيّرت الصفحة أو بدأت دفعة أخرى. لم يتم الجلب.');
    }
  }

  void _message(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await action();
    } catch (_) {
      _message('تعذّر تنفيذ العملية. تحقق من الاتصال وتسجيل الدخول في النظامين.');
    } finally {
      if (mounted) setState(() {
        _working = false;
        _progress = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (_login) {
      return EmisPageScaffold(
        appBar: const EmisPageAppBar(title: Text('الدفتر الإلكتروني'), icon: Icons.menu_book_rounded),
        body: _loginForm(dark),
      );
    }
    final showPicker = _signedInPage && !_path.startsWith('/teachers');
    return EmisPageScaffold(
      appBar: EmisPageAppBar(
        title: const Text('الدفتر الإلكتروني'),
        icon: Icons.menu_book_rounded,
        actions: [
          if (Platform.isAndroid && !_signedInPage)
            IconButton(
              tooltip: 'فتح الدفتر في متصفح الهاتف',
              onPressed: _openBrowser,
              icon: const Icon(Icons.open_in_browser_rounded),
            ),
          if (!_signedInPage && _ready)
            IconButton(
              tooltip: 'إعادة تحميل الدفتر',
              onPressed: _working ? null : () => _run(_retryPage),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(child: Column(children: [
        if (_signedInPage && MediaQuery.viewInsetsOf(context).bottom == 0)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .38),
            child: SingleChildScrollView(child: Container(
              constraints: const BoxConstraints(maxWidth: 720),
              margin: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              padding: const EdgeInsets.all(14),
              decoration: EmisDesign.panelDecoration(dark),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  const Icon(Icons.school_outlined, color: EmisDesign.purple),
                  const SizedBox(width: 8),
                  Expanded(child: Text(widget.schoolName, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800))),
                  if (showPicker) IconButton(
                    tooltip: 'تحديث الصفوف',
                    onPressed: _working || _loadingStages ? null : _refreshStages,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ]),
                Row(children: [
                  for (final page in [NotebookPage.students, NotebookPage.staff])
                    Expanded(child: TextButton.icon(
                      onPressed: _working ? null : () => _run(() => _switchPage(page)),
                      icon: Icon(page == NotebookPage.students ? Icons.groups_outlined : Icons.badge_outlined),
                      label: Text(page.label, style: const TextStyle(fontFamily: 'Cairo')),
                    )),
                ]),
                if (showPicker) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    key: ValueKey(_selected),
                    initialValue: _selected,
                    decoration: const InputDecoration(
                      labelText: 'الصف الدراسي', border: OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(14))),
                    ),
                    hint: Text(_loadingStages ? 'جارٍ تحميل الصفوف…' :
                        _catalogFailed ? 'تعذر التحميل، اضغط تحديث' :
                        _stages.isEmpty ? 'لا توجد صفوف متوافقة' : 'اختر الصف الدراسي'),
                    items: [for (final item in _stages)
                      DropdownMenuItem(value: geoOptionId(item),
                        child: Text(geoOptionLabel(item), overflow: TextOverflow.ellipsis))],
                    onChanged: _working || _loadingStages ? null :
                        (value) => setState(() => _selected = value),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(width: double.infinity, child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7E22CE),
                      minimumSize: const Size(0, 46)),
                    onPressed: _selected == null || _working ? null : () => _run(_loadGrade),
                    icon: const Icon(Icons.group_add_outlined),
                    label: Text(_progress.isEmpty ? 'جلب طلاب الصف المختار' : _progress,
                      style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700)),
                  )),
                  const Text('الصفوف المدعومة: الثالث المتوسط والسادس العلمي',
                    style: TextStyle(fontFamily: 'Cairo', fontSize: 11)),
                ],
              ]),
            )),
          ),
        if (_working || _loadingPage)
          LinearProgressIndicator(
            value: _working || _loadProgress <= 0 || _loadProgress >= 100
                ? null : _loadProgress / 100,
          ),
        if (_error != null)
          Flexible(
            child: Material(
              color: Theme.of(context).colorScheme.errorContainer,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(children: [
                  Text(_error!, textAlign: TextAlign.center, style: TextStyle(
                    fontFamily: 'Cairo',
                    color: Theme.of(context).colorScheme.onErrorContainer)),
                  TextButton.icon(
                    onPressed: _working ? null : () => _run(_retryPage),
                    icon: const Icon(Icons.refresh),
                    label: const Text('إعادة المحاولة داخل التطبيق'),
                  ),
                  if (Platform.isAndroid) ...[
                    FilledButton.icon(
                      onPressed: _openBrowser,
                      icon: const Icon(Icons.open_in_browser_rounded),
                      label: const Text('فتح في متصفح الهاتف'),
                    ),
                    const SizedBox(height: 6),
                    Text('جلسة المتصفح منفصلة. جلب الطلاب متاح داخل التطبيق فقط.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: 'Cairo', fontSize: 12,
                        color: Theme.of(context).colorScheme.onErrorContainer)),
                  ],
                ]),
              ),
            ),
          ),
        Expanded(child: _ready || _error == null ? _browser() : const SizedBox.shrink()),
      ])),
    );
  }
}
