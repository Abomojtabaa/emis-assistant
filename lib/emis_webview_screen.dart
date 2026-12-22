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

  const EmisWebviewScreen({
    super.key,
    this.startAtLogin = false,
    this.forceLegalDisclaimer = false,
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

  bool get _isWindows => Platform.isWindows;

  bool _isTrustedEmisUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.toLowerCase() == 'emis.moedu.gov.iq' &&
        (uri.port == 443 || !uri.hasPort);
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
              var raw = localStorage.getItem(keys[i]);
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
            var raw = localStorage.getItem('auth');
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

        if (location.protocol !== 'https:' || location.hostname !== 'emis.moedu.gov.iq') return null;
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
                    style: const TextStyle(fontSize: 16, height: 1.9),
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
        // Logout path: clear the persistent WebView2 profile before loading EMIS.
        await _winController.clearCookies();
        await _winController.clearCache();
        await _winController.addScriptToExecuteOnDocumentCreated(
          r'''(function(){
          try { localStorage.clear(); } catch (_) {}
          try { sessionStorage.clear(); } catch (_) {}
        })();''',
        );
      }
      await _winController.loadUrl(_targetUrl);
      _winUrlSub = _winController.url.listen((_) {
        if (!_handoffSent) _injectTokenScanner();
      });
      if (mounted) setState(() => _isLoading = false);
      _injectTokenScanner();
    } catch (e) {
      debugPrint('تعذرت تهيئة WebView على Windows.');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _initMobileWebView() {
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

  void _handleAuthMessage(String raw) {
    if (_handoffSent || !mounted || raw.trim().isEmpty) return;

    try {
      final decoded = jsonDecode(raw);
      final data = decoded is String ? jsonDecode(decoded) : decoded;
      if (data is! Map) return;
      final schoolId = data['schoolId']?.toString().trim();
      final token = data['token']?.toString().trim();
      final refreshToken = data['refreshToken']?.toString().trim();

      if (schoolId == null ||
          schoolId.isEmpty ||
          token == null ||
          token.isEmpty) {
        return;
      }

      _handoffSent = true;
      EmisApiClient.resetSession(token: token, refreshToken: refreshToken);
      _scanTimer?.cancel();

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => LoadingDataScreen(
            token: token,
            refreshToken: refreshToken?.isEmpty == true ? null : refreshToken,
            schoolId: schoolId,
          ),
        ),
      );
    } catch (e) {
      debugPrint('تعذر إكمال قراءة بيانات جلسة EMIS.');
    }
  }

  void _injectTokenScanner() {
    if (_isWindows) {
      _winController.executeScript(_tokenScannerJs).then((result) {
        if (result != null && result.toString().trim().isNotEmpty) {
          _handleAuthMessage(result.toString());
        }
      }).catchError((_) {});
      return;
    }

    try {
      _controller?.runJavaScript(_tokenScannerJs);
    } catch (_) {}
  }

  @override
  void dispose() {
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
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.white,
                fontSize: 15,
              ),
            ),
            SizedBox(height: 2),
            Text(
              'تطبيق مساعد مستقل غير تابع لوزارة التربية',
              style: TextStyle(color: Color(0xFFD9DFEF), fontWeight: FontWeight.w700, fontSize: 10),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            onPressed: () {
              _handoffSent = false;
              if (_isWindows) {
                setState(() => _isLoading = true);
                _winController.reload().whenComplete(() {
                  if (mounted) setState(() => _isLoading = false);
                });
              } else {
                _controller?.reload();
              }
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          if (_isWindows)
            _winController.value.isInitialized
                ? win_wv.Webview(_winController)
                : const SizedBox.shrink()
          else if (_controller != null)
            WebViewWidget(controller: _controller!),
          if (_isLoading) const Center(child: CircularProgressIndicator()),
        ],
      ),
    );
  }
}
