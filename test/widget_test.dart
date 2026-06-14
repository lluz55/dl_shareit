import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dl_shareit/main.dart';
import 'package:dl_shareit/services/first_run_store.dart';

void main() {
  testWidgets('shows the local sharing shell', (tester) async {
    // Set a larger viewport size so all ListView panels fit in the viewport
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // Prevent the tutorial dialog from opening during the test
    final store = FirstRunStore();
    await tester.runAsync(() async {
      await store.markTutorialSeen();
    });

    await tester.pumpWidget(const ShareItApp(initialHasScanned: true));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('DL ShareIt'), findsWidgets);
    expect(find.text('Files'), findsOneWidget);
    expect(find.text('Peers'), findsOneWidget);
    expect(find.text('Recent Transfers'), findsOneWidget);
  });
}
