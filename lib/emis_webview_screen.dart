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
  bool _failed = false;
  static const _students = "location.origin==='https://edustd.ur.gov.iq' && "
      "['/studentssch','/studentssch/'].includes(location.pathname)";
  String _progress = '';

  @override
  void initState() {
    super.initState();
    _start();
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
          onNavigationRequest: (request) =>
              !request.isMainFrame || NotebookPage.allows(request.url)
                  ? NavigationDecision.navigate : NavigationDecision.prevent,
        ));
      }
      if (!mounted) return;
      setState(() => _ready = true);
      await _open(NotebookPage.login);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    if (_ready && Platform.isWindows) _win.dispose();
    super.dispose();
  }

  Future<void> _open(NotebookPage page) async {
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
    dynamic decoded = jsonDecode(result.toString());
    if (decoded is String) decoded = jsonDecode(decoded);
    return decoded['value'] as String;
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

  Future<void> _loadGrade(int grade) async {
    const check = "($_students) ? (window.emisNotebookBusy?.() ? 'busy' : 'ok') : 'wrong'";
    final state = await _evaluate(check);
    if (state != 'ok') {
      _message(state == 'busy' ? 'أنه الدفعة الحالية أولاً.' : 'سجّل الدخول وافتح صفحة الطلاب أولاً.');
      return;
    }
    final scanner = EmisStudentScan(schoolId: widget.schoolId, token: widget.token);
    final stages = await scanner.academicStages();
    if (!mounted) return;
    final options = stages.where((stage) =>
        NotebookScreen.gradeOf(geoOptionLabel(stage)) == grade).toList();
    if (options.isEmpty) {
      _message('الصف المطلوب غير متاح في هذه المدرسة.');
      return;
    }
    final id = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('جلب طلاب من ${widget.schoolName}'),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Text('تأكد من تطابق المدرسة في الدفتر. سيستبدل الجلب قائمة المراجعة دون تسجيل الطلاب.'),
          ),
          for (final option in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, geoOptionId(option)),
              child: Text(geoOptionLabel(option)),
            ),
          SimpleDialogOption(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        ],
      ),
    );
    if (!mounted || id == null) return;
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
    Widget button(String label, Future<void> Function() action) => TextButton(
      onPressed: !_ready || _working ? null : () => _run(action),
      child: Text(label),
    );
    return Scaffold(
      appBar: const EmisPageAppBar(title: Text('الدفتر الإلكتروني'), icon: Icons.menu_book_rounded),
      body: SafeArea(child: Column(children: [
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          for (final page in NotebookPage.values)
            button(page.label, () => _switchPage(page)),
        ])),
        Wrap(children: [
          button('جلب الثالث المتوسط', () => _loadGrade(3)),
          button('جلب السادس الإعدادي', () => _loadGrade(6)),
        ]),
        Text(_progress.isEmpty ? 'مدرسة EMIS: ${widget.schoolName}' : _progress),
        if (_working) const LinearProgressIndicator(),
        Expanded(child: _failed
            ? const Center(child: Text('تعذر فتح المتصفح المدمج'))
            : !_ready ? const Center(child: CircularProgressIndicator())
            : Platform.isWindows ? win_wv.Webview(_win)
            : WebViewWidget(controller: _mobile!)),
      ])),
    );
  }
}
