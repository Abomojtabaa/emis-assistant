import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/emis_page_design.dart';

void main() {
  test('all local Flutter TextStyle constructors specify Cairo', () {
    final missing = <String>[];
    final pattern = RegExp(r'(?<![\w.])TextStyle\((?!\s*fontFamily\s*:\s*\x27Cairo\x27)');
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      if (pattern.hasMatch(file.readAsStringSync())) missing.add(file.path);
    }
    expect(missing, isEmpty);
  });

  test('shared theme uses teacher-management colors in both modes', () {
    final light = EmisDesign.theme(Brightness.light);
    final dark = EmisDesign.theme(Brightness.dark);
    expect(light.scaffoldBackgroundColor, const Color(0xFFF2F5FA));
    expect(dark.scaffoldBackgroundColor, const Color(0xFF070913));
    expect(dark.cardTheme.color, const Color(0xFF141829));
    expect(light.cardTheme.color, Colors.white);
  });

  testWidgets('styled scaffold preserves body, actions and bottom navigation',
      (tester) async {
    var refreshes = 0;
    var additions = 0;
    await tester.pumpWidget(MaterialApp(
      theme: EmisDesign.theme(Brightness.dark),
      home: EmisPageScaffold(
        appBar: EmisPageAppBar(
          title: const Text('Test title'),
          actions: [
            IconButton(
              tooltip: 'Refresh',
              onPressed: () => refreshes++,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: const Center(child: Text('Body')),
        floatingActionButton: FloatingActionButton(
          onPressed: () => additions++,
          child: const Icon(Icons.add),
        ),
        bottomNavigationBar: const SizedBox(height: 40, child: Text('Bottom')),
      ),
    ));
    await tester.pump();
    expect(find.text('Test title'), findsOneWidget);
    expect(find.text('Body'), findsOneWidget);
    expect(find.text('Bottom'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.tap(find.byType(FloatingActionButton));
    expect(refreshes, 1);
    expect(additions, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('interior typography is bold with readable secondary contrast', () {
    for (final brightness in Brightness.values) {
      final theme = EmisDesign.theme(brightness);
      expect(theme.textTheme.bodyMedium?.fontFamily, 'Cairo');
      expect(theme.primaryTextTheme.titleLarge?.fontFamily, 'Cairo');
      expect(theme.textTheme.bodyMedium?.fontWeight, FontWeight.w700);
      expect(theme.textTheme.titleMedium?.fontWeight, FontWeight.w800);
      expect(theme.textTheme.bodySmall?.fontWeight, FontWeight.w700);
      expect(theme.inputDecorationTheme.labelStyle?.fontWeight, FontWeight.w700);
      expect(theme.listTileTheme.titleTextStyle?.fontWeight, FontWeight.w800);
      expect(theme.dialogTheme.contentTextStyle?.fontWeight, FontWeight.w700);
      final text = theme.textTheme.bodySmall!.color!.computeLuminance();
      final surface = theme.cardTheme.color!.computeLuminance();
      final contrast = text > surface
          ? (text + .05) / (surface + .05)
          : (surface + .05) / (text + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('section keeps fields and actions accessible', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      theme: EmisDesign.theme(Brightness.light),
      home: Scaffold(body: ListView(children: [
        EmisSection(
          title: 'Settings', icon: Icons.settings,
          children: [
            const TextField(decoration: InputDecoration(labelText: 'Name')),
            FilledButton(onPressed: () => taps++, child: const Text('Save')),
          ],
        ),
      ])),
    ));
    await tester.pump();
    expect(find.text('Settings'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Example');
    await tester.tap(find.text('Save'));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });
}
