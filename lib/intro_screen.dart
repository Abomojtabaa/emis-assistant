import 'dart:async';
import 'emis_page_design.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'emis_webview_screen.dart';
// BEGIN WINDOWS_GUEST_IMPORTS
import 'app_core.dart';
import 'guest_demo_screen.dart';
// END WINDOWS_GUEST_IMPORTS

class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key});

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;
  bool _hasNavigatedToEntryOptions = false;
  bool _showEntryOptions = false;
  bool _probeFinished=false,_videoFinished=false;
  Timer? _probeTimer;
  Widget? _restored;

  // BEGIN WINDOWS_GUEST_POLICY
  bool get _guestEnabled => !AppCore.isWindows &&
      const bool.fromEnvironment('EMIS_ENABLE_GUEST', defaultValue: true);
  // END WINDOWS_GUEST_POLICY

  @override
  void initState() {
    super.initState();
    _probeTimer=Timer(const Duration(seconds:8),_finishProbe);
    _initVideoPlayer();
  }

  Future<void> _initVideoPlayer() async {
    _controller = VideoPlayerController.asset('assets/intro.mp4');
    try {
      await _controller.initialize();
      if (mounted) {
        setState(() => _isInitialized = true);
        await _controller.play();
        _controller.setLooping(false);
      }
    } catch (_) {
      _navigateToEntryOptions();
    }
    _controller.addListener(() {
      if (_controller.value.isInitialized &&
          _controller.value.position >= _controller.value.duration) {
        _navigateToEntryOptions();
      }
    });
  }

  void _navigateToEntryOptions() {
    if(!mounted)return;
    _videoFinished=true;
    _completeStartup();
  }

  void _finishProbe(){
    if(!mounted||_probeFinished)return;
    setState(()=>_probeFinished=true);
    _completeStartup();
  }

  void _onRestored(Widget next){
    if(!mounted||_probeFinished)return;
    _restored=next;
    _probeTimer?.cancel();
    _finishProbe();
  }

  void _completeStartup(){
    if(!mounted||!_videoFinished||!_probeFinished||_hasNavigatedToEntryOptions)return;
    _hasNavigatedToEntryOptions=true;
    if(_restored!=null){
      final next=_restored!;
      Navigator.pushReplacement(context,MaterialPageRoute(builder:(_)=>next));
    }else{
      setState(()=>_showEntryOptions=true);
    }
  }

  void _openNormalLogin() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EmisWebviewScreen(skipStartupRestore:true)),
    );
  }

  // BEGIN WINDOWS_GUEST_ROUTE
  void _openGuestMode() {
    if (!_guestEnabled) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const GuestDemoScreen()),
    );
  }
  // END WINDOWS_GUEST_ROUTE

  @override
  void dispose() {
    _probeTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_showEntryOptions) {
      return EmisPageScaffold(
        forceDark: true,
        backgroundColor: const Color(0xFF070913),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.school_rounded,
                        color: Color(0xFFA855F7), size: 62),
                    const SizedBox(height: 18),
                    const Text('مساعد EMIS',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontFamily: 'Cairo', 
                            color: Colors.white,
                            fontSize: 27,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 10),
                    Text(_guestEnabled ? 'اختر طريقة الدخول للمتابعة' : 'سجّل الدخول إلى حسابك للمتابعة',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontWeight: FontWeight.w700, fontSize: 15)),
                    const SizedBox(height: 34),
                    FilledButton.icon(
                      onPressed: _openNormalLogin,
                      icon: const Icon(Icons.login_rounded),
                      label: const Text('تسجيل الدخول'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(54),
                        backgroundColor: const Color(0xFF7E22CE),
                      ),
                    ),
                    // BEGIN WINDOWS_GUEST_WIDGETS
                    if (_guestEnabled) ...[
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: _openGuestMode,
                        icon: const Icon(Icons.visibility_rounded),
                        label: const Text('الدخول كضيف'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFE9D5FF),
                          side: const BorderSide(color: Color(0xFFA855F7)),
                          minimumSize: const Size.fromHeight(54),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text('يمكنك استعراض البيئة التجريبية دون تسجيل الدخول.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontFamily: 'Cairo', color: Color(0xFFD9DFEF), fontWeight: FontWeight.w700, fontSize: 12)),
                    ],
                    // END WINDOWS_GUEST_WIDGETS
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit:StackFit.expand,children:[
        if(!_probeFinished) IgnorePointer(child:ExcludeSemantics(child:EmisWebviewScreen(onSilentRestored:_onRestored))),
        ColoredBox(color:Colors.black,child:Center(
        child: _isInitialized
            ? SizedBox.expand(
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: _controller.value.size.width,
                    height: _controller.value.size.height,
                    child: VideoPlayer(_controller),
                  ),
                ),
              )
            : const CircularProgressIndicator(color: Colors.white),
      )),
      ]),
    );
  }
}
