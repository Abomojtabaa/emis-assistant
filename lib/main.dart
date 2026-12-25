import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:webview_windows/webview_windows.dart' as wv;

import 'app_core.dart';
import 'emis_page_design.dart';
import 'app_performance_monitor.dart';
import 'app_keyboard_navigation.dart';
import 'app_navigator.dart';
import 'intro_screen.dart';
import 'emis_loading_log.dart';

void _installGlobalErrorDiagnostics() {
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    debugPrint('EMIS Flutter framework error: ${details.exceptionAsString()}');
    unawaited(EmisLoadingLog.recordRuntimeError(
      source: 'FlutterError.onError',
      error: details.exception,
      stack: details.stack,
    ));
    if (details.stack != null) {
      debugPrintStack(stackTrace: details.stack);
    }
  };

  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    debugPrint('EMIS uncaught asynchronous/platform error: $error');
    unawaited(EmisLoadingLog.recordRuntimeError(
      source: 'PlatformDispatcher.onError',
      error: error,
      stack: stack,
    ));
    debugPrintStack(stackTrace: stack);
    return true;
  };

  ErrorWidget.builder = (FlutterErrorDetails details) {
    final message = details.exceptionAsString();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0xFF070913),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: Color(0xFFF87171),
                  size: 42,
                ),
                const SizedBox(height: 14),
                const Text(
                  'تعذر عرض هذه الصفحة بسبب خطأ داخلي',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontFamily: 'Cairo', 
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  message,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.left,
                  style: const TextStyle(fontFamily: 'Cairo', 
                    color: Color(0xFFFCA5A5),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  };
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  EmisPerformanceMonitor.start();
  _installGlobalErrorDiagnostics();
  // Show the native Flutter window immediately. Loading preferences before
  // runApp can leave an invisible process in the taskbar if a Windows plugin
  // stalls during first-run initialization.
  runApp(const EmisAssistantApp());
  unawaited(AppCore.ensureLoaded().catchError((Object error, StackTrace stack) {
    debugPrint('EMIS startup settings initialization failed: $error');
    debugPrintStack(stackTrace: stack);
    unawaited(EmisLoadingLog.recordRuntimeError(
      source: 'AppCore.ensureLoaded during startup',
      error: error,
      stack: stack,
    ));
  }));
}

class EmisAssistantApp extends StatefulWidget {
  const EmisAssistantApp({super.key});

  @override
  State<EmisAssistantApp> createState() => _EmisAssistantAppState();
}

class _EmisAssistantAppState extends State<EmisAssistantApp> {
  final GlobalKey<NavigatorState> _navKey = emisNavigatorKey;
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  Widget _home() {
    // Authentication and school selection are handled by IntroScreen /
    // EmisWebviewScreen. AppCore intentionally does not own a duplicate session.
    return const IntroScreen();
  }

  ThemeData _lightTheme() => EmisDesign.theme(Brightness.light);

  ThemeData _darkTheme() => EmisDesign.theme(Brightness.dark);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppCore.themeNotifier,
      builder: (context, mode, _) {
        return MaterialApp(
          navigatorKey: _navKey,
          scaffoldMessengerKey: _messengerKey,
          debugShowCheckedModeBanner: false,
          title: 'مساعد EMIS',
          themeMode: mode,
          theme: _lightTheme(),
          darkTheme: _darkTheme(),
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, child) {
            final safeChild = child ?? const SizedBox.shrink();
            return Directionality(
              textDirection: TextDirection.rtl,
              child: AppKeyboardNavigation(
                child: _WindowsWebViewOverlayHost(child: safeChild),
              ),
            );
          },
          home: _home(),
        );
      },
    );
  }
}

class _WindowsWebViewOverlayHost extends StatefulWidget {
  final Widget child;

  const _WindowsWebViewOverlayHost({required this.child});

  @override
  State<_WindowsWebViewOverlayHost> createState() =>
      _WindowsWebViewOverlayHostState();
}

class _WindowsWebViewOverlayHostState
    extends State<_WindowsWebViewOverlayHost> {
  wv.WebviewController? _controller;
  StreamSubscription<String>? _urlSub;
  StreamSubscription<wv.WebErrorStatus>? _errorSub;
  bool _initialized = false;
  bool _loading = false;
  bool _active = false;
  String? _statusText;
  String? _currentUrl;
  String? _lastCallbackUrl;
  DateTime? _lastCallbackTime;
  Completer<String?>? _authCompleter;
  Timer? _pollTimer;

  static bool get _supported => !kIsWeb && defaultTargetPlatformIsWindows();

  static bool defaultTargetPlatformIsWindows() {
    return AppCore.isWindows;
  }

  @override
  void initState() {
    super.initState();
    if (_supported) {
      AppCore.windowsWebViewAuthHandler = _authenticateInWebView;
    }
  }

  @override
  void dispose() {
    if (AppCore.windowsWebViewAuthHandler == _authenticateInWebView) {
      AppCore.windowsWebViewAuthHandler = null;
    }
    _pollTimer?.cancel();
    _urlSub?.cancel();
    _errorSub?.cancel();
    final c = _controller;
    _controller = null;
    if (c != null) {
      unawaited(c.dispose());
    }
    super.dispose();
  }

  Future<bool> _ensureController() async {
    if (!_supported) return false;
    if (_initialized && _controller != null) return true;
    try {
      final controller = wv.WebviewController();
      await controller.initialize();
      await controller.setPopupWindowPolicy(wv.WebviewPopupWindowPolicy.allow);
      _urlSub?.cancel();
      _errorSub?.cancel();
      _urlSub = controller.url.listen(_onUrlChanged);
      _errorSub = controller.onLoadError.listen((status) {
        if (!mounted || !_active) return;
        setState(() {
          _loading = false;
          _statusText = 'تعذر تحميل الصفحة ($status). يمكنك إعادة المحاولة.';
        });
      });
      _controller = controller;
      _initialized = true;
      return true;
    } catch (e) {
      _statusText = 'تعذر تهيئة متصفح Windows WebView2: $e';
      return false;
    }
  }

  void _onUrlChanged(String url) {
    if (url.isEmpty) return;
    _currentUrl = url;
    if (_authCompleter != null && !_authCompleter!.isCompleted) {
      if (url.contains('token=') ||
          url.contains('access_token=') ||
          url.contains('emis.moedu.gov.iq/centers') ||
          url.contains('emis.moedu.gov.iq/dashboard')) {
        final now = DateTime.now();
        if (_lastCallbackUrl == url &&
            _lastCallbackTime != null &&
            now.difference(_lastCallbackTime!).inMilliseconds < 500) {
          return;
        }
        _lastCallbackUrl = url;
        _lastCallbackTime = now;
        _finishAuth(url);
        return;
      }
    }
    if (mounted && _active) {
      setState(() {});
    }
  }

  void _startTokenPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 700), (_) async {
      final completer = _authCompleter;
      final controller = _controller;
      if (completer == null || completer.isCompleted || controller == null) {
        _pollTimer?.cancel();
        return;
      }
      try {
        final raw = await controller.executeScript('''
          (() => {
            try {
              const keys = Object.keys(localStorage || {});
              for (const k of keys) {
                const v = localStorage.getItem(k) || '';
                if (v.includes('eyJ') || k.toLowerCase().includes('token') || k.toLowerCase().includes('auth')) {
                  return JSON.stringify({ href: location.href, key: k, val: v });
                }
              }
            } catch (_) {}
            return JSON.stringify({ href: location.href });
          })()
        ''');
        if (raw is String && raw.isNotEmpty) {
          if (raw.contains('eyJ') ||
              raw.contains('access_token') ||
              raw.contains('/centers/')) {
            _finishAuth(raw);
          }
        }
      } catch (_) {}
    });
  }

  void _finishAuth(String? resultUrl) {
    _pollTimer?.cancel();
    final completer = _authCompleter;
    _authCompleter = null;
    if (mounted) {
      setState(() {
        _active = false;
        _loading = false;
      });
    }
    if (completer != null && !completer.isCompleted) {
      completer.complete(resultUrl);
    }
  }

  Future<String?> _authenticateInWebView(String initialUrl) async {
    if (!_supported) return null;
    if (_authCompleter != null && !_authCompleter!.isCompleted) {
      _authCompleter!.complete(null);
    }
    final completer = Completer<String?>();
    _authCompleter = completer;

    setState(() {
      _active = true;
      _loading = true;
      _currentUrl = initialUrl;
      _statusText = 'جاري فتح بوابة تسجيل الدخول في EMIS...';
    });

    final ready = await _ensureController();
    if (!ready || _controller == null) {
      _finishAuth(null);
      return completer.future;
    }

    try {
      await _controller!.loadUrl(initialUrl);
      if (mounted) {
        setState(() {
          _loading = false;
          _statusText = null;
        });
      }
      _startTokenPolling();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _statusText = 'تعذر فتح الرابط: $e';
        });
      }
    }

    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported || !_active) {
      return widget.child;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: Material(
            color: isDark ? const Color(0xFF0B1020) : const Color(0xFFF6F8FC),
            child: SafeArea(
              child: Column(
                children: [
                  Container(
                    height: 54,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF111827)
                          : const Color(0xFF1A4B8C),
                      border: Border(
                        bottom: BorderSide(
                          color: isDark
                              ? const Color(0xFF1E293B)
                              : const Color(0xFF153E75),
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'إغلاق',
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () => _finishAuth(null),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _currentUrl ?? 'تسجيل الدخول إلى EMIS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontFamily: 'Cairo', 
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'إعادة تحميل',
                          icon: const Icon(
                            Icons.refresh_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () async {
                            final c = _controller;
                            if (c != null) {
                              setState(() => _loading = true);
                              await c.reload();
                              if (mounted) setState(() => _loading = false);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  if (_loading) const LinearProgressIndicator(minHeight: 2.5),
                  if (_statusText != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _statusText!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w600),
                      ),
                    ),
                  Expanded(
                    child: _controller != null
                        ? wv.Webview(_controller!)
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
