import 'package:clinician/components/clinical_care_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stage labels match the scan journey', () {
    expect(ScanStage.values.map((s) => s.label).toList(),
        ['Captured', 'Queued', 'Uploading', 'Analysing', 'Ready', 'Failed']);
  });

  testWidgets('every stage renders at 320 px and failed offers a retry',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.reset);
    var retried = 0;
    for (final stage in ScanStage.values) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ScanStatusChip(stage: stage, onRetry: () => retried++),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(ValueKey('scan-status-${stage.name}')), findsOneWidget);
      expect(find.text(stage.label), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('scan-status-retry')),
          stage == ScanStage.failed ? findsOneWidget : findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('scan-status-retry')));
    expect(retried, 1);
  });
}
