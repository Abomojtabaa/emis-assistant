import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_core.dart';

/// Shared visual language, derived from TeachersListScreen.
/// The original page widgets and their business logic remain unchanged.
class EmisDesign {
  EmisDesign._();

  static const purple = Color(0xFFA855F7);
  static const gold = Color(0xFFF59E0B);
  static const emerald = Color(0xFF10B981);
  static const blue = Color(0xFF3B82F6);

  static Color background(bool dark) =>
      dark ? const Color(0xFF070913) : const Color(0xFFF2F5FA);
  static Color card(bool dark) =>
      dark ? const Color(0xFF141829) : Colors.white;
  static Color foreground(bool dark) =>
      dark ? Colors.white : const Color(0xFF0F172A);

  static Color muted(bool dark) =>
      dark ? const Color(0xFFD9DFEF) : const Color(0xFF475569);

  static BoxDecoration panelDecoration(bool dark, {Color accent = purple}) {
    final gradient = LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: dark
          ? [const Color(0xFF141829), Color.lerp(const Color(0xFF0F1322), accent, .08)!]
          : [Colors.white, Color.lerp(const Color(0xFFF8FAFC), accent, .04)!],
    );
    return BoxDecoration(
      gradient: AppCore.isWindows ? null : gradient,
      color: AppCore.isWindows ? AppCore.windowsGradientFallback(gradient) : null,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: accent.withOpacity(dark ? .48 : .34), width: 1.3),
      boxShadow: [BoxShadow(color: accent.withOpacity(dark ? .12 : .07),
        blurRadius: 16, offset: const Offset(0, 5))],
    );
  }

  static TextTheme typography(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final base = ThemeData(brightness: brightness, useMaterial3: true).textTheme;
    TextStyle bold(TextStyle? style, double size, FontWeight weight, {bool secondary = false}) =>
        (style ?? const TextStyle(fontFamily: 'Cairo', )).copyWith(
          fontFamily: 'Cairo', fontSize: size, fontWeight: weight,
          color: secondary ? muted(dark) : foreground(dark),
          letterSpacing: 0, height: 1.35,
        );
    return base.copyWith(
      displayLarge: bold(base.displayLarge, 48, FontWeight.w900),
      displayMedium: bold(base.displayMedium, 40, FontWeight.w900),
      displaySmall: bold(base.displaySmall, 32, FontWeight.w900),
      headlineLarge: bold(base.headlineLarge, 28, FontWeight.w900),
      headlineMedium: bold(base.headlineMedium, 24, FontWeight.w900),
      headlineSmall: bold(base.headlineSmall, 21, FontWeight.w900),
      titleLarge: bold(base.titleLarge, 19, FontWeight.w900),
      titleMedium: bold(base.titleMedium, 16, FontWeight.w800),
      titleSmall: bold(base.titleSmall, 15, FontWeight.w800),
      bodyLarge: bold(base.bodyLarge, 16, FontWeight.w700),
      bodyMedium: bold(base.bodyMedium, 14, FontWeight.w700),
      bodySmall: bold(base.bodySmall, 12, FontWeight.w700, secondary: true),
      labelLarge: bold(base.labelLarge, 14, FontWeight.w800),
      labelMedium: bold(base.labelMedium, 13, FontWeight.w700),
      labelSmall: bold(base.labelSmall, 12, FontWeight.w700, secondary: true),
    );
  }

  static LinearGradient headerGradient(bool dark) => LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: dark
        ? const [Color(0xFF221535), Color(0xFF161A30), Color(0xFF112A2E)]
        : const [Colors.white, Color(0xFFF5F3FF), Color(0xFFEDE9FE)],
  );

  static ThemeData theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: purple,
      brightness: brightness,
      surface: card(dark),
    ).copyWith(
      onSurface: foreground(dark),
      onSurfaceVariant: muted(dark),
      outline: purple.withOpacity(dark ? .8 : .7),
      outlineVariant: purple.withOpacity(dark ? .48 : .34),
    );
    final type = typography(brightness);
    final border = purple.withOpacity(dark ? .48 : .34);
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: border),
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: BorderSide(color: border),
    );
    return ThemeData(
      useMaterial3: true,
      fontFamily: 'Cairo',
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: background(dark),
      appBarTheme: AppBarTheme(
        backgroundColor: card(dark),
        foregroundColor: foreground(dark),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: card(dark),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: shape,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
        labelStyle: type.bodyMedium?.copyWith(color: muted(dark)),
        floatingLabelStyle: type.labelLarge?.copyWith(color: scheme.primary),
        hintStyle: type.bodyMedium?.copyWith(color: muted(dark)),
        helperStyle: type.bodySmall,
        errorStyle: type.bodySmall?.copyWith(color: scheme.error),
        prefixIconColor: scheme.primary,
        suffixIconColor: scheme.primary,
        fillColor: dark ? const Color(0xFF0F1322) : const Color(0xFFF8FAFC),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: purple, width: 1.8),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          minimumSize: const Size(0, 46),
          textStyle: TextStyle(fontFamily: 'Cairo', fontSize: 14, fontWeight: FontWeight.w800),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          side: BorderSide(color: border),
          minimumSize: const Size(0, 44),
          textStyle: TextStyle(fontFamily: 'Cairo', fontSize: 14, fontWeight: FontWeight.w800),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      textTheme: type,
      primaryTextTheme: type,
      listTileTheme: ListTileThemeData(
        titleTextStyle: type.titleMedium,
        subtitleTextStyle: type.bodySmall,
        leadingAndTrailingTextStyle: type.labelLarge,
        iconColor: scheme.primary,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: card(dark),
        surfaceTintColor: Colors.transparent,
        shape: shape,
        titleTextStyle: type.titleLarge,
        contentTextStyle: type.bodyMedium,
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          textStyle: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800, fontSize: 14),
        ),
      ),
      chipTheme: ChipThemeData(
        labelStyle: type.labelMedium,
        secondaryLabelStyle: type.labelMedium,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: scheme.primary,
        unselectedLabelColor: muted(dark),
        labelStyle: type.labelLarge,
        unselectedLabelStyle: type.labelMedium,
        indicatorColor: scheme.primary,
      ),
    );
  }
}

/// Content section with the same gradient, border, icon and hierarchy as
/// teacher-management cards. This is presentation only.
class EmisSection extends StatelessWidget {
  const EmisSection({
    super.key, required this.title, required this.icon,
    required this.children, this.subtitle, this.accent = EmisDesign.purple,
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final List<Widget> children;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: EmisDesign.panelDecoration(dark, accent: accent),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 42, height: 42,
            decoration: BoxDecoration(
              color: accent.withOpacity(.14), shape: BoxShape.circle,
              border: Border.all(color: accent.withOpacity(.5)),
            ),
            child: Icon(icon, color: dark ? accent : Color.lerp(accent, Colors.black, .28), size: 22),
          ),
          const SizedBox(width: 11),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
              if (subtitle != null)
                Text(subtitle!, style: theme.textTheme.bodySmall),
            ],
          )),
        ]),
        if (children.isNotEmpty) ...[
          const SizedBox(height: 14),
          ...children,
        ],
      ]),
    );
  }
}

/// Retains ScaffoldState, navigation, FABs and body constraints while adding
/// the common background. Gradients are disabled on Windows as in the reference.
class EmisPageScaffold extends Scaffold {
  EmisPageScaffold({
    super.key,
    super.appBar,
    Widget? body,
    Color? backgroundColor,
    bool forceDark = false,
    super.floatingActionButton,
    super.floatingActionButtonLocation,
    super.bottomNavigationBar,
    super.bottomSheet,
    super.drawer,
    super.endDrawer,
    super.resizeToAvoidBottomInset,
    super.extendBody,
    super.extendBodyBehindAppBar,
    super.persistentFooterButtons,
    super.restorationId,
  }) : super(
    backgroundColor: backgroundColor,
    body: body == null ? null : _EmisAmbientBody(
      forceDark: forceDark, child: body,
    ),
  );
}

class _EmisAmbientBody extends StatelessWidget {
  const _EmisAmbientBody({required this.child, this.forceDark = false});
  final Widget child;
  final bool forceDark;

  Widget _glow(Color color, double size) => SizedBox(
    width: size, height: size,
    child: DecoratedBox(decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(colors: [color, color.withOpacity(0)]),
    )),
  );

  @override
  Widget build(BuildContext context) {
    final dark = forceDark || Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: EmisDesign.background(dark),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!AppCore.isWindows)
            Positioned.fill(child: IgnorePointer(child: Stack(children: [
              Positioned(top: -50, right: -50,
                child: _glow(EmisDesign.purple.withOpacity(dark ? .18 : .12), 250)),
              Positioned(top: 220, left: -70,
                child: _glow((dark ? EmisDesign.gold : EmisDesign.blue)
                    .withOpacity(dark ? .15 : .12), 270)),
              Positioned(bottom: -60, right: 20,
                child: _glow(EmisDesign.emerald.withOpacity(dark ? .12 : .08), 230)),
            ]))),
          if (forceDark && Theme.of(context).brightness != Brightness.dark)
            Theme(data: EmisDesign.theme(Brightness.dark), child: child)
          else
            child,
        ],
      ),
    );
  }
}

/// A teacher-management-inspired header with the original title, actions,
/// back navigation and optional TabBar preserved.
class EmisPageAppBar extends StatelessWidget implements PreferredSizeWidget {
  const EmisPageAppBar({
    super.key,
    this.title,
    this.actions,
    this.bottom,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.centerTitle,
    this.icon = Icons.school_rounded,
    this.forceDark = false,
    // Accepted for compatibility with older screen declarations; the shared
    // visual language supplies the colors and background instead.
    Color? backgroundColor,
    Color? foregroundColor,
    double? elevation,
    Widget? flexibleSpace,
    IconThemeData? iconTheme,
  });

  final Widget? title, leading;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final bool automaticallyImplyLeading, forceDark;
  final bool? centerTitle;
  final IconData icon;

  static const double _height = 82;
  @override
  Size get preferredSize => Size.fromHeight(_height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final dark = forceDark || Theme.of(context).brightness == Brightness.dark;
    final gradient = EmisDesign.headerGradient(dark);
    final fg = EmisDesign.foreground(dark);
    return AppBar(
      toolbarHeight: _height,
      backgroundColor: EmisDesign.background(dark),
      foregroundColor: fg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      leading: leading,
      automaticallyImplyLeading: automaticallyImplyLeading,
      actions: actions,
      bottom: bottom,
      centerTitle: centerTitle ?? false,
      titleSpacing: 4,
      titleTextStyle: TextStyle(fontFamily: 'Cairo', color: fg, fontSize: 17, fontWeight: FontWeight.w900),
      flexibleSpace: SafeArea(
        bottom: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          decoration: BoxDecoration(
            gradient: AppCore.isWindows ? null : gradient,
            color: AppCore.isWindows ? AppCore.windowsGradientFallback(gradient) : null,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: EmisDesign.purple.withOpacity(dark ? .50 : .32), width: 1.5),
            boxShadow: [
              BoxShadow(color: EmisDesign.purple.withOpacity(.13), blurRadius: 16,
                offset: const Offset(0, 5)),
            ],
          ),
        ),
      ),
      title: LayoutBuilder(builder: (context, constraints) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (constraints.maxWidth >= 155) ...[
            _EmisOrb(icon: icon),
            const SizedBox(width: 8),
          ],
          Flexible(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('نظام إدارة المدرسة', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Cairo', color: dark ? EmisDesign.gold : const Color(0xFF7E22CE),
                  fontSize: 11, fontWeight: FontWeight.w700)),
              if (title != null)
                DefaultTextStyle.merge(maxLines: 2, overflow: TextOverflow.ellipsis,
                  child: title!),
            ],
          )),
        ],
      )),
    );
  }
}

class _EmisOrb extends StatefulWidget {
  const _EmisOrb({required this.icon});
  final IconData icon;
  @override
  State<_EmisOrb> createState() => _EmisOrbState();
}

class _EmisOrbState extends State<_EmisOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this, duration: const Duration(seconds: 6),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce || AppCore.isWindows) {
      _animation.stop();
    } else if (!_animation.isAnimating) {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      width: 45, height: 45,
      child: Stack(alignment: Alignment.center, children: [
        Positioned.fill(child: CustomPaint(painter: _EmisOrbitPainter(_animation))),
        Container(
          width: 29, height: 29,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: EmisDesign.purple,
            border: Border.all(color: Colors.white.withOpacity(.45)),
            boxShadow: [BoxShadow(color: EmisDesign.purple.withOpacity(.35), blurRadius: 9)],
          ),
          child: Icon(widget.icon, size: 17, color: Colors.white),
        ),
      ]),
    ),
  );
}

class _EmisOrbitPainter extends CustomPainter {
  _EmisOrbitPainter(this.animation) : super(repaint: animation);
  final Animation<double> animation;

  @override
  void paint(Canvas canvas, Size size) {
    final angle = animation.value * math.pi * 2;
    final center = Offset(size.width / 2, size.height / 2);
    for (final tilt in [.45, -.45]) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(tilt);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: size.width * .94,
          height: size.height * .38),
        Paint()..color = EmisDesign.purple.withOpacity(.45)
          ..style = PaintingStyle.stroke..strokeWidth = 1.4,
      );
      final direction = tilt > 0 ? angle : -angle + 1.5;
      canvas.drawCircle(
        Offset(size.width * .47 * math.cos(direction), size.height * .19 * math.sin(direction)),
        2.2, Paint()..color = EmisDesign.gold,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _EmisOrbitPainter oldDelegate) =>
      oldDelegate.animation != animation;
}
