import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dl_shareit/main.dart';
import 'package:dl_shareit/services/first_run_store.dart';

void main() {
  testWidgets(
    'clicking theme toggle button changes the theme without exceptions',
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

      // Find the theme toggle button. It has the 'Choose theme' tooltip.
      final themeButton = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.tooltip == 'Choose theme',
      );
      expect(themeButton, findsOneWidget);

      // Tap it to open the theme bottom sheet
      await tester.tap(themeButton);
      await tester.pumpAndSettle();

      // Verify the theme selection modal opens and displays options
      expect(find.text('Escolher tema'), findsOneWidget);
      expect(find.text('Padrão do sistema'), findsOneWidget);
      expect(find.text('Tema claro'), findsOneWidget);
      expect(find.text('Tema escuro'), findsOneWidget);

      // Tap on 'Tema claro' to select it
      await tester.tap(find.text('Tema claro'));
      await tester.pumpAndSettle();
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
