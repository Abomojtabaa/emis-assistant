import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as win_wv;
import 'emis_options.dart';
import 'emis_loading_log.dart';
import 'emis_api_client.dart';

class EmisLiveSync extends StatefulWidget {
  final String url;
  final String mode;
  final String entity;
  final String token;
  final String? recordId;
  final bool ignoreInitialSnapshot;
  final Map<String, List<String>> aliases;
  /// Additional dropdown keys requested by the caller even when the page scan
  /// cannot classify their controls as selects (e.g. lazily rendered fields).
  final List<String> optionKeys;
  final bool singlePassOptionCapture;
  final ValueChanged<Map<String, String>> onSnapshot;
  final ValueChanged<Map<String, List<Map<String, dynamic>>>>? onOptions;
  final ValueChanged<Map<String, Map<String, dynamic>>>? onSchema;
  final ValueChanged<String>? onStatus;

  const EmisLiveSync({
    super.key,
    required this.url,
    required this.mode,
    required this.entity,
    required this.token,
    required this.aliases,
    this.optionKeys = const <String>[],
    this.singlePassOptionCapture = false,
    required this.onSnapshot,
    this.onOptions,
    this.onSchema,
    this.recordId,
    this.ignoreInitialSnapshot = false,
    this.onStatus,
  });

  @override
  State<EmisLiveSync> createState() => EmisLiveSyncState();
}

class EmisLiveSyncState extends State<EmisLiveSync> {
  final _sessionData = EmisApiClient.shared.data;
  final Set<String> _webMutations = {};
  WebViewController? _mobileController;
  win_wv.WebviewController? _windowsController;
  StreamSubscription<dynamic>? _windowsMessageSubscription;
  Timer? _windowsBridgeRetry;
  bool _windowsBridgeAttemptInProgress = false;
  bool get _isWindows => Platform.isWindows;

  bool _isTrustedEmisUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.toLowerCase() == 'emis.moedu.gov.iq' &&
        (uri.port == 443 || !uri.hasPort);
  }

  bool _ready = false;
  bool _injectingToken = false;
  bool _hasPushedValues = false;
  DateTime? _firstPushAt;

  @override
  void initState() {
    super.initState();
    if (_isWindows) {
      _initWindowsWebView();
    } else {
      _initMobileWebView();
    }
  }

  void _handleBridgeMessage(String message) {
    try {
      final decoded = jsonDecode(message);
      if (decoded is! Map) return;
      final type = '${decoded['type'] ?? ''}';
      if (type == 'mutation') {
        final id = '${decoded['requestId'] ?? ''}';
        if (id.isEmpty || id.length > 100) return;
        if (decoded['phase'] == 'begin' && _webMutations.add(id)) {
          _sessionData.beginMutation();
        } else if (decoded['phase'] == 'end' && _webMutations.remove(id)) {
          _sessionData.endMutation();
        }
        return;
      }
      if (type == 'status') {
        final statusMessage = '${decoded['message'] ?? ''}';
        widget.onStatus?.call(statusMessage);
        unawaited(EmisLoadingLog.record('حالة جسر EMIS: $statusMessage'));
        return;
      }
      if (type == 'focus') {
        widget.onStatus?.call('مزامنة الحقل: ${decoded['field'] ?? ''}');
        return;
      }
      if (type == 'schema') {
        final raw = decoded['fields'];
        if (raw is! Map) return;
        final schema = <String, Map<String, dynamic>>{};
        for (final entry in raw.entries) {
          final key = '${entry.key}'.trim();
          if (key.isEmpty || entry.value is! Map) continue;
          schema[key] = Map<String, dynamic>.from(entry.value as Map);
        }
        if (schema.isNotEmpty) widget.onSchema?.call(schema);
        return;
      }
      if (type == 'options') {
        unawaited(EmisLoadingLog.record('وصلت رسالة خيارات من WebView؛ rawKeys=${decoded['options'] is Map ? (decoded['options'] as Map).keys.join(',') : 'invalid'}'));
        final raw = decoded['options'];
        if (raw is! Map) return;
        final result = <String, List<Map<String, dynamic>>>{};
        for (final entry in raw.entries) {
          final key = '${entry.key}'.trim();
          final list = entry.value;
          if (key.isEmpty || list is! List) continue;
          final values = <Map<String, dynamic>>[];
          final seen = <String>{};
          for (final item in list) {
            final option = item is Map
                ? Map<String, dynamic>.from(item)
                : <String, dynamic>{'value': '$item', 'label': '$item'};
            final value =
                '${option['value'] ?? option['id'] ?? option['label'] ?? ''}'
                    .trim();
            final label =
                '${option['label'] ?? option['displayName'] ?? option['text'] ?? value}'
                    .trim();
            final src = '${option['_src'] ?? ''}'.trim();
            if (value.isEmpty || label.isEmpty || !seen.add('$value|$label')) continue;
            if (EmisOptions.isPlaceholderOption({'value': value, 'displayName': label})) continue;
            values.add({
              'value': value,
              'displayName': label,
              if (src.isNotEmpty) '_src': src,
              if (option['_complete'] == true) '_complete': true,
              if (option['_id'] == true) '_id': true,
            });
          }
          final rawRows = list.whereType<Map>().toList(growable: false);
          final placeholderCount = rawRows.where(EmisOptions.isPlaceholderOption).length;
          final sourceCounts = <String, int>{};
          for (final row in rawRows) {
            final source = '${row['_src'] ?? 'unknown'}'.toString().trim();
            sourceCounts[source] = (sourceCounts[source] ?? 0) + 1;
          }
          final completeCount = rawRows.where((row) => row['_complete'] == true).length;
          final safeValues = EmisOptions.filterSelectableLiveOptions(values);
          unawaited(EmisLoadingLog.recordDropdownPipeline(
            screen: 'webview_bridge', field: key, stage: 'bridge_receive',
            incomingCount: list.length, acceptedCount: safeValues.length,
            placeholderCount: placeholderCount,
            unverifiedCount: list.length - placeholderCount - safeValues.length,
            completeCount: completeCount,
            sourceCounts: sourceCounts,
            outcome: safeValues.isEmpty ? 'no_verified_options' : 'accepted',
            reason: safeValues.isEmpty ? 'الجسر لم يرسل معرفات خيارات موثوقة' : null,
          ));
          if (safeValues.isNotEmpty) result[key] = safeValues;
        }
        if (result.isNotEmpty) widget.onOptions?.call(result);
        return;
      }
      if (type != 'snapshot') return;
      if (widget.ignoreInitialSnapshot &&
          (!_hasPushedValues ||
              (_firstPushAt != null &&
                  DateTime.now().difference(_firstPushAt!) <
                      const Duration(milliseconds: 1500)))) {
        return;
      }
      final raw = decoded['fields'];
      if (raw is! Map) return;
      final snapshot = <String, String>{};
      for (final entry in raw.entries) {
        final key = '${entry.key}'.trim();
        if (key.isEmpty) continue;
        snapshot[key] = '${entry.value ?? ''}';
      }
      if (snapshot.isNotEmpty) widget.onSnapshot(snapshot);
    } catch (error, stack) {
      unawaited(EmisLoadingLog.recordRuntimeError(
        source: 'emis_live_sync_bridge', error: error, stack: stack,
      ));
    }
  }

  void _initMobileWebView() {
    final web = WebViewController();
    _mobileController = web;
    web
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..addJavaScriptChannel(
        'EmisSyncChannel',
        onMessageReceived: (message) => _handleBridgeMessage(message.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) => _isTrustedEmisUrl(request.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageStarted: (url) {
            if (!_isTrustedEmisUrl(url)) return;
            _ready = false;
            widget.onStatus?.call('جاري فتح صفحة EMIS للمزامنة...');
          },
          onPageFinished: (url) async {
            if (!_isTrustedEmisUrl(url) || _injectingToken) return;
            final reloaded = await _injectAuthentication();
            if (reloaded) return;
            await _installBridge();
            await Future<void>.delayed(const Duration(milliseconds: 500));
            await refreshSchema();
            await Future<void>.delayed(const Duration(milliseconds: 700));
            // Run a complete first pass over the live form's select fields.
            // The incremental scanner is retained for dependent/lazy options.
            await refreshAllOptions();
            widget.onStatus?.call('تم فتح نموذج EMIS وجلب بنيته وخياراته');
          },
          onWebResourceError: (error) {
            widget.onStatus?.call('تعذر تحميل صفحة EMIS: ${error.errorCode}');
            unawaited(EmisLoadingLog.record('خطأ مورد WebView: code=${error.errorCode}; description=${error.description}'));
          },
        ),
      );
    web.loadRequest(Uri.parse(widget.url));
  }

  Future<void> _initWindowsWebView() async {
    final web = win_wv.WebviewController();
    _windowsController = web;
    try {
      await web.initialize();
      await web.setBackgroundColor(Colors.transparent);
      if (mounted) setState(() {});
      _windowsMessageSubscription = web.webMessage.listen((message) {
        final text = message is String ? message : jsonEncode(message);
        _handleBridgeMessage(text);
      });
      await web.loadUrl(widget.url);
      widget.onStatus?.call('جاري فتح صفحة EMIS للمزامنة على Windows...');
      // WebView2 navigation completion can precede the application's SPA boot.
      // Retry bridge installation until the page exposes the EMIS form bridge.
      _windowsBridgeRetry?.cancel();
      var attempts = 0;
      _windowsBridgeRetry = Timer.periodic(const Duration(milliseconds: 900), (
        timer,
      ) async {
        if (!mounted || _ready || attempts++ >= 45) {
          timer.cancel();
          if (!_ready && mounted) {
            widget.onStatus?.call('تعذر تهيئة المزامنة الحية داخل WebView2.');
          }
          return;
        }
        if (_injectingToken || _windowsBridgeAttemptInProgress) return;
        _windowsBridgeAttemptInProgress = true;
        try {
          final reloaded = await _injectAuthentication();
          if (reloaded) return;
          await _installBridge();
        } finally {
          _windowsBridgeAttemptInProgress = false;
        }
        if (_ready) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          await refreshSchema();
          await Future<void>.delayed(const Duration(milliseconds: 700));
          await refreshAllOptions();
          widget.onStatus?.call('تم فتح نموذج EMIS وجلب بنيته وخياراته');
          timer.cancel();
        }
      });
    } catch (error) {
      widget.onStatus?.call('تعذر تشغيل WebView2 للمزامنة: $error');
    }
  }

  /// Public bridge used by the school-card screen for platform-independent WebView access.
  Future<dynamic> runJavaScript(String script) => _runJavaScript(script);

  /// Reloads the embedded EMIS page on both Windows and mobile.
  Future<void> reloadPage() async {
    await _runJavaScript('window.location.reload();');
  }

  Future<dynamic> _runJavaScript(String script) async {
    if (_isWindows) {
      final web = _windowsController;
      if (web == null) throw StateError('WebView2 غير مهيأ');
      return web.executeScript(script);
    }
    final web = _mobileController;
    if (web == null) throw StateError('WebView غير مهيأ');
    return web.runJavaScript(script);
  }

  Future<dynamic> _runJavaScriptReturningResult(String script) async {
    if (_isWindows) {
      final web = _windowsController;
      if (web == null) throw StateError('WebView2 غير مهيأ');
      return web.executeScript(script);
    }
    final web = _mobileController;
    if (web == null) throw StateError('WebView غير مهيأ');
    return web.runJavaScriptReturningResult(script);
  }

  Future<bool> _injectAuthentication() async {
    if (!_isWindows && !_isTrustedEmisUrl(widget.url)) return false;
    String token;
    try {
      token = EmisApiClient.shared.authorizationFor(widget.token).trim();
    } catch (_) { return false; }
    if (token.isEmpty) return false;

    final bearer =
        token.toLowerCase().startsWith('bearer ') ? token : 'Bearer $token';
    final raw = token.replaceFirst(
      RegExp(r'^Bearer\s+', caseSensitive: false),
      '',
    );

    final js = '''
(function(){
  try {
    if (sessionStorage.getItem('__EMIS_APP_AUTH_READY__') === '1') return false;
    var rawToken = ${jsonEncode(raw)};
    var bearerToken = ${jsonEncode(bearer)};
    var keys = [
      'token','access_token','accessToken','authToken','jwt',
      'Authorization','authorization','bearerToken'
    ];
    for (var i=0;i<keys.length;i++) {
      try {
        localStorage.setItem(
          keys[i],
          keys[i].toLowerCase().indexOf('authorization') >= 0
            ? bearerToken : rawToken
        );
      } catch(e) {}
      try {
        sessionStorage.setItem(
          keys[i],
          keys[i].toLowerCase().indexOf('authorization') >= 0
            ? bearerToken : rawToken
        );
      } catch(e) {}
    }
    try { localStorage.setItem('BearerToken', bearerToken); } catch(e) {}
    try { sessionStorage.setItem('BearerToken', bearerToken); } catch(e) {}
    sessionStorage.setItem('__EMIS_APP_AUTH_READY__','1');
    location.reload();
    return true;
  } catch(e) { return false; }
})();''';

    _injectingToken = true;
    try {
      final result = await _runJavaScriptReturningResult(js);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      _injectingToken = false;
      return '$result'.toLowerCase().contains('true');
    } catch (_) {
      _injectingToken = false;
      return false;
    }
  }

  Future<void> _installBridge() async {
    final aliases = jsonEncode(widget.aliases);
    final id = jsonEncode(widget.recordId ?? '');
    final mode = jsonEncode(widget.mode);
    final entity = jsonEncode(widget.entity);
    final requestedOptionKeys = jsonEncode(widget.optionKeys);
    final singlePassOptionCapture = widget.singlePassOptionCapture ? 'true' : 'false';

    final js = '''
(function(){
  try {
    window.__EMIS_APP_BRIDGE__ = {
      aliases: $aliases,
      recordId: $id,
      mode: $mode,
      entity: $entity,
      // Keep explicit startup requests available to the mutation-driven retry loop.
      requestedOptionKeys: $requestedOptionKeys,
      singlePassOptionCapture: $singlePassOptionCapture,
      opened: false,
      last: '',
      schemaLast: '',
      triedEmptySelects: {},
      optionsCollected: {},
      optionCursor: 0,
      lastSchema: {},
      groupsLast: '',
      collecting: false,
      lastPush: 0
    };

    const send = (type, payload) => {
      try {
        EmisSyncChannel.postMessage(JSON.stringify(
          Object.assign({type:type}, payload || {})
        ));
      } catch(e) {}
    };

    // Quasar يتجاهل أي Escape لا يحمل keyCode=27؛ الحدث القديم لم يكن يغلق القوائم أبداً
    // فتبقى قوائم مفتوحة تلوّث التقاط القوائم التالية.
    const pressEscape = (target) => {
      ['keydown', 'keyup'].forEach(type => {
        try {
          const ev = new KeyboardEvent(type, {key:'Escape', code:'Escape', keyCode:27, which:27, bubbles:true, cancelable:true});
          (target || document).dispatchEvent(ev);
        } catch(e) {}
      });
    };

    const norm = (s) => String(s || '')
      .replace(/[\\u064B-\\u065F\\u0670]/g,'')
      .replace(/[أإآٱ]/g,'ا')
      .replace(/ة/g,'ه')
      .replace(/ى/g,'ي')
      .replace(/[\\u06CC\\u0649]/g,'ي')
      .replace(/ک/g,'ك')
      .replace(/\\s+/g,' ')
      .trim()
      .toLowerCase();

    const textOf = (el) => {
      if (!el) return '';
      try {
        const parent = el.closest('.q-field');
        if (parent) {
          const q = parent.querySelector('.q-field__label,.q-field__native-label,[data-label]');
          if (q) {
            const clone = q.cloneNode(true);
            clone.querySelectorAll('i,svg,.q-icon,[class*=icon],button').forEach(n => n.remove());
            const label = String(clone.innerText || clone.textContent || '').replace(/\\s+/g,' ').trim();
            if (label && !/^(arrow_drop_down|expand_more|keyboard_arrow_down)\$/i.test(label)) return label;
          }
          const aria = parent.getAttribute('aria-label');
          if (aria && !/^(arrow_drop_down|expand_more|keyboard_arrow_down)\$/i.test(aria.trim())) return aria.trim();
        }
      } catch(e) {}
      try {
        const id = el.getAttribute('id');
        if (id) {
          const lab = document.querySelector('label[for="' + CSS.escape(id) + '"]');
          if (lab && (lab.innerText || lab.textContent)) return String(lab.innerText || lab.textContent).trim();
        }
      } catch(e) {}
      try {
        const lab = el.closest('label');
        if (lab && (lab.innerText || lab.textContent)) return String(lab.innerText || lab.textContent).trim();
      } catch(e) {}
      for (const a of ['aria-label','placeholder','data-label']) {
        try { const v = el.getAttribute(a); if (v && v.trim()) return v.trim(); } catch(e) {}
      }
      for (const a of ['name','id','data-cy','data-test']) {
        try { const v = el.getAttribute(a); if (v && v.trim()) return v.trim(); } catch(e) {}
      }
      return '';
    };

    const candidates = (el) => {
      const out = [];
      ['id','name','aria-label','placeholder','data-cy','data-test'].forEach(a => {
        try { const v = el.getAttribute(a); if (v) out.push(v); } catch(e) {}
      });
      const t = textOf(el); if (t) out.push(t);
      return [...new Set(out.map(norm).filter(Boolean))];
    };

    const aliases = window.__EMIS_APP_BRIDGE__.aliases || {};

    const sortedAliasKeys = Object.keys(aliases).sort((a, b) => {
      const la = Math.max(...(aliases[a] || ['']).map(s => norm(s).length), 0);
      const lb = Math.max(...(aliases[b] || ['']).map(s => norm(s).length), 0);
      return lb - la;
    });

    const fieldKey = (el) => {
      const cs = candidates(el);
      for (const k of Object.keys(aliases)) {
        const aa = (aliases[k] || []).map(norm);
        if (cs.some(c => aa.includes(c))) return k;
      }
      for (const k of sortedAliasKeys) {
        const aa = (aliases[k] || []).map(norm);
        if (cs.some(c => aa.some(a => a.length >= 4 && (c === a || c.includes(a) || a.includes(c))))) return k;
      }
      const label = String(textOf(el) || '').trim();
      const q = el.closest ? el.closest('.q-field') : null;
      const generatedId = !!(q && (el.getAttribute('id') || '').match(/^(q-|input-|select-)/i));
      if (label && (!el.getAttribute('name') || generatedId)) return label;
      const raw = (el.getAttribute('name') || el.getAttribute('id') || el.getAttribute('data-cy') || el.getAttribute('data-test') || '').trim();
      if (raw) {
        const cleaned = raw.replace(/\\[(\\d+)\\]/g,'_\$1').replace(/[^a-zA-Z0-9_]/g,'_').replace(/_+/g,'_').replace(/^_+|_+\$/g,'');
        if (cleaned) return cleaned.charAt(0).toLowerCase() + cleaned.slice(1);
      }
      return label;
    };

    const readValue = (el) => {
      try {
        if (el.tagName === 'SELECT') {
          const o = el.options && el.selectedIndex >= 0 ? el.options[el.selectedIndex] : null;
          return o ? (el.value || o.textContent || '') : (el.value || '');
        }
        const q = el.closest ? el.closest('.q-field') : null;
        if (q && q.classList.contains('q-select--multiple')) {
          const chips = [...q.querySelectorAll('.q-chip__content, .q-chip')]
            .map(x => String(x.innerText || x.textContent || '').trim())
            .filter(Boolean);
          if (chips.length) return chips.join(',');
        }
        if ('value' in el) return el.value;
        return el.textContent || '';
      } catch(e) { return ''; }
    };

    const detectKind = (el) => {
      const tag = String(el.tagName || '').toLowerCase();
      const type = String(el.type || '').toLowerCase();
      if (tag === 'select') return 'select';
      if (tag === 'textarea') return 'textarea';
      if (type === 'date') return 'date';
      if (type === 'checkbox' || type === 'radio') return 'checkbox';

      const q = el.closest ? el.closest('.q-field') : null;
      if (!q) return 'text';

      if (q.classList.contains('q-select')) return 'select';
      if (q.querySelector('.q-select')) return 'select';
      if (q.getAttribute('role') === 'combobox') return 'select';
      if (q.querySelector('[role="combobox"]')) return 'select';
      if (q.querySelector('input[aria-expanded]')) return 'select';
      if (el.getAttribute('role') === 'combobox') return 'select';

      const append = q.querySelector('.q-field__append');
      if (append) {
        const icon = append.querySelector('i, svg, .q-icon, [class*="arrow"], [class*="expand"], [class*="dropdown"]');
        if (icon) {
          const iconText = (icon.textContent || '').trim();
          const iconClass = String(icon.className || '');
          if (/arrow|expand|dropdown|drop/i.test(iconText) || /arrow|expand|dropdown|drop/i.test(iconClass)) return 'select';
        }
      }
      if (el.readOnly && q.querySelector('i, svg, .q-icon')) return 'select';
      return 'text';
    };

    const isReallyVisible = (el) => {
      if (!el) return false;
      if (el.offsetParent === null) {
        try {
          const st = window.getComputedStyle(el);
          if (st.display === 'none' || st.visibility === 'hidden') return false;
        } catch(e) { return false; }
      }
      const r = el.getBoundingClientRect();
      return r.width > 0 && r.height > 0;
    };

    // Quasar QSelect inputs can be visually collapsed while their .q-field
    // container is fully visible. Determine field visibility from the
    // container (and its ancestors), not from the internal input alone.
    const isFieldVisible = (el, field) => {
      const target = field || el;
      if (!isReallyVisible(target)) return false;
      for (let node = target; node && node !== document.body; node = node.parentElement) {
        try {
          const style = window.getComputedStyle(node);
          if (style.display === 'none' || style.visibility === 'hidden') return false;
        } catch(e) { return false; }
      }
      return true;
    };

    let lastScanTime = 0;
    let lastDomSize = 0;

    const scan = () => {
      const now = Date.now();
      const domSize = document.querySelectorAll('.q-field').length;

      if (now - lastScanTime < 80 && domSize === lastDomSize) return;
      lastScanTime = now;
      lastDomSize = domSize;

      const fields = {};
      const schema = {};
      const allInputs = [...document.querySelectorAll('input,textarea,select,[contenteditable="true"]')];
      let order = 0;
      allInputs.forEach(el => {
        const key = fieldKey(el);
        if (!key) return;
        const kind = detectKind(el);
        const q = el.closest ? el.closest('.q-field') : null;
        const isVisible = isFieldVisible(el, q);
        const v = String(readValue(el) || '');
        if (!(key in fields) || v.trim() !== '') fields[key] = v;

        let label = textOf(el) ||
          (q && q.querySelector('.q-field__label') ? q.querySelector('.q-field__label').innerText : '') ||
          key;
        label = String(label).trim();
        if (label && /^(arrow_drop_down|expand_more|keyboard_arrow_down)\$/i.test(label)) label = key;

        let opts = [];
        if (el.tagName === 'SELECT') {
          opts = [...el.options]
            .map(o => ({value: String(o.value || o.textContent || '').trim(), label: String(o.textContent || '').trim()}))
            .filter(o => o.label);
        }

        schema[key] = {
          label: label,
          type: kind,
          required: !!el.required || String(el.getAttribute('aria-required') || '') === 'true',
          value: v,
          order: order++,
          visible: isVisible,
          options: opts,
        };
      });

      const b = window.__EMIS_APP_BRIDGE__;
      const schemaShape = {};
      Object.keys(schema).forEach(k => {
        const meta = Object.assign({}, schema[k]);
        delete meta.value;
        schemaShape[k] = meta;
      });
      const schemaSerial = JSON.stringify(schemaShape);
      if (schemaSerial !== b.schemaLast) {
        b.schemaLast = schemaSerial;
        if (Object.keys(schema).length) {
          send('schema', {fields: schema, url: location.href});
        }
      }
      b.lastSchema = schema;
      scheduleOptionCollection();
      const serial = JSON.stringify(fields);
      if (serial !== b.last) { b.last = serial; send('snapshot', {fields: fields, url: location.href}); }
    };

    const nativeSet = (el, value) => {
      try {
        const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
        if (setter) setter.call(el, String(value)); else el.value = String(value);
      } catch(e) {
        try { el.value = String(value); } catch(_) {}
      }
      try { el.dispatchEvent(new Event('input', {bubbles:true})); } catch(e) {}
      try { el.dispatchEvent(new Event('change', {bubbles:true})); } catch(e) {}
      try { el.dispatchEvent(new Event('blur', {bubbles:true})); } catch(e) {}
    };

    const sleep = (ms) => new Promise(resolve => setTimeout(resolve, ms));

    const findField = (key) => {
      const wanted = norm(key);
      const aa = (aliases[key] || []).map(norm);
      const all = [...document.querySelectorAll('.q-field, input,textarea,select,[contenteditable="true"]')];
      if (key === 'employmentType') {
        // Prefer the actual select with an exact label, not a similarly named
        // status/category control. Ignore required-field decoration.
        const clean = (v) => norm(v).replace(/[＊*]/g, '').trim();
        const labels = ['employmentType', 'نوع التوظيف', 'نوع التعيين', 'نوع الملاك'].map(clean);
        const controls = all.filter(el => el.matches('select,.q-select,[role="combobox"]') ||
          (el.classList.contains('q-field') && el.querySelector('[role="combobox"],select,input[aria-expanded]')));
        for (const el of controls) {
          const field = el.closest('.q-field') || el;
          if (!isShown(field)) continue;
          if ([...candidates(el), ...candidates(field), textOf(el), textOf(field)].map(clean).some(c => labels.includes(c))) return field;
        }
      }
      for (const el of all) {
        const dynamicKey = norm(fieldKey(el));
        const cs = candidates(el);
        if (dynamicKey === wanted || cs.some(c => aa.includes(c))) {
          return el.classList?.contains('q-field') ? el : (el.closest('.q-field') || el);
        }
      }
      for (const el of all) {
        const cs = candidates(el);
        if (cs.some(c => aa.some(a => a.length >= 4 && (c === a || (c.includes(a) && !c.match(new RegExp('^' + a + '.'))))))) {
          return el.classList?.contains('q-field') ? el : (el.closest('.q-field') || el);
        }
      }
      return null;
    };

    // ===================== التقاط قوائم EMIS (القيمة الحقيقية أولاً) =====================
    // el.offsetParent يعود null لكل عنصر position:fixed (وقائمة Quasar .q-menu ثابتة الموضع)،
    // لذلك لا يصلح وحده كاختبار ظهور.
    const isShown = (el) => {
      if (!el) return false;
      try {
        if (el.offsetParent !== null) return true;
        if (el.getClientRects().length === 0) return false;
        const st = window.getComputedStyle(el);
        return st.display !== 'none' && st.visibility !== 'hidden';
      } catch(e) { return false; }
    };

    // على أجهزة الجوال يفتح Quasar قائمة الاختيار داخل dialog (.q-select__dialog) لا داخل .q-menu.
    const popupItemSelector = '.q-menu .q-item, .q-menu [role="option"], .q-select__dialog .q-item, .q-select__dialog [role="option"], [role="listbox"] .q-item, [role="listbox"] [role="option"]';

    const findPopup = (field) => {
      const inputs = [...field.querySelectorAll('input,[role="combobox"]')];
      for (const inp of inputs) {
        for (const a of ['aria-controls', 'aria-owns']) {
          const id = inp.getAttribute(a);
          if (!id) continue;
          const el = document.getElementById(id);
          if (el && isShown(el)) return el;
        }
      }
      const pool = [...document.querySelectorAll('.q-menu, .q-select__dialog, [role="listbox"]')].filter(m => {
        if (!isShown(m)) return false;
        const r = m.getBoundingClientRect();
        return r.width > 40 && r.height > 20;
      });
      return pool.length ? pool[pool.length - 1] : null;
    };

    // مكوّنات Vue لا تُكشف على DOM إلا في نسخة التطوير (أو عند تفعيل devtools للإنتاج)،
    // لذلك هذا المسار قد يعيد فارغاً على موقع الإنتاج؛ وعندها يُستعمل مسار DOM.
    const vueInstances = (field) => {
      const list = [];
      const seen = new Set();
      const roots = [field, ...field.querySelectorAll('*')];
      for (const node of roots) {
        let inst = node && (node.__vueParentComponent || (node.__vnode && node.__vnode.component) || (node._vnode && node._vnode.component));
        for (let depth = 0; inst && depth < 10 && !seen.has(inst); depth++) {
          seen.add(inst);
          list.push(inst);
          inst = inst.parent;
        }
      }
      return list;
    };

    const readVueOptions = (field) => {
      try {
        const insts = vueInstances(field);
        const rank = (i) => (i.type && /QSelect/i.test(String(i.type.name || ''))) ? 0 : 1;
        insts.sort((x, y) => rank(x) - rank(y));
        for (const inst of insts) {
          const props = inst.props || {};
          let raw = props.options;
          if (raw && !Array.isArray(raw) && Array.isArray(raw.value)) raw = raw.value;
          if (!Array.isArray(raw) || !raw.length) continue;
          const ov = props.optionValue;
          const ol = props.optionLabel;
          const pickBy = (o, spec, fallbacks) => {
            if (typeof spec === 'function') { try { return spec(o); } catch(e) {} }
            if (o && typeof o === 'object') {
              if (typeof spec === 'string' && o[spec] !== undefined && o[spec] !== null) return o[spec];
              for (const k of fallbacks) {
                if (o[k] !== undefined && o[k] !== null && String(o[k]).trim() !== '') return o[k];
              }
              return undefined;
            }
            return o;
          };
          const out = [];
          const seen = new Set();
          for (const o of raw) {
            if (o === null || o === undefined) continue;
            const value = pickBy(o, ov, ['value', 'id', 'code', 'shortName', 'name']);
            const label = pickBy(o, ol, ['label', 'displayName', 'name', 'text', 'shortName', 'value']);
            const v = String(value === null || value === undefined ? '' : value).trim();
            const l = String(label === null || label === undefined ? v : label).trim();
            if (!v || !l || seen.has(v) ||
                /^(اختر|select|search|no options?|no data|no records|message|لا توجد خيارات|لا توجد بيانات|لا توجد عناصر|لا تتوفر خيارات)\$/i.test(l)) continue;
            seen.add(v);
            out.push({value: v, label: l, _src: 'vue', _complete: false});
          }
          if (out.length) return out;
        }
      } catch(e) {}
      return [];
    };

    // مجموعات الاختيار (q-option-group: radio/checkbox) لا تحتوي q-select فلا تُلتقط بالنقر.
    const groupLabelOf = (g) => {
      const clean = (el) => {
        if (!el) return '';
        const c = el.cloneNode(true);
        c.querySelectorAll('input,.q-option-group,.q-radio,.q-checkbox,.q-toggle,i,svg,.q-icon,button').forEach(n => n.remove());
        return String(c.innerText || c.textContent || '').replace(/\\s+/g, ' ').trim();
      };
      let node = g;
      for (let depth = 0; node && depth < 4; depth++, node = node.parentElement) {
        let prev = node.previousElementSibling;
        for (let i = 0; prev && i < 3; i++, prev = prev.previousElementSibling) {
          const t = clean(prev);
          if (t && t.length <= 120) return t;
        }
        const own = node.querySelector(':scope > .q-field__label, :scope > label, :scope > .text-subtitle1, :scope > .text-subtitle2, :scope > .text-caption');
        const t2 = clean(own);
        if (t2) return t2;
      }
      return '';
    };

    const keyForLabel = (label) => {
      const c = norm(label);
      if (!c) return '';
      for (const k of Object.keys(aliases)) {
        if ((aliases[k] || []).map(norm).includes(c)) return k;
      }
      for (const k of sortedAliasKeys) {
        const aa = (aliases[k] || []).map(norm);
        if (aa.some(a => a.length >= 4 && (c === a || c.includes(a) || a.includes(c)))) return k;
      }
      return String(label || '').trim();
    };


    // Capture real dropdown catalogs from the same-origin API responses used by
    // EMIS itself. This covers lazy/dependent QSelects whose options never exist
    // in the DOM until a parent field is selected.
    const networkKeyFor = (raw) => {
      const normalized = norm(raw).replace(/[^a-z0-9\u0600-\u06FF]/g, '');
      const special = {
        currentemploymentstatus: 'employmentStatus',
        employmentstatus: 'employmentStatus',
        statustype: 'employmentStatus',
        employmenttype: 'employmentType',
        employeecategory: 'employeeCategory',
        currentposition: 'currentPosition',
        employmentgrade: 'employmentGrade',
        employeeclassification: 'classification'
      };
      const key = special[normalized] || keyForLabel(raw);
      return key && (window.__EMIS_APP_BRIDGE__.requestedOptionKeys || []).includes(key)
        ? key : '';
    };
    const networkSeen = new Set();
    const networkExtractRows = (raw, key, allowTextValues, completeCatalog) => {
      if (!Array.isArray(raw) || !raw.length || !key) return [];
      const identifierNames = new Set(['id','code','key','employmenttypeid','employmentstatusid','categoryid','statusid','optionid','itemid','lookupid','classificationid','positionid','gradeid']);
      const valueNames = new Set(['value', ...identifierNames, 'shortname']);
      const labelNames = new Set(['label','displayname','name','text','title','description','arabicname','displaynamearabic','optionname','statusname','employmentstatusname','typename','categoryname','positionname','gradename','shortname']);
      const rows = [];
      const seen = new Set();
      for (const item of raw.slice(0, 1000)) {
        let value = '';
        let label = '';
        let hasId = false;
        if (item !== null && typeof item === 'object' && !Array.isArray(item)) {
          const props = {};
          Object.keys(item).forEach(k => {
            props[norm(k).replace(/[^a-z0-9\u0600-\u06FF]/g, '')] = item[k];
          });
          for (const name of valueNames) {
            if (props[name] !== undefined && props[name] !== null && String(props[name]).trim()) {
              value = String(props[name]).trim();
              hasId = identifierNames.has(name);
              break;
            }
          }
          for (const name of labelNames) {
            if (props[name] !== undefined && props[name] !== null && String(props[name]).trim()) {
              label = String(props[name]).trim();
              break;
            }
          }
          if (!label) label = value;
        } else if (typeof item === 'string' || typeof item === 'number') {
          label = String(item).trim();
          if (allowTextValues) value = label;
        }
        if (!value && label && allowTextValues) value = label;
        if (!value || !label || /^(no options?|no data|no records|message|لا توجد خيارات|لا توجد بيانات|لا توجد عناصر)\$/i.test(label)) continue;
        if (seen.has(value)) continue;
        seen.add(value);
        rows.push({
          value: value,
          label: label,
          _src: 'network',
          _id: hasId,
          _complete: completeCatalog === true
        });
      }
      // Reject arbitrary business records: an option response must be mostly
      // recognizable value/label pairs, not a list of people or transactions.
      return rows.length && rows.length >= Math.ceil(Math.min(raw.length, 8) * 0.5)
        ? rows : [];
    };
    const captureNetworkPayload = (url, payload) => {
      try {
        const parsedUrl = new URL(String(url || ''), location.href);
        if (parsedUrl.origin !== location.origin || parsedUrl.pathname.indexOf('/api/') < 0) return;
        const requested = new Set(window.__EMIS_APP_BRIDGE__.requestedOptionKeys || []);
        if (!requested.size) return;
        const found = {};
        const routePart = decodeURIComponent(parsedUrl.pathname.split('/').filter(Boolean).pop() || '');
        const routeKey = networkKeyFor(routePart);
        const isSelectOptionRoute = /\/api\/selectoption\/[^/]+\$/i.test(parsedUrl.pathname);
        const walk = (node, inheritedKey, depth) => {
          if (depth > 7 || node === null || node === undefined) return;
          if (Array.isArray(node)) {
            const allowTextValues = isSelectOptionRoute || inheritedKey !== routeKey;
            const rows = networkExtractRows(node, inheritedKey, allowTextValues, allowTextValues);
            if (rows.length) {
              found[inheritedKey] = rows;
              return;
            }
            node.slice(0, 80).forEach(child => walk(child, inheritedKey, depth + 1));
            return;
          }
          if (typeof node !== 'object') return;
          Object.keys(node).slice(0, 100).forEach(name => {
            const child = node[name];
            const childKey = networkKeyFor(name) || inheritedKey;
            walk(child, childKey, depth + 1);
          });
        };
        walk(payload, routeKey, 0);
        const filtered = {};
        Object.keys(found).forEach(key => {
          if (requested.has(key) && found[key].length) filtered[key] = found[key];
        });
        if (!Object.keys(filtered).length) return;
        const signature = parsedUrl.pathname + '|' + JSON.stringify(filtered);
        if (networkSeen.has(signature)) return;
        networkSeen.add(signature);
        if (networkSeen.size > 100) networkSeen.delete(networkSeen.values().next().value);
        send('options', {options: filtered});
      } catch(e) {}
    };
    const installNetworkCapture = () => {
      if (window.__EMIS_NETWORK_CAPTURE_INSTALLED__) return;
      window.__EMIS_NETWORK_CAPTURE_INSTALLED__ = true;
      let mutationCounter = 0;
      const mutationId = (method, url) => {
        try {
          const parsed = new URL(url, location.href);
          if (parsed.origin !== 'https://emis.moedu.gov.iq' ||
              !parsed.pathname.toLowerCase().startsWith('/api/') ||
              ['GET','HEAD','OPTIONS'].includes(String(method || 'GET').toUpperCase())) return null;
          return String(Date.now()) + '-' + String(++mutationCounter);
        } catch(e) { return null; }
      };
      const mutationSignal = (id, phase) => {
        if (id) send('mutation', {requestId: id, phase: phase});
      };
      try {
        const originalFetch = window.fetch;
        if (typeof originalFetch === 'function') {
          window.fetch = function() {
            const args = arguments;
            const id = mutationId((args[1] && args[1].method) || (args[0] && args[0].method),
                (args[0] && args[0].url) || args[0]);
            mutationSignal(id, 'begin');
            let pending;
            try { pending = originalFetch.apply(this, args); }
            catch(e) { mutationSignal(id, 'end'); throw e; }
            return pending.then(response => {
              try {
                const url = response.url || (args[0] && args[0].url) || args[0];
                const contentType = response.headers && response.headers.get('content-type') || '';
                if (/json/i.test(contentType)) {
                  response.clone().text().then(body => {
                    if (body && body.length <= 400000) {
                      try { captureNetworkPayload(url, JSON.parse(body)); } catch(e) {}
                    }
                  }).catch(() => {});
                }
              } catch(e) {}
              return response;
            }).finally(() => mutationSignal(id, 'end'));
          };
        }
      } catch(e) {}
      try {
        const proto = XMLHttpRequest.prototype;
        const originalOpen = proto.open;
        const originalSend = proto.send;
        proto.open = function(method, url) {
          this.__emisCaptureUrl = url;
          this.__emisCaptureMethod = method;
          return originalOpen.apply(this, arguments);
        };
        proto.send = function() {
          const id = mutationId(this.__emisCaptureMethod, this.__emisCaptureUrl);
          mutationSignal(id, 'begin');
          try { this.addEventListener('loadend', () => mutationSignal(id, 'end'), {once: true}); } catch(e) {}
          try {
            this.addEventListener('loadend', function() {
              try {
                let payload = this.responseType === 'json' ? this.response : null;
                if (!payload) {
                  const body = this.responseText;
                  if (!body || body.length > 400000) return;
                  payload = JSON.parse(body);
                }
                captureNetworkPayload(this.responseURL || this.__emisCaptureUrl, payload);
              } catch(e) {}
            }, {once: true});
          } catch(e) {}
          try { return originalSend.apply(this, arguments); }
          catch(e) { mutationSignal(id, 'end'); throw e; }
        };
      } catch(e) {}
    };
    installNetworkCapture();

    const readOptionGroups = () => {
      const result = {};
      try {
        document.querySelectorAll('.q-option-group').forEach(g => {
          if (!isShown(g)) return;
          const opts = [];
          const seen = new Set();
          g.querySelectorAll('.q-radio, .q-checkbox, .q-toggle').forEach(item => {
            const input = item.querySelector('input');
            const lab = item.querySelector('.q-radio__label, .q-checkbox__label, .q-toggle__label');
            const label = String((lab && (lab.innerText || lab.textContent)) || item.innerText || item.textContent || '').replace(/\\s+/g, ' ').trim();
            let value = input ? String(input.getAttribute('value') || '').trim() : '';
            if (!value || value === 'on') value = label;
            if (!label || !value || seen.has(value)) return;
            seen.add(value);
            opts.push({value: value, label: label, _src: 'group', _complete: true});
          });
          if (!opts.length) return;
          const key = keyForLabel(groupLabelOf(g));
          if (key && !result[key]) result[key] = opts;
        });
      } catch(e) {}
      return result;
    };

    const readQSelectOptions = async (key) => {
      const field = findField(key);
      if (!field) {
        if (key === 'employmentType') send('status', {message:'employmentType: field not found'});
        return [];
      }
      let fromVue = [];
      try {
        // 1) Native HTML select: option.value is the actual submitted value.
        // For the four confirmed text-valued fields, use option text only when
        // the site leaves value empty; never synthesize numeric IDs.
        const nativeSelect = field.matches && field.matches('select')
          ? field : field.querySelector('select');
        if (nativeSelect && nativeSelect.options && nativeSelect.options.length) {
          const nativeValues = [];
          const nativeSeen = new Set();
          for (const option of [...nativeSelect.options]) {
            const label = String(option.textContent || '').replace(/\s+/g, ' ').trim();
            if (!label || /^(اختر|select|no options?|no data|no records|message|لا توجد خيارات|لا توجد بيانات|لا توجد عناصر|لا تتوفر خيارات)\$/i.test(label)) continue;
            let value = String(option.value || '').trim();
            let src = 'attr';
            if (!value && ['employmentType', 'employeeCategory', 'currentPosition', 'employmentGrade'].includes(key)) {
              value = label;
              src = 'text';
            }
            if (!value || nativeSeen.has(value)) continue;
            nativeSeen.add(value);
            nativeValues.push({value: value, label: label, _src: src, _complete: true});
          }
          if (nativeValues.length) return nativeValues;
        }

        // 2) Vue props are only a partial snapshot: QSelect supports lazy loading
        // and filtering, so never treat props.options alone as a complete catalog.
        fromVue = readVueOptions(field);

        // 3) Open the control and inspect its actual selectable DOM rows.
        pressEscape(document);
        await sleep(120);
        field.scrollIntoView({block:'center', inline:'nearest'});
        await sleep(80);

        const targets = [
          field.querySelector('.q-field__append .q-icon'),
          field.querySelector('.q-field__control'),
          field.querySelector('[role="combobox"]'),
          field.querySelector('.q-field__native'),
          field.querySelector('input'),
          field
        ].filter(Boolean);

        let popup = null;
        for (const target of targets) {
          try { target.click(); } catch(e) {}
          for (let attempt = 0; attempt < 10; attempt++) {
            await sleep(100);
            popup = findPopup(field);
            if (popup) break;
          }
          if (popup) break;
        }
        const values = [];
        const seen = new Set();
        const mergeVueSnapshot = (snapshot) => {
          (snapshot || []).forEach(option => {
            const value = String(option.value || '').trim();
            if (!value || seen.has(value)) return;
            seen.add(value);
            values.push(Object.assign({}, option));
          });
        };
        // Re-read the component AFTER opening it. EMIS often fills dependent
        // QSelect options only when the popup is opened; the earlier snapshot
        // can therefore be empty or stale.
        mergeVueSnapshot(fromVue);
        mergeVueSnapshot(readVueOptions(field));
        if (!popup) {
          if (key === 'employmentType') send('status', {message:'employmentType: popup not opened; vue count=' + values.length});
          return values;
        }
        if (key === 'employmentType') {
          // A QSelect with use-input may be filtering by the current text.
          // Clear only the search query, not the selected model value.
          const search = popup.querySelector('input:not([readonly]):not([type="hidden"])') ||
            field.querySelector('input.q-field__input:not([readonly])');
          if (search && search.value && search.type !== 'hidden') {
            nativeSet(search, '');
            await sleep(350);
            popup = findPopup(field) || popup;
          }
        }
        const collect = () => {
          popup.querySelectorAll('.q-item, [role="option"]').forEach(x => {
            const clone = x.cloneNode(true);
            clone.querySelectorAll('i,svg,.q-icon,[class*=icon],button').forEach(n => n.remove());
            const label = String(clone.innerText || clone.textContent || '').replace(/\\s+/g,' ').trim();
            if (!label || /^(اختر|select|search|arrow_drop_down|expand_more)\$/i.test(label) || /^(no options?|no data|no records|message|لا توجد خيارات|لا توجد بيانات|لا توجد عناصر|لا تتوفر خيارات)\$/i.test(label)) return;
            let value = String(x.getAttribute('data-value') || x.getAttribute('data-id') || x.getAttribute('value') || '').trim();
            let src = value ? 'attr' : 'dom';
            if (!value) {
              let node = x;
              for (let depth = 0; depth < 5 && node && !value; depth++, node = node.parentElement) {
                const vnode = node.__vnode || node._vnode;
                const props = vnode && (vnode.props || (vnode.component && vnode.component.props));
                const item = props && (props.item || props.opt || props.option || props);
                if (item && typeof item === 'object') {
                  const candidate = item.value ?? item.id ?? item.code ?? item.shortName;
                  if (candidate !== undefined && candidate !== null) { value = String(candidate).trim(); src = 'vue'; }
                }
              }
            }
            if (!value) {
              // For these four fields, the selectable text itself is the
              // EMIS value; do not mistake it for an unverified generic label.
              value = label;
              src = ['employmentType', 'employeeCategory', 'currentPosition', 'employmentGrade'].includes(key)
                ? 'text' : 'dom';
            }
            if (!seen.has(value)) { seen.add(value); values.push({value: value, label: label, _src: src}); }
          });
        };
        collect();

        const hasVirtualScroll = !!popup.querySelector(
          '.q-virtual-scroll, .q-virtual-scroll__content, [data-virtual-scroll]'
        );
        // Inspect all descendants: Quasar may put the actual scroll container
        // on a wrapper not covered by its standard class names.
        const scrollers = [popup, ...popup.querySelectorAll('*')];
        // Quasar places the real scroll viewport on an overflow container,
        // which is not necessarily the popup root or the virtual-scroll content.
        const scrollable = scrollers.filter(sc => {
          try {
            const style = window.getComputedStyle(sc);
            const overflow = String(style.overflowY || style.overflow || '');
            return /(auto|scroll)/i.test(overflow) &&
              sc.scrollHeight > sc.clientHeight + 4 && sc.clientHeight > 20;
          } catch(e) { return false; }
        });
        const scroller = scrollable.sort((a, b) => b.clientHeight - a.clientHeight)[0] ||
          scrollers.find(sc => sc.scrollHeight > sc.clientHeight + 4) || null;
        // Never call a virtualized list complete unless its actual scroll
        // viewport reached the end and the component's option array was reread.
        let reachedEnd = !scroller && !hasVirtualScroll;
        if (scroller) {
          reachedEnd = false;
          let unchanged = 0;
          for (let i = 0; i < 120 && unchanged < 4; i++) {
            const before = seen.size;
            scroller.scrollTop = Math.min(scroller.scrollTop + scroller.clientHeight * 0.8, scroller.scrollHeight);
            await sleep(120);
            collect();
            // QSelect may append another server page to props.options after
            // scrolling. Merge the full reactive options array, not just the
            // currently rendered virtual-scroll slice.
            mergeVueSnapshot(readVueOptions(field));
            unchanged = seen.size === before ? unchanged + 1 : 0;
            if (scroller.scrollTop + scroller.clientHeight >= scroller.scrollHeight - 2 && unchanged >= 2) { reachedEnd = true; break; }
          }
        }
        // One last Vue read after the scroll settles captures options appended
        // by lazy-loading handlers. A Vue snapshot is authoritative only after
        // the popup has been opened and its real scroll viewport was exhausted.
        await sleep(160);
        mergeVueSnapshot(readVueOptions(field));
        // القائمة تُعدّ "كاملة" فقط بعد الوصول الفعلي إلى نهايتها.
        values.forEach(v => {
          v._complete = reachedEnd &&
            (v._src === 'vue' || v._src === 'attr' || v._src === 'text' ||
             (v._src === 'group' && String(v.value) !== String(v.label)));
        });

        pressEscape(document);
        await sleep(150);
        pressEscape(document.activeElement);
        await sleep(100);
        return values;
      } catch (e) {
        send('status', {message: 'فشل قراءة خيارات الحقل ' + key + ': ' + String(e)});
        try { pressEscape(document); } catch(_) {}
        return [];
      }
    };

    const collectOptions = async (keys) => {
      const b = window.__EMIS_APP_BRIDGE__;
      let waited = 0;
      while (b.collecting && waited < 8000) { await sleep(150); waited += 150; }
      if (b.collecting) { scheduleOptionCollection(); return {}; }
      b.collecting = true;
      const out = {};
      try {
        const groups = readOptionGroups();
        for (const key of keys) {
          let values = groups[key] || [];
          if (key === 'employmentType' || !values.length) {
            const captured = await readQSelectOptions(key);
            if (captured.length) values = captured;
          }
          // A placeholder-only Vue response is not a successful capture.
          values = values.filter(v => {
            const label = String(v.label || v.displayName || '').trim();
            return label && !/^(اختر|select|search|no options?|no data|no records|message|لا توجد خيارات|لا توجد بيانات|لا توجد عناصر|لا تتوفر خيارات)\$/i.test(label);
          });
          if (values.length) {
            out[key] = values;
            // Only a confirmed complete snapshot stops retries. A partial Vue
            // props array or a virtualized popup that did not reach its end
            // must not freeze the field at an incomplete option count.
            // The current official screenshot contains ten employment types.
            // A shorter capture is partial, even when the popup reached its end.
            if (key === 'employmentType' && values.length < 10) {
              values.forEach(v => { v._complete = false; });
              delete b.optionsCollected[key];
              send('status', {message:'employmentType: incomplete live catalog (' + values.length + '/10)'});
            } else if (values.some(value => value._complete === true)) {
              b.optionsCollected[key] = values.length;
            }
          }
        }
      } finally {
        b.collecting = false;
      }
      if (Object.keys(out).length) {
        send('options', {options: out});
        send('status', {message: 'تم جلب خيارات EMIS: ' + Object.keys(out).map(k => k + '(' + out[k].length + ')').join(', ')});
      } else {
        send('status', {message: 'لم يعثر جسر EMIS على خيارات ظاهرة للحقول: ' + keys.join(', ')});
      }
      return out;
    };

    // إعادة محاولة متدرجة بدل محاولات ثلاث لمرة واحدة: القوائم المعتمدة على قوائم أخرى
    // أو المحمّلة كسولاً تظهر بعد أن يكون المسح الأول قد استهلك محاولاته.
    let optTimer = null;
    const scheduleOptionCollection = () => {
      if (optTimer) return;
      optTimer = setTimeout(async () => {
        optTimer = null;
        const b = window.__EMIS_APP_BRIDGE__;
        if (b.singlePassOptionCapture) return;
        if (b.collecting) { scheduleOptionCollection(); return; }
        if (Date.now() - (b.lastPush || 0) < 4000) { scheduleOptionCollection(); return; }
        const groups = readOptionGroups();
        const gs = JSON.stringify(groups);
        if (gs !== b.groupsLast && Object.keys(groups).length) {
          b.groupsLast = gs;
          send('options', {options: groups});
        }
        const schema = b.lastSchema || {};
        const schemaKeys = Object.keys(schema).filter(k => {
          const m = schema[k];
          if (!m || m.type !== 'select' || !m.visible) return false;
          if ((m.options || []).length > 0) return false;
          if (b.optionsCollected[k]) return false;
          return (b.triedEmptySelects[k] || 0) < 8;
        });
        // Explicitly requested keys must be retried even when the first DOM scan
        // did not expose them (late-rendered/dependent Quasar controls).
        const requestedKeys = (b.requestedOptionKeys || []).filter(k =>
          !b.optionsCollected[k] && (b.triedEmptySelects[k] || 0) < 24
        );
        const allKeys = Array.from(new Set(requestedKeys.concat(schemaKeys)));
        if (!allKeys.length) return;
        // Round-robin batches prevent early keys from starving later keys.
        const start = (b.optionCursor || 0) % allKeys.length;
        const keys = [];
        for (let i = 0; i < Math.min(4, allKeys.length); i++) {
          keys.push(allKeys[(start + i) % allKeys.length]);
        }
        b.optionCursor = (start + keys.length) % allKeys.length;
        keys.forEach(k => { b.triedEmptySelects[k] = (b.triedEmptySelects[k] || 0) + 1; });
        await collectOptions(keys);
        if ((b.requestedOptionKeys || []).some(k =>
            !b.optionsCollected[k] && (b.triedEmptySelects[k] || 0) < 24)) scheduleOptionCollection();
        const exhausted = (b.requestedOptionKeys || []).filter(k =>
          (b.triedEmptySelects[k] || 0) >= 24 && !b.optionsCollected[k]
        );
        if (exhausted.length) {
          const details = exhausted.map(k => {
            const field = findField(k);
            if (field) {
              const control = field.matches && field.matches('input,select,textarea,[role="combobox"]')
                ? field : (field.querySelector('input,select,textarea,[role="combobox"]') || field);
              const label = textOf(control) || textOf(field) || '';
              const disabled = !!(control.disabled || control.hasAttribute('disabled') ||
                control.getAttribute('aria-disabled') === 'true' ||
                field.classList?.contains('q-field--disabled') ||
                field.querySelector('.q-field__control[aria-disabled="true"]'));
              const readonly = !!(control.readOnly || control.hasAttribute('readonly'));
              return k + ':found:' + detectKind(control) +
                ':visible:' + isShown(field) +
                ':disabled:' + disabled +
                ':readonly:' + readonly +
                ':tag:' + String(control.tagName || '').toLowerCase() +
                ':name:' + String(control.getAttribute('name') || '') +
                ':id:' + String(control.getAttribute('id') || '') +
                ':label:' + String(label).slice(0, 80);
            }
            // If alias matching fails, report the rendered field labels and disabled
            // state so a disabled/dependent control is not misreported as absent.
            const candidates = [...document.querySelectorAll('.q-field')]
              .filter(el => isShown(el))
              .map(el => {
                const control = el.querySelector('input,select,textarea,[role="combobox"]') || el;
                const label = textOf(control) || textOf(el) ||
                  String(el.innerText || el.textContent || '').replace(/\\s+/g, ' ').trim();
                const disabled = !!(control.disabled || control.hasAttribute('disabled') ||
                  control.getAttribute('aria-disabled') === 'true' ||
                  el.classList.contains('q-field--disabled') ||
                  el.querySelector('.q-field__control[aria-disabled="true"]'));
                return {label: String(label).slice(0, 60), disabled: disabled,
                  kind: detectKind(control), id: String(control.getAttribute('id') || ''),
                  name: String(control.getAttribute('name') || '')};
              })
              .filter(x => x.label)
              .slice(0, 35);
            return k + ':not-matched;visibleFields:' + JSON.stringify(candidates).slice(0, 1800);
          });
          send('status', {message: 'تعذر التقاط بعض القوائم بعد إعادة الفحص: ' + details.join('؛ ')});
        }
      }, 350);
    };
    // ====================================================================================

    window.__EMIS_APP_BRIDGE__.collectOptions = (keys) => collectOptions(keys || []);
    window.__EMIS_APP_BRIDGE__.scanNow = () => scan();

    window.__EMIS_APP_BRIDGE__.setFields = (values) => {
      const bridge = window.__EMIS_APP_BRIDGE__;
      const vals = values || {};
      // Avoid starving option collection with identical periodic form pushes.
      // Restrict the change to forms explicitly requesting employment types.
      if ((bridge.requestedOptionKeys || []).includes('employmentType')) {
        if (bridge.collecting) return;
        const serial = JSON.stringify(vals);
        if (serial === bridge.lastEmploymentPush) return;
        bridge.lastEmploymentPush = serial;
      }
      bridge.lastPush = Date.now();
      for (const [key, value] of Object.entries(vals)) {
        const best = findField(key);
        if (!best) continue;
        try {
          const qfield = best.closest ? best.closest('.q-field') : null;
          const qnative = qfield ? qfield.querySelector('.q-field__native') : null;
          if (qfield && qnative && qfield.classList.contains('q-select')) {
            const rawWanted = String(value ?? '');
            const multiple = qfield.classList.contains('q-select--multiple');
            const wantedValues = multiple
              ? rawWanted.split(',').map(x => norm(x)).filter(Boolean)
              : [norm(rawWanted)];
            const currentValues = multiple
              ? [...qfield.querySelectorAll('.q-chip__content, .q-chip')]
                  .map(x => norm(x.innerText || x.textContent || '')).filter(Boolean)
              : [norm(qnative.value || '')];
            if (wantedValues.join('|') === currentValues.join('|')) continue;
            qfield.scrollIntoView({block:'center', inline:'nearest'});
            (qfield.querySelector('.q-field__control') || qnative || qfield).click();
            setTimeout(() => {
              const choose = (wanted) => {
                const items = [...document.querySelectorAll(popupItemSelector)];
                const item = items.find(o => {
                  const text = norm(o.innerText || o.textContent || '');
                  const attrs = ['data-value','data-id','value','aria-label'].map(a => norm(o.getAttribute(a) || ''));
                  return text === wanted || (wanted.length >= 2 && text.startsWith(wanted)) || attrs.includes(wanted);
                });
                if (item) item.click();
              };
              if (multiple) {
                wantedValues.forEach((wanted, index) => setTimeout(() => choose(wanted), index * 180));
                setTimeout(() => pressEscape(document), wantedValues.length * 180 + 160);
              } else {
                choose(wantedValues[0] || '');
                setTimeout(() => pressEscape(document), 180);
              }
            }, 120);
          } else if (best.tagName === 'SELECT') {
            const wanted = String(value ?? '');
            const option = [...best.options].find(o =>
              String(o.value) === wanted || norm(o.textContent) === norm(wanted)
            );
            if (option && (best.value !== option.value || norm(best.options[best.selectedIndex]?.textContent) !== norm(value))) {
              best.value = option.value;
              best.dispatchEvent(new Event('input', {bubbles:true}));
              best.dispatchEvent(new Event('change', {bubbles:true}));
            }
          } else if (best.isContentEditable) {
            if (norm(best.textContent) === norm(String(value ?? ''))) continue;
            best.textContent = String(value ?? '');
            best.dispatchEvent(new InputEvent('input', {bubbles:true, inputType:'insertText', data: String(value ?? '')}));
          } else {
            if (String(best.value ?? '') === String(value ?? '')) continue;
            nativeSet(best, value ?? '');
          }
        } catch(e) {}
      }
      scan();
      setTimeout(scan, 200);
      setTimeout(scan, 500);
      setTimeout(scan, 1000);
      setTimeout(scan, 2000);
      setTimeout(scan, 3500);
    };

    window.__EMIS_APP_BRIDGE__.focusField = (key) => {
      const best = findField(key);
      if (!best) return false;
      try {
        best.scrollIntoView({block:'center', inline:'nearest'});
        best.focus();
        best.click();
        send('focus', {field: key});
        return true;
      } catch(e) { return false; }
    };

    const clickText = (patterns) => {
      const els = [...document.querySelectorAll('button,a,[role="button"],.q-btn,.q-item,[tabindex]')];
      for (const el of els) {
        if (!isShown(el)) continue;
        const t = norm([
          el.innerText, el.textContent, el.getAttribute('aria-label'),
          el.getAttribute('title'), el.getAttribute('data-tooltip'),
          el.getAttribute('data-original-title')
        ].filter(Boolean).join(' '));
        if (patterns.some(p => p.test(t))) {
          try { el.click(); return true; } catch(e) {}
        }
      }
      return false;
    };

    const openTarget = () => {
      const b = window.__EMIS_APP_BRIDGE__;
      if (b.opened) return true;
      // Employment status is edited in a dialog on the management page, not
      // in the Add Teacher form. Open that read-only dialog so its real QSelect
      // catalog can be captured from the same component that users see.
      if (b.entity === 'statusDialog') {
        const opened = clickText([
          /تحديث\\s+الحالة\\s+الوظيفية/,
          /تعديل\\s+الحالة\\s+الوظيفية/,
          /تغيير\\s+الحالة\\s+الوظيفية/,
          /تحديث\\s+الحالة/,
          /تعديل\\s+الحالة/
        ]);
        if (opened) {
          b.opened = true;
          send('status', {message: 'تم فتح نافذة تحديث الحالة الوظيفية لقراءة خيارات EMIS'});
          return true;
        }
        return false;
      }
      const currentPath = norm(location.pathname);
      if (b.mode === 'add' && currentPath.includes('/management/add')) {
        b.opened = true;
        send('status', {message: 'تم فتح نموذج الإضافة الفعلي في EMIS'});
        return true;
      }
      const id = norm(b.recordId);
      if (!id) return false;
      if (currentPath.includes('/management/edit/') && currentPath.includes(id)) {
        b.opened = true;
        send('status', {message: 'تم تحميل نموذج التعديل من EMIS'});
        return true;
      }
      return false;
    };

    let scanTimer = null;
    const scheduleScan = (delay) => {
      if (scanTimer) clearTimeout(scanTimer);
      scanTimer = setTimeout(() => { scanTimer = null; scan(); }, delay || 100);
    };

    // خيارات بعض قوائم EMIS تتغير بعد اختيار نوع الموظف أو التحصيل الدراسي
    // أو أي حقل أبوي آخر. أعد التقاط القوائم الحية بعد كل اختيار، بدلاً من
    // الاحتفاظ بنتائج المسح الأول طوال عمر النموذج.
    let dependentOptionsTimer = null;
    const queueDependentOptionsRefresh = () => {
      if (dependentOptionsTimer) clearTimeout(dependentOptionsTimer);
      dependentOptionsTimer = setTimeout(async () => {
        dependentOptionsTimer = null;
        const b = window.__EMIS_APP_BRIDGE__;
        if (!b || b.collecting) return;
        const keys = Object.keys(b.lastSchema || {}).filter(k => {
          const meta = b.lastSchema[k];
          return meta && meta.type === 'select' && meta.visible;
        });
        b.optionsCollected = {};
        b.triedEmptySelects = {};
        b.groupsLast = '';
        if (keys.length) await collectOptions(keys);
      }, 300);
    };

    document.addEventListener('input', scan, true);
    document.addEventListener('change', (e) => {
      const target = e.target;
      if (target && (target.tagName === 'SELECT' || target.closest?.('.q-select'))) {
        queueDependentOptionsRefresh();
      }
      scan();
    }, true);
    document.addEventListener('click', (e) => {
      if (e.target && e.target.closest?.(popupItemSelector)) {
        queueDependentOptionsRefresh();
      }
    }, true);
    document.addEventListener('blur', () => scheduleScan(80), true);
    document.addEventListener('focusin', (e) => {
      const key = fieldKey(e.target);
      if (key) send('focus', {field: key});
    }, true);

    const findFormContainers = () => {
      const candidates = document.querySelectorAll('.q-page, .q-card, form, .q-form, [class*="form-container"]');
      const containers = [];
      candidates.forEach(c => {
        if (c.offsetParent !== null && c.getBoundingClientRect().height > 100) {
          containers.push(c);
        }
      });
      return containers.length ? containers : [document.body];
    };

    const observers = [];
    const startObservers = () => {
      observers.forEach(o => { try { o.disconnect(); } catch(e) {} });
      observers.length = 0;
      const containers = findFormContainers();
      containers.forEach(container => {
        const obs = new MutationObserver(mutations => {
          let relevant = false;
          for (const m of mutations) {
            if (m.type === 'childList') {
              for (const node of m.addedNodes) {
                if (node.nodeType === 1) {
                  if (node.matches?.('.q-field, input, select, textarea') ||
                      node.querySelector?.('.q-field, input, select, textarea')) {
                    relevant = true;
                    break;
                  }
                }
              }
            } else if (m.type === 'attributes') {
              const target = m.target;
              if (target.matches?.('.q-field, .q-field__native, input, select, textarea') ||
                  target.closest?.('.q-field')) {
                relevant = true;
              }
            }
            if (relevant) break;
          }
          if (relevant) scheduleScan(100);
        });
        obs.observe(container, {
          subtree: true,
          childList: true,
          attributes: true,
          attributeFilter: ['class', 'aria-expanded', 'aria-hidden', 'style', 'disabled', 'readonly', 'value']
        });
        observers.push(obs);
      });
    };

    const openAndScan = () => {
      const b = window.__EMIS_APP_BRIDGE__;
      const opened = openTarget();
      if (opened && !b.opened) b.opened = true;
      if (opened) startObservers();
      scan();
    };

    let tries = 0;
    const bootstrapTimer = setInterval(() => {
      tries++;
      openAndScan();
      const maxBootstrapChecks = window.__EMIS_APP_BRIDGE__.singlePassOptionCapture ? 3 : 30;
      if (window.__EMIS_APP_BRIDGE__.opened || tries > maxBootstrapChecks) {
        clearInterval(bootstrapTimer);
        setInterval(() => {
          if (document.hidden) return;
          scan();
        }, 2000);
      }
    }, 400);

    let lastHref = location.href;
    setInterval(() => {
      if (location.href !== lastHref) {
        lastHref = location.href;
        window.__EMIS_APP_BRIDGE__.opened = false;
        window.__EMIS_APP_BRIDGE__.last = '';
        window.__EMIS_APP_BRIDGE__.schemaLast = '';
        scheduleScan(500);
      }
    }, 800);

    scan();
    send('status', {message: 'جسر المزامنة الذكي جاهز'});
  } catch(e) {
    try {
      EmisSyncChannel.postMessage(JSON.stringify({
        type: 'status', message: 'خطأ في جسر المزامنة: ' + e
      }));
    } catch(_) {}
  }
})();''';

    try {
      if (_isWindows) {
        await _runJavaScript(r'''(function(){
          if (!window.EmisSyncChannel && window.chrome && window.chrome.webview) {
            window.EmisSyncChannel = {
              postMessage: function(message) {
                try { window.chrome.webview.postMessage(String(message)); } catch (_) {}
              }
            };
          }
        })();''');
      }
      await _runJavaScript(js);
      final installed = await _runJavaScriptReturningResult(
        'Boolean(window.__EMIS_APP_BRIDGE__ && window.__EMIS_APP_BRIDGE__.scanNow)',
      );
      _ready = '$installed'.toLowerCase().contains('true');
    } catch (_) {
      _ready = false;
    }
  }

  Future<void> refreshOptions(List<String> keys) async {
    if (!_ready || keys.isEmpty) return;
    final encoded = jsonEncode(keys);
    final js = '''
(function(){
  try {
    if(window.__EMIS_APP_BRIDGE__ && window.__EMIS_APP_BRIDGE__.collectOptions) {
      var keys = $encoded;
      for (var i = 0; i < keys.length; i++) {
        window.__EMIS_APP_BRIDGE__.triedEmptySelects[keys[i]] = 0;
        delete window.__EMIS_APP_BRIDGE__.optionsCollected[keys[i]];
      }
      window.__EMIS_APP_BRIDGE__.collectOptions(keys);
    }
  } catch(e) {}
})();''';
    try {
      await _runJavaScript(js);
    } catch (_) {}
  }

  /// يلتقط قوائم جميع حقول الاختيار الموجودة في نموذج EMIS، بما فيها
  /// الحقول التي تقع أسفل الصفحة أو داخل أقسام النموذج.
  Future<void> refreshAllOptions() async {
    if (!_ready) return;
    final requestedKeys = jsonEncode(widget.optionKeys);
    final js = '''
(function(){
  try {
    var b = window.__EMIS_APP_BRIDGE__;
    if (!b || !b.collectOptions) return;
    var scanned = Object.keys(b.lastSchema || {}).filter(function(k){
      var m = b.lastSchema[k];
      return m && m.type === 'select';
    });
    // Also probe explicitly requested fields: a Quasar control may be present
    // but absent from the first schema scan, especially when rendered lazily.
    var requested = $requestedKeys;
    var keys = Array.from(new Set(scanned.concat(requested)));
    keys.forEach(function(k){ b.triedEmptySelects[k] = 0; });
    if (keys.length) b.collectOptions(keys);
  } catch(e) {}
})();''';
    try {
      await _runJavaScript(js);
    } catch (_) {}
  }

  Future<void> refreshSchema() async {
    if (!_ready) return;
    try {
      await _runJavaScript(
        '''(function(){try{if(window.__EMIS_APP_BRIDGE__ && window.__EMIS_APP_BRIDGE__.scanNow) window.__EMIS_APP_BRIDGE__.scanNow();}catch(e){}})();''',
      );
    } catch (_) {}
  }

  Future<void> pushValues(Map<String, String> values) async {
    if (!_ready || values.isEmpty) return;
    final encoded = jsonEncode(values);
    final js = '''
(function(){
  try {
    if(window.__EMIS_APP_BRIDGE__ && window.__EMIS_APP_BRIDGE__.setFields){
      window.__EMIS_APP_BRIDGE__.setFields($encoded);
    }
  } catch(e) {}
})();''';
    try {
      await _runJavaScript(js);
      _hasPushedValues = true;
      _firstPushAt ??= DateTime.now();
    } catch (_) {}
  }

  Future<void> focusField(String key) async {
    if (!_ready || key.trim().isEmpty) return;
    final js = '''
(function(){
  try {
    if(window.__EMIS_APP_BRIDGE__ && window.__EMIS_APP_BRIDGE__.focusField){
      window.__EMIS_APP_BRIDGE__.focusField(${jsonEncode(key)});
    }
  } catch(e) {}
})();''';
    try {
      await _runJavaScript(js);
    } catch (_) {}
  }

  @override
  void dispose() {
    for (final _ in _webMutations) { _sessionData.endMutation(); }
    _webMutations.clear();
    _windowsBridgeRetry?.cancel();
    final messageSubscription = _windowsMessageSubscription;
    if (messageSubscription != null) {
      unawaited(messageSubscription.cancel());
    }
    final web = _windowsController;
    if (web != null) {
      unawaited(web.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Opacity(
        opacity: 0.01,
        child: SizedBox(
          width: 390,
          height: 720,
          child: _isWindows
              ? (_windowsController != null &&
                      _windowsController!.value.isInitialized
                  ? win_wv.Webview(_windowsController!)
                  : const SizedBox.shrink())
              : (_mobileController != null
                  ? WebViewWidget(controller: _mobileController!)
                  : const SizedBox.shrink()),
        ),
      ),
    );
  }
}
