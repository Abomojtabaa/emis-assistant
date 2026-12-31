import 'emis_student_scan.dart';
import 'emis_options.dart';
import 'emis_page_design.dart';
import 'notebook_native_panel.dart';
import 'timetable_export.dart';
import 'emis_file_storage.dart';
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

  /// A route or redirect alone cannot establish an authenticated session.
  static bool authenticatedProbe(String value) => const {
    'auth:/', 'auth:/studentssch', 'auth:/studentssch/',
    'auth:/teachers', 'auth:/teachers/',
  }.contains(value);

  static bool isLoginUrl(String url) {
    if (!allows(url)) return false;
    final path = Uri.parse(url).path.toLowerCase();
    return path == '/login' || path == '/login/';
  }

  // No arbitrary URL, response text, credentials or server identifiers in logs.
  static const diagnosticEvents = {
    'initialize', 'page-started', 'page-finished', 'login-page',
    'authenticated', 'expired', 'forbidden', 'http-error', 'network-error',
    'timeout', 'blocked', 'bridge-error', 'retry',
    'controller-ready', 'navigation-requested', 'progress-100',
    'login-dom-visible', 'login-dom-hidden', 'empty-dom', 'other-dom',
    'untrusted-document', 'texture-rendering', 'hybrid-rendering', 'render-retry',
    'dom-timeout', 'dom-probe-failed',
  };

  static String decodeResult(Object? result) {
    // Android wraps the JS string in JSON. WebView2 may have decoded it already.
    dynamic value = result;
    for (var i = 0; i < 2 && value is String; i++) {
      value = jsonDecode(value);
    }
    if (value is Map && value['value'] is String) return value['value'] as String;
    throw const FormatException('Invalid notebook response');
  }

  // The server can emit legacy HTTP redirects. Upgrade only the trusted
  // root/login routes locally; never transmit a cleartext request or
  // accept arbitrary return URLs.
  static Uri? secureLanding(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http' || uri.host != 'edustd.ur.gov.iq' ||
        uri.port != 80 || uri.userInfo.isNotEmpty || uri.hasFragment) return null;
    if ((uri.path == '/' || uri.path.isEmpty) && !uri.hasQuery) {
      return Uri.https('edustd.ur.gov.iq', '/');
    }
    if (uri.path != '/login' && uri.path != '/login/') return null;
    if (!uri.hasQuery) return Uri.https('edustd.ur.gov.iq', uri.path);
    final query = uri.queryParametersAll;
    if (query.length != 1) return null;
    final entry = query.entries.single;
    if (entry.key.toLowerCase() != 'returnurl' || entry.value.length != 1 ||
        !const {'/', '/studentssch', '/studentssch/', '/teachers', '/teachers/'}
            .contains(entry.value.single)) return null;
    return Uri.https('edustd.ur.gov.iq', uri.path, {entry.key: entry.value.single});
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

  static List<Map<String, dynamic>> supportedStages(List<Map<String, dynamic>> stages,
      {String schoolName = ''}) => stages.where((item) =>
          gradeOf(geoOptionLabel(item), schoolName: schoolName) != 0).toList();

  static int gradeOf(String label, {String schoolName = ''}) {
    final name = EmisOptions.norm(label).replaceFirst(RegExp(r'^(الصف|المرحله|صف|مرحله)\s+'), '');
    final third = RegExp(r'^(الثالث|الثالثه|ثالث|ثالثه|3|٣|۳)(\s|$)').hasMatch(name);
    final sixth = RegExp(r'^(السادس|السادسه|سادس|سادسه|6|٦|۶)(\s|$)').hasMatch(name);
    final fifth = RegExp(r'^(الخامس|الخامسه|خامس|خامسه|5|٥|۵)(\s|$)').hasMatch(name);
    final vocational = RegExp(r'مهني|صناع|زراع|تجار|فنون|حاسوب|سياح|فندق|تطبيق').hasMatch(name);
    if (sixth && !name.contains('متوسط')) return 6;
    if (third && !name.contains('ابتدائي') &&
        (vocational || !name.contains('اعدادي'))) return 3;
    if (fifth && (name.contains('فنون') || EmisOptions.norm(schoolName).contains('فنون'))) return 5;
    if (RegExp(r'منتهي|نهائي|تخرج').hasMatch(name)) return 1;
    return 0;
  }

  static List<String> studentRow(Map<String, dynamic> detail, String stageLabel) {
    final date = (detail['dateOfBirth'] ?? '').toString().trim();
    String label(List<String> keys) {
      for (final key in keys) {
        final raw = detail[key];
        final value = raw is Map ? geoOptionLabel(raw) : (raw ?? '').toString().trim();
        if (value.isNotEmpty && !RegExp(r'^\d+$').hasMatch(value)) return value;
      }
      return '';
    }
    return [
      for (final key in const ['name', 'fatherName', 'grandFatherName',
          'fathersGrandFatherName', 'motherName', 'mothersFatherName'])
        (detail[key] ?? '').toString().trim(),
      RegExp(r'^[12]\d{3}(?=$|[-/T])').stringMatch(date) ?? '',
      stageLabel,
      (detail['_classRoomName'] ?? detail['classRoomName'] ?? '').toString().trim(),
      label(['genderName', 'gender', 'sexName']),
      label(['nationalityName', 'nationality']),
      label(['religionName', 'religion']),
      label(['studyLanguageName', 'studyLanguage']),
    ];
  }

  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends State<NotebookScreen> with WidgetsBindingObserver {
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
  bool _starting = false;
  bool _hybrid = false;
  bool _reportedDomTimeout = false;
  int? _finishedAt;
  String? _displayNotice;
  String _lastDom = '';
  int _progressLogged = -1;
  bool _windowsInitialized = false;
  StreamSubscription<String>? _winUrlSub;
  StreamSubscription<win_wv.LoadingState>? _winLoadSub;
  final _diagnostics = <String>[];
  final _clock = Stopwatch()..start();

  void _record(String event) {
    if (!NotebookPage.diagnosticEvents.contains(event)) return;
    if (_diagnostics.length >= 60) _diagnostics.removeAt(0);
    _diagnostics.add('${_clock.elapsedMilliseconds}ms  $event');
  }

  void _showDiagnostics() {
    showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: const Text('تشخيص الدفتر الإلكتروني'),
      content: SingleChildScrollView(child: SelectableText(
        _diagnostics.isEmpty ? 'لا توجد أحداث بعد.' : _diagnostics.join('\n'),
      )),
      actions: [
        TextButton(onPressed: () async {
          await Clipboard.setData(ClipboardData(text: _diagnostics.join('\n')));
          if (context.mounted) Navigator.pop(context);
        }, child: const Text('نسخ السجل')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق')),
      ],
    ));
  }
  Timer? _deadline;
  int _generation = 0;

  void _beginPage() {
    if (!mounted) return;
    _generation++;
    _timedOut = false;
    _loadProgress = 0;
    _pageFinished = false;
    _finishedAt = null;
    _reportedDomTimeout = false;
    _displayNotice = null;
    _lastDom = '';
    _progressLogged = -1;
    _probe = '';
    _record('page-started');
    _deadline?.cancel();
    setState(() {
      _error = null;
      _loadingPage = true;
      _settingsOpen=false;
      _nativeReadSerial++;
      _nativeRaw = '';
      _nativeData = const {};
      _nativePromptId = null;
      _reportReady = false;
    });
    _deadline = Timer(const Duration(seconds: 25), () {
      _timedOut = true;
      _record('timeout');
      final reason = 'لم يكتمل تحميل الدفتر داخل التطبيق ($_loadProgress٪). يمكنك إعادة المحاولة.';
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

  Future<void> _retryPage() async {
    _record('retry');
    if (!_ready) {
      await _start();
      return;
    }
    // Refresh the visible official page without creating another cookie store.
    final url = _documentUrl;
    if (url == null || !NotebookPage.allows(url)) {
      await _open(NotebookPage.login);
      return;
    }
    if (_signedInPage && await _evaluate(
        "window.emisNotebookBusy?.() ? 'busy' : 'ready'") == 'busy') {
      _message('انتظر اكتمال النقل أو أنهِ الدفعة قبل تحديث الصفحة.');
      return;
    }
    // Reload by GET, not by replaying a previous login form POST.
    _beginPage();
    if (Platform.isWindows) {
      await _win.loadUrl(url);
    } else {
      await _mobile!.loadRequest(Uri.parse(url));
    }
  }

  Widget _browser() {
    if (!_ready) return const SizedBox.expand();
    if (Platform.isWindows) return win_wv.Webview(_win);
    // Default is the same widget as EMIS. The alternate Android rendering
    // path is available without changing authentication or exporting cookies.
    if (Platform.isAndroid && _hybrid) {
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

  Future<void> _changeRendering() async {
    if (!Platform.isAndroid || _starting || _authenticated) return;
    _record('render-retry');
    _timer?.cancel();
    _deadline?.cancel();
    _generation++;
    _checkingGeneration = null;
    // A new view uses Android's existing native cookie store, not a transfer.
    // Detach the previous platform view before creating the alternate one.
    setState(() {
      _hybrid = !_hybrid;
      _ready = false;
      _mobile = null;
      _error = null;
      _displayNotice = null;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await _start();
  }

  // Probe only structural visibility, never text, input values, HTML or URLs.
  static const _domProbe = r'''(() => {
    if (location.origin !== 'https://edustd.ur.gov.iq') return 'untrusted-document';
    if (!document.body || document.readyState === 'loading') return 'waiting';
    const visible = el => {
      if (!el || !el.getClientRects().length) return false;
      const rect = el.getBoundingClientRect();
      if (rect.width < 1 || rect.height < 1) return false;
      for (let e = el; e; e = e.parentElement) {
        const css = getComputedStyle(e);
        if (css.display === 'none' || css.visibility === 'hidden' ||
            Number(css.opacity) === 0) return false;
      }
      return true;
    };
    const inputs = Array.from(document.querySelectorAll(
      'input:not([type="hidden"]), button[type="submit"]'));
    if (inputs.length) return inputs.some(visible) ?
      'login-dom-visible' : 'login-dom-hidden';
    const elements = document.querySelectorAll('main, h1, h2, form, button, a, table, img');
    return Array.from(elements).some(visible) ? 'other-dom' : 'empty-dom';
  })()''';

  void _reportDom(String value) {
    if (!const {'login-dom-visible', 'login-dom-hidden', 'empty-dom',
      'other-dom', 'untrusted-document', 'dom-probe-failed'}.contains(value)) return;
    if (_lastDom != value) {
      _lastDom = value;
      _record(value);
    }
    if (value == 'login-dom-visible' || value == 'other-dom') {
      if (_displayNotice != null && mounted) setState(() => _displayNotice = null);
      return;
    }
    final finished = _finishedAt;
    if (finished == null || _clock.elapsedMilliseconds - finished < 8000 ||
        _reportedDomTimeout || !mounted) return;
    _reportedDomTimeout = true;
    _record('dom-timeout');
    setState(() => _displayNotice = value == 'dom-probe-failed'
        ? 'تعذّر فحص محتوى الصفحة. إن بقيت بيضاء، جرّب وضع العرض الآخر.'
        : 'اكتمل التنقل لكن لم يظهر محتوى قابل للعرض. جرّب إعادة التحميل أو وضع العرض الآخر.');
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
  bool _authenticated = false;
  bool _toolsOpen = false;
  bool _showOfficial = true;
  bool _schoolConfirmed = false;
  bool _settingsOpen = false;
  bool _restorationOffered=false, _restoreDialogOpen=false, _terminationCleanup=false, _terminationDialogOpen=false;
  String? _restoreApprovedStage;
  Future<void> _checkpointTail=Future<void>.value();
  bool _settingsDismissed = false;
  bool get _notebookActive => _nativeData['busy']==true || _nativeData['confirming']==true;
  bool get _notebookBatch => _nativeData['batch']==true;
  bool get _notebookEnding => _terminationCleanup||_terminationDialogOpen||_nativeData['terminated']==true||_nativeData['terminateRequested']==true;
  bool _nativeSending = false;
  int _nativeReadSerial = 0;
  int? _nativePromptId;
  bool _nativeDialogOpen = false;
  String _nativeRaw = '';
  Map<String,dynamic> _nativeData = const {};
  String? _loadedStageId;
  String _lastCheckpoint = '';
  bool _reportReady = false;
  bool _showAllStages = false;
  List<Map<String, dynamic>> _allStages = [];
  bool get _signedInPage => _authenticated && const {
    '/', '/studentssch', '/studentssch/', '/teachers', '/teachers/',
  }.contains(_path);

  String get _lastNotebookStageKey => 'notebook_last_stage_v1_${widget.schoolId}';

  Future<void> _refreshStages() async {
    if (_loadingStages || _notebookActive || _notebookBatch || _restoreDialogOpen || _terminationCleanup) return;
    final previous=_selected;
    setState(() {
      _loadingStages = true;
      _selected = null;
      _settingsOpen = false;
      _nativeData=const {}; _nativeRaw=''; _nativeReadSerial++;
      _catalogFailed = false;
    });
    try {
      final stages = await EmisStudentScan(
        schoolId: widget.schoolId, token: widget.token,
      ).academicStages();
      final prefs=await SharedPreferences.getInstance();
      final last=previous??prefs.getString(_lastNotebookStageKey);
      if (mounted) setState(() {
        _allStages = stages;
        _stages = _showAllStages ? stages : NotebookScreen.supportedStages(stages, schoolName: widget.schoolName);
        if(_stages.any((item)=>geoOptionId(item)==last))_selected=last;
      });
    } catch (_) {
      if (mounted) setState(() => _catalogFailed = true);
    } finally {
      if (mounted) setState(() => _loadingStages = false);
    }
    if(mounted&&!_restorationOffered&&!_catalogFailed)await _offerSavedNotebookBatch();
  }

  // The official page owns the form, validation, POST and session cookies.
  // The probe is only used to enable the app's student/staff tools after login.
  // Never inspect field values or require a specific antiforgery field.
  static const _pageProbe = r'''(() => {
    if (location.origin !== 'https://edustd.ur.gov.iq') return 'waiting';
    if (document.title.trim() === 'Access Restricted') return 'restricted';
    if (!document.body || document.readyState === 'loading') return 'waiting';
    const path = location.pathname.toLowerCase();
    const login = document.querySelector('input[type="password"], input[name="Model.Password"]');
    if (login || ['/login','/login/'].includes(path)) return 'login-page';
    const signedIn = document.querySelector(
      'a[href*="/logout" i], form[action*="/logout" i], button[formaction*="/logout" i]');
    if (signedIn && ['/', '/studentssch', '/studentssch/', '/teachers', '/teachers/'].includes(path)) {
      return 'auth:' + path;
    }
    return 'waiting';
  })()''';

  void _observeUrl(String url) {
    if (!mounted || !NotebookPage.isLoginUrl(url)) return;
    if (_authenticated) _record('expired');
    if (_authenticated || _path != '/login' || _selected != null) {
      setState(() {
        _authenticated = false;
        _showOfficial = true;
        _schoolConfirmed = false;
        _settingsOpen=false;
        _restorationOffered=false;_restoreApprovedStage=null;_loadedStageId=null;_lastCheckpoint='';
        _nativeRaw = '';
        _nativeData = const {};
        _nativeReadSerial++;
        _toolsOpen = false;
        _reportReady = false;
        _path = '/login';
        _selected = null;
      });
    }
  }

  void _finishPage() {
    if (!mounted) return;
    _pageFinished = true;
    _finishedAt = _clock.elapsedMilliseconds;
    _deadline?.cancel();
    _record('page-finished');
    if (_loadingPage) setState(() => _loadingPage = false);
    unawaited(_syncPage());
  }

  Future<void> _syncPage() async {
    if (!mounted || !_ready || _checkingGeneration == _generation ||
        (_error != null && !_timedOut) || (_loadingPage && !_pageFinished)) return;
    final generation = _generation;
    _checkingGeneration = generation;
    try {
      final mode = Theme.of(context).brightness.name;
      if (!_authenticated && _pageFinished) {
        final dom = await _evaluate(_domProbe).timeout(const Duration(seconds: 4));
        if (!mounted || generation != _generation) return;
        _reportDom(dom);
      }
      final path = await _evaluate(_pageProbe).timeout(const Duration(seconds: 4));
      if (!mounted || generation != _generation || (_error != null && !_timedOut)) return;
      if (path != _probe && path == 'login-page') _record('login-page');
      _probe = path;
      if (path == 'restricted') {
        _record('forbidden');
        _pageError('رفض الموقع الوصول من المتصفح المدمج (403).');
        return;
      }
      if (path == 'login-page') {
        _observeUrl(NotebookPage.login.url);
        // No overlay and no dependence on JS for using the official form.
        return;
      }
      if (!NotebookPage.authenticatedProbe(path)) return;
      final wasLogin = !_authenticated;
      final route = path.substring(5);
      if (wasLogin || _path != route || _timedOut) {
        setState(() {
          _authenticated = true;
          if (wasLogin) { _showOfficial = false; _schoolConfirmed = false; }
          _path = route;
          _timedOut = false;
          _error = null;
        });
      }
      if (wasLogin) {
        _record('authenticated');
        unawaited(_flushNotebookSession());
        unawaited(_refreshStages());
      }
      if (_showOfficial && _toolsOpen && route.startsWith('/studentssch')) {
        final tools = await _evaluate("window.emisNotebookPanelState?.() ?? 'missing'").timeout(const Duration(seconds: 4));
        if (mounted && generation == _generation && tools == 'collapsed') {
          setState(() => _toolsOpen = false);
        }
      }
      if (route.startsWith('/studentssch') && _loadedStageId != null) {
        await _persistNotebookCheckpoint(generation);
        if (!_showOfficial) await _readNativeSnapshot(generation);
      }
      // Preserve the existing notebook theme after authentication only.
      final style = await _evaluate('''(() => {
        if(location.origin!=='https://edustd.ur.gov.iq' || !document.head ||
           ['/login','/login/'].includes(location.pathname.toLowerCase())) return '';
        document.documentElement.dataset.notebook='$mode';
        return document.getElementById('emis-theme') ? 'ok' : 'style';
      })()''').timeout(const Duration(seconds: 4));
      if (style == 'style') {
        _css ??= await rootBundle.loadString('assets/notebook/theme.css');
        if (!mounted || generation != _generation) return;
        await _evaluate('''(() => {
          if(location.origin!=='https://edustd.ur.gov.iq' || !document.head ||
             ['/login','/login/'].includes(location.pathname.toLowerCase())) return '';
          const style=document.createElement('style');
          style.id='emis-theme';
          style.textContent=${jsonEncode(_css)};
          document.head.append(style);
          return 'ok';
        })()''').timeout(const Duration(seconds: 4));
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        if (_probe != 'bridge') {
          _probe = 'bridge';
          _record('bridge-error');
        }
        if (!_authenticated && _pageFinished) _reportDom('dom-probe-failed');
      }
    } finally {
      if (_checkingGeneration == generation) _checkingGeneration = null;
    }
  }

  String _progress = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    if (_starting || _ready) return;
    _starting = true;
    _record('initialize');
    _beginPage();
    try {
      if (Platform.isWindows) {
        if (!_windowsInitialized) {
          await _win.initialize();
          _windowsInitialized = true;
        }
        if (!mounted) {
          await _win.dispose();
          return;
        }
        await _win.setBackgroundColor(Colors.white);
        await _win.setPopupWindowPolicy(win_wv.WebviewPopupWindowPolicy.deny);
        _winUrlSub ??= _win.url.listen((url) {
          if (!mounted) return;
          _documentUrl = url;
          if (NotebookPage.allows(url)) {
            _observeUrl(url);
          } else {
            _record('blocked');
            unawaited(_win.stop());
            _pageError('أوقف التطبيق عنواناً غير معتمد.');
          }
        });
        _winLoadSub ??= _win.loadingState.listen((state) {
          if (!mounted) return;
          if (state == win_wv.LoadingState.loading) {
            _beginPage();
          } else if (state == win_wv.LoadingState.navigationCompleted) {
            _finishPage();
          }
        });
      } else {
        final controller = WebViewController();
        _mobile = controller;
        if (Platform.isAndroid) _record(_hybrid ? 'hybrid-rendering' : 'texture-rendering');
        await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
        await controller.setBackgroundColor(Colors.white);
        await controller.setNavigationDelegate(NavigationDelegate(
          onProgress: (progress) {
            if (_mobile != controller || !mounted) return;
            if (progress == 100 && _progressLogged != 100) {
              _progressLogged = 100;
              _record('progress-100');
            }
            if (_loadingPage && _loadProgress != progress) {
              setState(() => _loadProgress = progress);
            }
          },
          onPageStarted: (url) {
            if (_mobile != controller || !mounted) return;
            _documentUrl = url;
            if (!NotebookPage.allows(url)) return;
            _observeUrl(url);
            _beginPage();
          },
          onPageFinished: (url) {
            if (_mobile != controller || !mounted || !NotebookPage.allows(url)) return;
            _documentUrl = url;
            _finishPage();
          },
          onUrlChange: (change) {
            if (_mobile != controller || !mounted) return;
            final url = change.url;
            if (url != null && NotebookPage.allows(url)) {
              _documentUrl = url;
              _observeUrl(url);
              if (!_loadingPage) unawaited(_syncPage());
            }
          },
          onWebResourceError: (error) {
            if (_mobile != controller || !mounted) return;
            if (error.isForMainFrame == true && error.errorCode != -999) {
              _record('network-error');
              _pageError('تعذر تحميل الدفتر. رمز المتصفح ${error.errorCode}');
            }
          },
          onHttpError: (error) {
            if (_mobile != controller || !mounted) return;
            final status = error.response?.statusCode;
            final uri = error.request?.uri;
            if (uri != null && uri.toString() == _documentUrl && status != null && status >= 400) {
              _record(status == 403 ? 'forbidden' : 'http-error');
              _pageError(status == 403
                  ? 'رفض الموقع الوصول (403). راجع تفاصيل الرفض أدناه أو جرّب شبكة أخرى.'
                  : 'أعاد موقع الدفتر خطأ HTTP $status.');
            }
          },
          onNavigationRequest: (request) {
            if (_mobile != controller || !mounted) return NavigationDecision.prevent;
            if (NotebookPage.allows(request.url)) {
              return NavigationDecision.navigate;
            }
            final landing = NotebookPage.secureLanding(request.url);
            if (request.isMainFrame && landing != null) {
              unawaited(controller.loadRequest(landing));
            } else if (request.isMainFrame) {
              _record('blocked');
              _pageError('أوقف التطبيق التحويل إلى عنوان غير معتمد.');
            }
            return NavigationDecision.prevent;
          },
        ));
      }
      if (!mounted) return;
      _record('controller-ready');
      // Match EMIS: request the page on the configured controller, then mount
      // its ordinary platform view. Do not depend on an endOfFrame to navigate.
      // Start at the protected page. The server restores a valid cookie session
      // or redirects to its official HTTPS login form if authentication expired.
      final initialLoad = _open(NotebookPage.students);
      setState(() => _ready = true);
      _timer?.cancel();
      _timer = Timer.periodic(
        const Duration(milliseconds: 650), (_) => _syncPage(),
      );
      await initialLoad.timeout(const Duration(seconds: 15));
    } catch (_) {
      _record('bridge-error');
      _pageError('تعذرت تهيئة المتصفح المدمج. تحقق من تحديث مكوّن WebView.');
    } finally {
      _starting = false;
    }
  }

  Future<void> _pauseNotebookInBackground() async {
    final generation=_generation,stage=_loadedStageId;
    if(stage==null||!mounted)return;
    try{
      await _evaluate("window.emisNotebookActive?.() ? (window.emisNotebookCommand?.("+jsonEncode({'action':'stop','scope':stage})+") ?? 'missing') : 'idle'").timeout(const Duration(seconds:4));
      if(mounted&&generation==_generation)await _persistNotebookCheckpoint(generation);
    }catch(_){/* The pre-save checkpoint already protects uncertain saves. */}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _authenticated) {
      unawaited(_flushNotebookSession());
      if(_loadedStageId!=null)unawaited(_pauseNotebookInBackground());
    }
    if (state == AppLifecycleState.resumed && _ready) unawaited(_syncPage());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_authenticated) unawaited(_flushNotebookSession());
    _timer?.cancel();
    _deadline?.cancel();
    _winUrlSub?.cancel();
    _winLoadSub?.cancel();
    if (_windowsInitialized && Platform.isWindows) _win.dispose();
    super.dispose();
  }

  Future<void> _open(NotebookPage page) async {
    _observeUrl(page.url);
    _beginPage();
    _documentUrl = page.url;
    _record('navigation-requested');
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

  Future<void> _flushNotebookSession() async {
    if (!Platform.isAndroid) return;
    try {
      await const MethodChannel('emis.notebook.session')
          .invokeMethod<void>('flush');
    } catch (_) {
      // WebView owns the cookies even when explicit disk flush is unavailable.
    }
  }

  Future<void> _toggleTools() async {
    if (!_signedInPage || _loadingPage || _error != null) return;
    final state = await _evaluate("window.emisNotebookToggleTools?.() ?? 'missing'")
        .timeout(const Duration(seconds: 4));
    if (!mounted) return;
    if (state == 'busy') {
      _message('أوقف الإدخال مؤقتاً قبل فتح الأدوات.');
      return;
    }
    setState(() => _toolsOpen = state == 'missing' ? !_toolsOpen : state == 'open');
  }


  Future<void> _readNativeSnapshot(int generation) async {
    if (!mounted || _showOfficial || generation != _generation || !_signedInPage) return;
    final serial = ++_nativeReadSerial;
    final raw = await _evaluate("window.emisNotebookSnapshot?.() ?? ''").timeout(const Duration(seconds: 5));
    if (!mounted || _showOfficial || serial != _nativeReadSerial || generation != _generation) return;
    if (raw.isEmpty) {
      if (_nativeData.isNotEmpty) setState(() { _nativeRaw = ''; _nativeData = const {}; });
      return;
    }
    if (raw.length > 3000000) { _message('قائمة كبيرة؛ استخدم الموقع الرسمي.'); return; }
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['scope'] != _loadedStageId || _selected != _loadedStageId) return;
    if (raw != _nativeRaw) setState(() {
      _nativeRaw = raw;
      _nativeData = Map<String,dynamic>.from(decoded);
      if(['match','confirm','register'].contains(decoded['operation']))_settingsOpen=false;
      else if(decoded['restoreDecision']==true||decoded['terminated']==true||decoded['terminateRequested']==true)_settingsOpen=false;
      else if(!_settingsDismissed&&decoded['setupNeeded']==true&&decoded['busy']!=true&&decoded['confirming']!=true)_settingsOpen=true;
    });
    if(decoded['terminated']==true){unawaited(_finishNotebookTermination(generation));return;}
    if(decoded['restoreDecision']==true&&_restoreApprovedStage!=_loadedStageId&&!_restoreDialogOpen&&!_terminationDialogOpen){
      unawaited(_offerImportedNotebookBatch(generation));return;
    }
    final prompt = decoded['prompt'];
    if (prompt is Map && prompt['id'] is int && !_nativeDialogOpen &&
        _nativePromptId != prompt['id']) {
      unawaited(_presentNativePrompt(Map<String,dynamic>.from(prompt), generation));
    }
    if (prompt == null && !_nativeDialogOpen) _nativePromptId = null;
  }

  Future<void> _presentNativePrompt(Map<String,dynamic> prompt, int generation) async {
    if (!mounted || _nativeDialogOpen || _showOfficial || generation != _generation) return;
    final id = prompt['id'] as int;
    _nativePromptId = id; _nativeDialogOpen = true;
    final choice = prompt['kind'] == 'choice';
    final options = (prompt['options'] is List
        ? (prompt['options'] as List).whereType<String>().toSet().toList() : <String>[]);
    String? value = options.contains(prompt['suggestion']) ? prompt['suggestion'] as String : null;
    Object? answer;
    try {
      answer = await showDialog<Object>(context: context, barrierDismissible:false,
        builder:(dialogContext)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
          title:Text(choice?'اختيار قيمة الطالب':'تأكيد العملية'),
          content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
            Text(prompt['message']?.toString()??''),
            if(choice) DropdownButtonFormField<String>(
              initialValue:value,isExpanded:true,
              decoration:const InputDecoration(labelText:'القيمة المطلوبة'),
              items:options.map((v)=>DropdownMenuItem(value:v,child:Text(v,overflow:TextOverflow.ellipsis))).toList(),
              onChanged:(v)=>update(()=>value=v),
            ),
          ])),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('إلغاء / إيقاف')),
            FilledButton(onPressed:choice&&value==null?null:()=>Navigator.pop(dialogContext,choice?value:true),
              child:Text(choice?'اعتماد':'متابعة')),
          ],
        )));
      if (!mounted || generation != _generation || !_signedInPage) return;
      final result=await _evaluate("(window.emisNotebookCommand?.("+jsonEncode({'action':'answer','id':id,'value':answer,'scope':_loadedStageId})+") ?? 'missing')")
          .timeout(const Duration(seconds:5));
      if(mounted&&generation==_generation&&result!='ok') _message('لم يعد هذا التأكيد صالحاً؛ أعد الفحص.');
    } catch (_) {
      if (mounted && generation == _generation) {
        _nativePromptId = null;
        _message('تعذر إيصال التأكيد؛ لم يُفترض نجاحه.');
      }
    } finally { _nativeDialogOpen = false; }
  }

  Future<void> _nativeCommand(Map<String,dynamic> cmd) async {
    if (!mounted || _showOfficial || !_signedInPage || _loadingPage || _nativeSending) return;
    if (cmd['action'] == 'terminate' && !_terminationDialogOpen) {await _requestNotebookTermination();return;}
    if (cmd['action'] == 'start' && !_schoolConfirmed) {
      _message('تحقق من المدرسة في الموقع الرسمي واعتمدها قبل بدء الحفظ.'); return;
    }
    if (_loadedStageId == null || _selected != _loadedStageId) {
      _message('اجلب الصف المختار قبل تنفيذ العملية.'); return;
    }
    setState(()=>_nativeSending=true);
    final generation = _generation;
    try {
      if (!NotebookPage.authenticatedProbe(await _evaluate(_pageProbe))) return;
      final result = await _evaluate("window.emisNotebookCommand?.("+jsonEncode({...cmd,'scope':_loadedStageId})+") ?? 'missing'")
          .timeout(const Duration(seconds:5));
      if (!mounted || generation != _generation) return;
      if (result != 'ok') _message('العملية غير متاحة حالياً؛ تحقق من الصف والدفعة والخيارات.');
      await _persistNotebookCheckpoint(generation);
      await _readNativeSnapshot(generation);
    } catch (_) {
      _message('تعذر الاتصال بمحرك الدفتر؛ لا تعتبر العملية ناجحة.');
    } finally {
      if(mounted) setState(()=>_nativeSending=false);
    }
  }

  Future<void> _toggleOfficial() async {
    if (!_signedInPage || _loadingPage || _nativeSending || _nativeDialogOpen || _notebookEnding || _restoreDialogOpen) return;
    final target = !_showOfficial;
    final result = await _evaluate("window.emisNotebookSetNativeMode?.("+jsonEncode(!target)+") ?? 'missing'")
        .timeout(const Duration(seconds:5));
    if (!mounted) return;
    if(result=='busy') { _message('أوقف العملية أو أكمل التأكيد أولاً.'); return; }
    if(result!='ok'&&result!='missing') { _message('تعذر تغيير العرض.'); return; }
    setState(() { _showOfficial=target; _settingsOpen=false; if(target) _schoolConfirmed=false;
      _toolsOpen=false; _nativeRaw=''; _nativeData=const {}; });
    if(!target){await _readNativeSnapshot(_generation);if(_selected!=null&&_selected==_loadedStageId&&_nativeData['scope']==_selected&&_nativeData['batch']!=true&&_nativeData['restoreDecision']!=true)await _nativeCommand({'action':'init'});}
  }

  Future<void> _confirmNotebookSchool() async {
    if (!_signedInPage || !_showOfficial || _loadingPage) return;
    final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('مطابقة حساب المدرسة'),
      content:Text('تحقق من اسم المدرسة والحساب الظاهرين في الموقع الرسمي. هل يخصان المدرسة المحددة في EMIS: '+widget.schoolName+'؟'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('لم أتحقق')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('نعم، تحققت')),
      ],
    ));
    if(confirmed!=true||!mounted||!_signedInPage||!_showOfficial)return;
    await _toggleOfficial();
    if(mounted&&!_showOfficial) setState(()=>_schoolConfirmed=true);
  }

  Future<void> _openOfficialStaff() async {
    if (!_signedInPage) return;
    if(await _evaluate("window.emisNotebookBusy?.() ? 'busy' : 'ok'")=='busy'){
      _message('أنه الدفعة قبل الانتقال إلى الكادر.');return;
    }
    if(!mounted)return;
    setState((){_showOfficial=true;_schoolConfirmed=false;});
    await _open(NotebookPage.staff);
  }

  Widget _nativePanel() => NotebookNativePanel(
    school:widget.schoolName,data:_nativeData,schoolConfirmed:_schoolConfirmed,
    stages:[for(final item in _stages) MapEntry(geoOptionId(item),geoOptionLabel(item))],
    selectedStage:_selected,showAll:_showAllStages,
    loading:_working||_loadingStages||_loadingPage,sending:_nativeSending,
    catalogFailed:_catalogFailed,loadMessage:_progress,
    onStage:(v)=>unawaited(_run(()=>_selectNotebookStage(v))),
    onShowAll:(v)=>setState((){_showAllStages=v;
      _stages=v?_allStages:NotebookScreen.supportedStages(_allStages,schoolName:widget.schoolName);
      if(!_stages.any((item)=>geoOptionId(item)==_selected)){_selected=null;_settingsOpen=false;_nativeRaw='';_nativeData=const {};_nativeReadSerial++;}}),
    onRefreshStages:()=>unawaited(_refreshStages()),
    onLoad:()=>unawaited(_run(_loadGrade)),
    onCommand:(cmd)=>unawaited(_nativeCommand(cmd)),
    settingsOpen:_settingsOpen,
    onCloseSettings:()=>unawaited(_closeNotebookSettings()),
    onBackSettings:()=>setState((){_settingsDismissed=true;_settingsOpen=false;}),
    onOpenSettings:_openNotebookSettings,
    onExport:(pdf)=>unawaited(_run(()=>_exportNotebookReport(pdf))),
    onOfficial:()=>unawaited(_run(_toggleOfficial)),
    onStaff:()=>unawaited(_run(_openOfficialStaff)),
  );

  void _openNotebookSettings(){
    if(_working||_nativeSending||_notebookActive||_nativeData['restoreDecision']==true||_nativeData['terminated']==true||_selected==null||_selected!=_loadedStageId||_nativeData['scope']!=_selected)return;
    setState((){_settingsDismissed=false;_settingsOpen=true;});
  }

  Future<void> _selectNotebookStage(String? value) async {
    if(_nativeSending||_notebookActive||_notebookEnding||_restoreDialogOpen||value==_selected)return;
    if(_notebookBatch){_message('أوقف الدفعة نهائياً قبل تغيير الصف.');return;}
    final generation=_generation;
    if(_loadedStageId!=null){
      if(await _evaluate("window.emisNotebookBusy?.() ? 'busy' : 'ok'")!='ok')return;
      await _persistNotebookCheckpoint(generation);
      final safe=await _evaluate("window.emisNotebookCanSwitch?.() ?? 'missing'");
      if(safe!='ok'&&safe!='missing'){_message('تعذر تأكيد حفظ الحالة؛ لم يتغير الصف.');return;}
    }
    if(!mounted||generation!=_generation)return;
    setState((){_selected=value;_settingsOpen=false;_settingsDismissed=false;_nativeRaw='';_nativeData=const {};_nativeReadSerial++;_reportReady=false;});
  }

  Future<String?> _savedBatchChoice(String label) async {
    if(!mounted)return null;
    return showDialog<String>(context:context,barrierDismissible:false,builder:(context)=>AlertDialog(
      title:const Text('دفعة تسجيل متوقفة'),
      content:Text('توجد دفعة محفوظة للصف: '+label+'. لن يبدأ التسجيل تلقائياً. اختر الاستئناف لمراجعة الإعدادات والمطابقة، أو الإيقاف النهائي لمسح الدفعة وإعداداتها المحلية. الطلاب المحفوظون في الموقع لن يُحذفوا.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(context,'end'),child:const Text('إيقاف نهائي')),
        FilledButton(onPressed:()=>Navigator.pop(context,'resume'),child:const Text('استئناف العملية')),
      ],
    ));
  }

  Future<void> _offerSavedNotebookBatch() async {
    if(_restorationOffered||_restoreDialogOpen||_loadedStageId!=null||!_signedInPage)return;
    _restorationOffered=true;_restoreDialogOpen=true;
    final generation=_generation;
    try {
      final prefs=await SharedPreferences.getInstance();
      final last=prefs.getString(_lastNotebookStageKey);
      final candidates=[..._stages];
      candidates.sort((a,b)=>(geoOptionId(a)==last?0:1).compareTo(geoOptionId(b)==last?0:1));
      for(final stage in candidates){
        final id=geoOptionId(stage);
        final raw=prefs.getString(_checkpointKey(id));
        if(raw==null)continue;
        final saved=jsonDecode(raw);
        if(saved is! Map||saved['scope']!=id||saved['v']!=1||saved['plan'] is! List||(saved['plan'] as List).isEmpty)continue;
        if(!mounted||generation!=_generation||!_signedInPage)return;
        final choice=await _savedBatchChoice(geoOptionLabel(stage));
        if(!mounted||generation!=_generation||!_signedInPage)return;
        if(choice=='resume'){
          _restoreApprovedStage=id;
          setState(()=>_selected=id);
          await _run(_loadGrade);
        }else if(choice=='end'){
          // Keep only the minimal safety journal, not the old plan or presets.
          // Preserve affiliation for confirmed and uncertain identities.
          List<String> ids(dynamic value)=>value is List?value.whereType<String>().where((s)=>RegExp(r'^\d{1,24}$').hasMatch(s)).toSet().toList():<String>[];
          final confirmed=ids(saved['confirmed']);
          final uncertain={...ids(saved['uncertain']),...ids([saved['inFlight']])}.toList();
          final keep={...confirmed,...uncertain};
          final clean={'v':1,'scope':id,'config':<String,dynamic>{},'plan':<String>[],
            'aff':ids(saved['aff']).where(keep.contains).toList(),'confirmed':confirmed,'uncertain':uncertain,'inFlight':''};
          if(prefs.getString(_checkpointKey(id))!=raw||!await prefs.setString(_checkpointKey(id),jsonEncode(clean))){
            _message('تعذر تأكيد إنهاء الدفعة المحفوظة. لم يتم مسحها.');return;
          }
          if(last==id)await prefs.remove(_lastNotebookStageKey);
          if(mounted&&generation==_generation){
            setState((){_selected=null;_settingsOpen=false;_nativeData=const {};_nativeRaw='';_reportReady=false;});
            _message('أُنهيت الدفعة. اختر صفاً جديداً.');
          }
        }
        return;
      }
    }catch(_){if(mounted)_message('تعذر قراءة الدفعة المحفوظة؛ لم تُمسح أي بيانات.');}
    finally{_restoreDialogOpen=false;_restoreApprovedStage=null;}
  }

  Future<void> _offerImportedNotebookBatch(int generation) async {
    if(_restoreDialogOpen||_terminationDialogOpen||!mounted||_nativeData['restoreDecision']!=true)return;
    _restoreDialogOpen=true;
    final stage=_loadedStageId;
    try{
      final choice=await _savedBatchChoice(_nativeData['stageLabel']?.toString()??'');
      if(!mounted||generation!=_generation||stage!=_loadedStageId)return;
      if(choice=='resume')await _nativeCommand({'action':'resumeRestored'});
      if(choice=='end')await _requestNotebookTermination(alreadyConfirmed:true);
    }finally{_restoreDialogOpen=false;}
  }

  Future<void> _requestNotebookTermination({bool alreadyConfirmed=false}) async {
    if(_terminationDialogOpen||!mounted||_loadedStageId==null||_selected!=_loadedStageId)return;
    _terminationDialogOpen=true;
    final generation=_generation,stage=_loadedStageId;
    try{
      // Stop sending new saves immediately. If a save was already sent,
      // the bridge records its result or uncertainty before clearing.
      if(_notebookActive)await _nativeCommand({'action':'stop'});
      if(!mounted||generation!=_generation||stage!=_loadedStageId)return;
      final confirm=alreadyConfirmed||await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
        title:const Text('إيقاف نهائي'),
        content:const Text('سيتم إنهاء الدفعة ومسح القيم المثبتة والاختيارات المؤقتة لهذا الصف. لن تُحذف السجلات المحفوظة. إن وُجد حفظ جارٍ فستُحفظ نتيجته أو حالة عدم التأكد أولاً.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('إلغاء — إبقاء الدفعة متوقفة')),
          FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('إيقاف نهائي'))],
      ))==true;
      if(confirm&&mounted&&generation==_generation&&stage==_loadedStageId)await _nativeCommand({'action':'terminate'});
    }finally{_terminationDialogOpen=false;}
  }

  Future<void> _finishNotebookTermination(int generation) async {
    if(_terminationCleanup||!mounted||generation!=_generation||_nativeData['terminated']!=true)return;
    final stage=_loadedStageId;
    if(stage==null)return;
    _terminationCleanup=true;
    try{
      await _persistNotebookCheckpoint(generation);
      if(!mounted||generation!=_generation||stage!=_loadedStageId)return;
      final prefs=await SharedPreferences.getInstance();
      final raw=prefs.getString(_checkpointKey(stage));
      if(raw==null)return;
      final clean=jsonDecode(raw);
      if(clean is! Map||clean['scope']!=stage||clean['plan'] is! List||(clean['plan'] as List).isNotEmpty||clean['config'] is! Map||(clean['config'] as Map).isNotEmpty||clean['inFlight']!='')return;
      if(prefs.getString(_lastNotebookStageKey)==stage)await prefs.remove(_lastNotebookStageKey);
      if(!mounted||generation!=_generation||stage!=_loadedStageId)return;
      if(await _evaluate("window.emisNotebookRelease?.() ?? 'missing'")!='ok')return;
      if(!mounted||generation!=_generation||stage!=_loadedStageId)return;
      setState((){_loadedStageId=null;_selected=null;_lastCheckpoint='';_nativeData=const {};_nativeRaw='';_nativeReadSerial++;
        _settingsOpen=false;_settingsDismissed=false;_reportReady=false;_restoreApprovedStage=null;_nativePromptId=null;});
      _message('أُنهيت الدفعة. اختر صفاً جديداً وقيمه المثبتة.');
      // Reload the official form by GET only, so unsent form fields cannot
      // survive into a new grade. Never replay a save or reset site records.
      try{await _open(NotebookPage.students);}catch(_){if(mounted)_message('أُنهيت الدفعة محلياً؛ تعذر تحديث نموذج الموقع.');}
    }catch(_){if(mounted)_message('تعذر تأكيد إنهاء الدفعة؛ لن يُسمح بانتقال غير آمن.');}
    finally{_terminationCleanup=false;}
  }

  Future<void> _closeNotebookSettings() async {
    if(_notebookActive||_nativeSending)return;
    if(_nativeData['settingsValid']!=true){_message('حمّل معلومات الطلبة وصحح القيم المثبتة أولاً.');return;}
    setState((){_settingsOpen=false;_settingsDismissed=false;});
    if(_selected==_loadedStageId)await _nativeCommand({'action':'finishSettings'});
  }

  Future<void> _loadGrade() async {
    final id = _selected;
    if (id == null || !_signedInPage || _notebookEnding ||
        !NotebookPage.authenticatedProbe(await _evaluate(_pageProbe))) return;
    final stages = _stages;
    final stage = stages.singleWhere((item) => geoOptionId(item) == id);
    final stageLabel = geoOptionLabel(stage);
    if(NotebookScreen.gradeOf(stageLabel,schoolName:widget.schoolName)==0){
      _message('هذا الصف ليس صفاً منتهياً معتمداً للدفتر الإلكتروني.');return;
    }
    final scope = StudentScanScope.fromCatalogs(
      stageId: id, roomId: '', stages: stages, rooms: const [],
    );
    const check = "($_students) ? (window.emisNotebookActive?.() ? 'busy' : 'ok') : 'wrong'";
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
      scope: scope,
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
        scope.includesDetail(row) != true)) {
      _message('تعذّر التحقق من مدرسة أو صف أحد الطلاب. لم تُنقل البيانات.');
      return;
    }
    if (_selected != id || !_signedInPage ||
        !NotebookPage.authenticatedProbe(await _evaluate(_pageProbe))) {
      _message('تغيّر الاختيار أو انتهت الجلسة. أعد الجلب.');
      return;
    }
    final rows = records.map((row) => [...NotebookScreen.studentRow(row, stageLabel),
      row['id']?.toString() ?? '']).toList();
    if (_loadedStageId != null) await _persistNotebookCheckpoint(_generation);
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_checkpointKey(id));
    final engine = await rootBundle.loadString('assets/notebook/engine.js');
    final app = await rootBundle.loadString('assets/notebook/app.js');
    if (!mounted) return;
    final result = await _evaluate('''(() => {
      if (!($_students) || !document.querySelector(
        'a[href*="/logout" i], form[action*="/logout" i], button[formaction*="/logout" i]')) return 'wrong';
      $engine
      $app
      const result=window.emisNotebookImport(${jsonEncode(rows)}, ${jsonEncode(id)}, JSON.parse(${jsonEncode(saved ?? 'null')}), ${jsonEncode(stageLabel)}, ${jsonEncode(widget.schoolName)});
      if(result==='ok') window.emisNotebookSetNativeMode(${!_showOfficial});
      return result;
    })()''');
    if (result == 'ok' && mounted) {
      _loadedStageId = id; _lastCheckpoint = '';
      await prefs.setString(_lastNotebookStageKey,id);
      if(!mounted)return;
      setState(() { _toolsOpen = false; _reportReady = true; _settingsOpen=false; _settingsDismissed=false; });
      await _persistNotebookCheckpoint(_generation);
      if (!_showOfficial) {
        await _readNativeSnapshot(_generation);
        if(_nativeData['restoreDecision']==true){
          if(_restoreApprovedStage==id)await _nativeCommand({'action':'resumeRestored'});
        }else await _nativeCommand({'action':'init'});
      }
    }
    if (result != 'ok') {
      if (result == 'unsaved') { _message('لم يثبت حفظ إعدادات ودفعة الصف السابق؛ أعد المحاولة.'); return; }
      if (result == 'unsupported-grade') { _message('تسمية الصف غير مدعومة في محرك الدفتر: '+stageLabel+'؛ لم يتم النقل.'); return; }
      if (result == 'scope-mismatch') { _message('بيانات الطلاب لا تطابق الصف المختار؛ لم يتم النقل.'); return; }
      if (result == 'invalid-ids') { _message('معرّفات الطلاب ناقصة أو مكررة؛ لم يتم النقل.'); return; }
      if (result == 'invalid') { _message('تعذر التحقق من بيانات الصف؛ لم يتم النقل.'); return; }
      _message(result == 'duplicate'
          ? 'توجد سجلات متطابقة. راجع بيانات الصف في EMIS قبل النقل.'
          : 'تغيّرت الصفحة أو بدأت دفعة أخرى. لم يتم الجلب.');
    }
  }

  String _checkpointKey(String stage) => 'notebook_plan_v1_${widget.schoolId}_$stage';

  Future<void> _persistNotebookCheckpoint(int generation) {
    final next=_checkpointTail.then((_)=>_writeNotebookCheckpoint(generation));
    _checkpointTail=next.then<void>((_) {},onError:(Object _,StackTrace __){});
    return next;
  }

  Future<void> _writeNotebookCheckpoint(int generation) async {
    final id = _loadedStageId;
    if (id == null || !mounted || generation != _generation) return;
    final raw = await _evaluate("window.emisNotebookCheckpoint?.() ?? ''").timeout(const Duration(seconds: 4));
    if (raw.isEmpty || raw.length > 400000 || !mounted || generation != _generation || id != _loadedStageId) return;
    final data = jsonDecode(raw);
    if (data is! Map || data['v'] != 1 || data['scope'] != id) return;
    final clean = <String, dynamic>{'v': 1, 'scope': id};
    for (final key in ['plan','aff','uncertain','confirmed']) {
      final value = key=='confirmed'?(data[key]??[]):data[key];
      if (value is! List || value.any((x) => x is! String || !RegExp(r'^\d{1,24}$').hasMatch(x))) return;
      clean[key] = value;
    }
    final flight = data['inFlight'];
    if (flight is! String || (flight.isNotEmpty && !RegExp(r'^\d{1,24}$').hasMatch(flight))) return;
    clean['inFlight'] = flight;
    final config = data['config'];
    if (config is! Map) return;
    final rules = <String, dynamic>{};
    for (final key in ['sex','branch','nation','eligible','religion','lang','vision','fail']) {
      final rule = config[key]; if (rule == null) continue;
      if (rule is! Map || rule['label'] is! String || (rule['label'] as String).length > 160 || rule['fixed'] is! bool) return;
      rules[key] = {'label': rule['label'], 'fixed': rule['fixed']};
    }
    clean['config'] = rules;
    final serialized = jsonEncode(clean);
    if (serialized != _lastCheckpoint) {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || generation != _generation || id != _loadedStageId) return;
      if (!await prefs.setString(_checkpointKey(id), serialized)) return;
      _lastCheckpoint = serialized;
    }
    if (mounted && generation == _generation && id == _loadedStageId) {
      await _evaluate("(window.emisNotebookCheckpointAck?.(" + jsonEncode(raw) + "), 'ok')");
    }
  }

  void _showNotebookOperations() {
    final history=_nativeData['history'];
    final items=history is List?history.whereType<Map>().toList().reversed.toList():<Map>[];
    showDialog<void>(context:context,builder:(context)=>AlertDialog(
      title:const Text('سجل عمليات الصف الحالي'),
      content:SizedBox(width:540,height:360,child:items.isEmpty?const Text('لا توجد عمليات مسجلة في هذه الجلسة.'):
        ListView.separated(itemCount:items.length,separatorBuilder:(_,__)=>const Divider(),itemBuilder:(context,i){
          final item=items[i];final time=DateTime.tryParse(item['at']?.toString()??'')?.toLocal();
          return ListTile(dense:true,title:Text(item['message']?.toString()??''),subtitle:Text(time?.toString().split('.').first??''));
        })),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إغلاق'))],
    ));
  }
  void _showNotebookHelp() {
    showDialog<void>(context:context,builder:(context)=>AlertDialog(
      title:const Text('خطوات استخدام الدفتر'),
      content:const SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
        Text('١. تحقق من حساب المدرسة، واختر صفاً منتهياً واجلب بياناته.'),
        Text('٢. اختر الجنس والفرع واضغط معلومات الطلبة. احفظ إعدادات الصف.'),
        Text('٣. تتم المطابقة آلياً، ثم حدد الطلاب والانتساب.'),
        Text('٤. راجع ملخص التسجيل وأكد الوجهة. يمكنك الإيقاف والاستئناف.'),
        Text('٥. راجع النتائج وصدّر التقرير، وصحح السجلات الناقصة في EMIS.'),
        Text('في المدرسة المختلطة يؤخذ جنس الطالب من بياناته. لا يتم تعديل هوية أي سجل سابق.'),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إغلاق'))],
    ));
  }
  Future<void> _chooseNotebookReport() async {
    final pdf=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('تصدير تقرير المطابقة والإدخال'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
        OutlinedButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Excel')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('PDF'))],
    ));
    if(pdf!=null&&mounted)await _run(()=>_exportNotebookReport(pdf));
  }
  Future<void> _exportNotebookReport(bool pdf) async {
    if (!_signedInPage || !_reportReady || !NotebookPage.authenticatedProbe(await _evaluate(_pageProbe))) return;
    if (await _evaluate("window.emisNotebookActive?.() ? 'busy' : 'ok'") == 'busy') { _message('أوقف العملية أولاً.'); return; }
    if (_selected != _loadedStageId) { _message('اجلب الصف المختار أولاً.'); return; }
    final raw = await _evaluate("window.emisNotebookReport?.() ?? ''");
    if (raw.isEmpty) { _message('اجلب الصف وافحصه أولاً.'); return; }
    final data = jsonDecode(raw);
    if (data is! Map || data['checked'] != true || data['scope'] != _loadedStageId) { _message('أكمل فحص المطابقة للصف المختار أولاً.'); return; }
    if (!mounted) return;
    final year = TextEditingController();
    final principal = TextEditingController();
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('تصدير تقرير مطابقة وإدخال'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: year, decoration: const InputDecoration(labelText: 'العام الدراسي')),
        TextField(controller: principal, decoration: const InputDecoration(labelText: 'اسم مدير المدرسة')),
        const Text('يتضمن التقرير بيانات طلاب؛ احفظه في مكان آمن.'),
      ]), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حفظ'))],
    ));
    final y = year.text.trim(), p = principal.text.trim(); year.dispose(); principal.dispose();
    if (confirmed != true || !mounted) return;
    final rows = <List<String>>[];
    for (final key in ['rows','outside']) {
      final items = data[key]; if (items is! List) return;
      for (final row in items) {
        if (row is! List || row.length != 6 || row.any((x) => x is! String)) return;
        rows.add(row.cast<String>());
      }
    }
    if (rows.isEmpty) return;
    final report = TimetableExport(school: widget.schoolName, year: y, principal: p, logo: false);
    final gradeLabel=_nativeData['stageLabel']?.toString()??'';
    final tables = [TimetableTable('تقرير داخلي لمطابقة الدفتر الإلكتروني — '+gradeLabel,
      ['اسم الطالب','اسم الأم','التولد','شعبة المصدر','الشعبة المطلوبة','الحالة'], rows)];
    final bytes = pdf ? await report.pdfBytes(tables) : await report.excel(tables);
    final file = await EmisFileStorage.saveBytes(dialogTitle: 'حفظ تقرير الدفتر الإلكتروني',
      fileName: pdf ? 'notebook_report.pdf' : 'notebook_report.xlsx', bytes: bytes);
    if (file != null) _message('تم حفظ التقرير.');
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
    final native = _ready && _signedInPage && !_showOfficial && _error == null;
    // Avoid the ambient gradients and nested Stack around the platform view.
    // This is the same plain Scaffold used by the EMIS login screen.
    return Scaffold(
      appBar: EmisPageAppBar(
        title: const FittedBox(fit:BoxFit.scaleDown,alignment:AlignmentDirectional.centerStart,child:Text('الدفتر الإلكتروني',maxLines:1)),
        icon: Icons.menu_book_rounded,
        actions: [
          if (!_authenticated) IconButton(
            tooltip: 'سجل التشخيص الآمن',
            onPressed: _showDiagnostics,
            icon: const Icon(Icons.info_outline_rounded),
          ),
          if (Platform.isAndroid && !_authenticated)
            IconButton(
              tooltip: _hybrid ? 'تبديل إلى العرض الافتراضي' : 'تجربة وضع عرض آخر',
              onPressed: _working || _starting ? null : () => _run(_changeRendering),
              icon: const Icon(Icons.layers_outlined),
            ),
          if (native)
            IconButton(tooltip:'إعدادات الصف',onPressed:_working||_loadingPage||_nativeSending||_notebookActive||_selected==null||_selected!=_loadedStageId||_nativeData['scope']!=_selected?null:_openNotebookSettings,icon:const Icon(Icons.settings_outlined)),
          if (_ready)
            PopupMenuButton<String>(
              tooltip:'خيارات الدفتر',
              enabled:!_working&&!_loadingPage&&!_nativeSending&&!_notebookActive&&!_notebookEnding&&!_restoreDialogOpen,
              onSelected:(value){
                if(value=='official')unawaited(_run(_toggleOfficial));
                if(value=='staff')unawaited(_run(_openOfficialStaff));
                if(value=='refresh')unawaited(_run(_retryPage));
                if(value=='log')_showNotebookOperations();
                if(value=='report')unawaited(_chooseNotebookReport());
                if(value=='help')_showNotebookHelp();
              },
              itemBuilder:(context)=>[
                if(_signedInPage)PopupMenuItem(value:'official',child:Text(native?'الموقع الرسمي':'واجهة التطبيق')),
                if(_signedInPage&&!_notebookBatch)const PopupMenuItem(value:'staff',child:Text('الكادر — الموقع الرسمي')),
                const PopupMenuItem(value:'refresh',child:Text('إعادة تحميل الدفتر')),
                if(native&&_selected==_loadedStageId&&_nativeData['scope']==_selected)const PopupMenuItem(value:'log',child:Text('سجل العمليات')),
                if(native&&_selected==_loadedStageId&&_nativeData['checked']==true)const PopupMenuItem(value:'report',child:Text('التقارير')),
                const PopupMenuItem(value:'help',child:Text('تعليمات الاستخدام')),
              ],
            ),
        ],
      ),
      body: SafeArea(child: Column(children: [
        if (_working || _loadingPage)
          LinearProgressIndicator(
            value: _working || _loadProgress <= 0 || _loadProgress >= 100
                ? null : _loadProgress / 100,
          ),
        if(_ready&&_signedInPage&&_showOfficial&&!_schoolConfirmed&&_error==null)
          Padding(padding:const EdgeInsets.fromLTRB(12,8,12,8),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('تحقق من حساب المدرسة الظاهر أدناه: '+widget.schoolName,textAlign:TextAlign.center),
            const SizedBox(height:6),
            FilledButton.icon(onPressed:_working||_loadingPage||_nativeSending||_nativeDialogOpen?null:()=>unawaited(_run(_confirmNotebookSchool)),icon:const Icon(Icons.verified_user_outlined),label:const Text('تأكيد حساب المدرسة والعودة')),
          ])),
        if (_displayNotice != null && _error == null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(_displayNotice!, textAlign: TextAlign.center),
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
                ]),
              ),
            ),
          ),
        // Keep the platform view mounted, sized and running. The opaque native
        // layer blocks taps to the official page without disposing its controller.
        Expanded(child: Stack(fit:StackFit.expand,children:[
          Positioned.fill(child:IgnorePointer(ignoring:native,child:_browser())),
          if(native) Positioned.fill(child:Material(
            color:Theme.of(context).scaffoldBackgroundColor,child:_nativePanel())),
        ])),
      ])),
    );
  }
}
