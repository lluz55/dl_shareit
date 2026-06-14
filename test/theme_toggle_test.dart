import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dl_shareit/main.dart';
import 'package:dl_shareit/services/first_run_store.dart';

void main() {
  testWidgets(
    'theme controls are not exposed in the header',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final store = FirstRunStore();
      await tester.runAsync(() async {
        await store.markTutorialSeen();
      });

      await tester.pumpWidget(const ShareItApp(initialHasScanned: true));
      await tester.pumpAndSettle();

      // Verify app starts
      expect(find.text('DL ShareIt'), findsWidgets);

      expect(find.byTooltip('Choose theme'), findsNothing);
      expect(find.byTooltip('Use custom colors'), findsNothing);
      expect(find.byTooltip('Use wallpaper colors'), findsNothing);
      expect(find.byTooltip('Settings'), findsOneWidget);
    },
  );

  testWidgets('theme settings are accessible from settings panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final store = FirstRunStore();
    await tester.runAsync(() async {
      await store.markTutorialSeen();
    });

    await tester.pumpWidget(const ShareItApp(initialHasScanned: true));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Configurações'), findsOneWidget);
    expect(find.text('Tema'), findsOneWidget);
    expect(find.text('Sistema'), findsOneWidget);
    expect(find.text('Claro'), findsOneWidget);
    expect(find.text('Escuro'), findsOneWidget);
  });

  testWidgets('custom color themes are selectable in settings panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final store = FirstRunStore();
    await tester.runAsync(() async {
      await store.markTutorialSeen();
    });

    await tester.pumpWidget(const ShareItApp(initialHasScanned: true));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Cores do papel de parede'), findsOneWidget);

    // Toggle off dynamic colors to reveal the custom color palette
    await tester.tap(find.text('Cores do papel de parede'));
    await tester.pumpAndSettle();

    // Verify "Paleta de cores" is now shown
    expect(find.text('Paleta de cores'), findsOneWidget);

    // Tap on the teal color circle preset
    final circleDetector = find.byKey(const ValueKey('theme_preset_teal'));
    await tester.tap(circleDetector);
    await tester.pumpAndSettle();
  });
}
