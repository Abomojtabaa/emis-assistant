import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Central keyboard-navigation policy for keyboard focus traversal in EMIS.
class AppKeyboardNavigation extends StatelessWidget {
  const AppKeyboardNavigation({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: Shortcuts(
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): NextFocusIntent(),
            SingleActivator(LogicalKeyboardKey.numpadEnter): NextFocusIntent(),
          },
          child: child,
        ),
      );
}
