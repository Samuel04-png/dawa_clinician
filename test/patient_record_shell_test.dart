import 'package:clinician/components/clinical_care_ui.dart';
import 'package:clinician/features/patient_record/patient_record_model.dart';
import 'package:clinician/features/patient_record/patient_record_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 12, 12, 11, 0);

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void _desktop(WidgetTester tester) {
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

PatientRecordShell _shell(PatientShellSummary summary,
        {List<PatientCareItem> care = const [],
        List<PatientTimelineEvent> timeline = const []}) =>
    PatientRecordShell(
      summary: summary,
      carePlan: care,
      timeline: timeline,
      now: _now,
      onBack: () {},
      onRecordVisit: () {},
      onRefer: () {},
      tabBuilder: (context, tab) => switch (tab) {
        PatientRecordTab.overview => Column(children: [
            if (!summary.onDawaMom) NoDawaMomDataCard(summary: summary),
            const Text('overview body'),
          ]),
        _ => Text('${tab.name} body'),
      },
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ClinicalFeedback.debugSink = (_) {};
  });
  tearDown(() => ClinicalFeedback.debugSink = null);

  group('SourcePill', () {
    testWidgets('DawaMom facts say where they came from and how old they are',
        (tester) async {
      await tester.pumpWidget(_host(SourcePill(
          fromApp: true, at: _now.subtract(const Duration(hours: 2)), now: _now)));
      expect(find.text('DawaMom · 2 h ago'), findsOneWidget);
      expect(find.byKey(const ValueKey('source-pill-dawamom')), findsOneWidget);
    });

    testWidgets('clinic facts are labelled as clinic', (tester) async {
      await tester.pumpWidget(_host(SourcePill(
          fromApp: false, at: _now.subtract(const Duration(days: 1)), now: _now)));
      expect(find.text('Clinic · yesterday'), findsOneWidget);
    });

    test('short record codes never show the full id', () {
      expect(shortRecordCode('1788a6c5-a2c8-42e7-98a5-b0ab8034e700'), 'CL-1788');
      expect(shortRecordCode('4d7e0000-aaaa', fromApp: true), 'DM-4D7E');
    });

    testWidgets('freshness turns amber after 7 days', (tester) async {
      await tester.pumpWidget(_host(FreshnessLine(
          syncedAt: _now.subtract(const Duration(days: 9)), now: _now)));
      expect(find.byKey(const ValueKey('freshness-stale')), findsOneWidget);
      await tester.pumpWidget(_host(FreshnessLine(
          syncedAt: _now.subtract(const Duration(hours: 3)), now: _now)));
      expect(find.byKey(const ValueKey('freshness-fresh')), findsOneWidget);
    });
  });

  group('PatientRecordShell', () {
    testWidgets('a DawaMom mother: violet badge, freshness, care plan, timeline',
        (tester) async {
      final summary = PatientShellSummary(
        name: 'Synthetic Mwansa',
        ageYears: 27,
        phone: '+260970000000',
        clinicName: 'Synthetic Clinic',
        onDawaMom: true,
        syncedAt: _now.subtract(const Duration(hours: 2)),
      );
      _desktop(tester);
      await tester.pumpWidget(_host(_shell(summary,
          care: const [
            PatientCareItem(
                key: 'care-1',
                title: 'Mwila: vaccines due today',
                detail: 'BCG, OPV 0',
                tone: CareTone.now,
                icon: Icons.vaccines_outlined,
                target: PatientRecordTab.children),
          ],
          timeline: [
            PatientTimelineEvent(
                at: _now.subtract(const Duration(hours: 1)),
                title: 'Mwila: BCG given',
                by: 'Nurse Synthetic'),
          ])));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('badge-on-dawamom')), findsOneWidget);
      expect(find.text('Synced from DawaMom 2 h ago'), findsOneWidget);
      expect(find.byKey(const ValueKey('record-call')), findsOneWidget);
      expect(find.text('Last recorded today 10:00 by Nurse Synthetic'), findsOneWidget);
      expect(find.byKey(const ValueKey('record-timeline-side')), findsOneWidget);
      expect(find.byKey(const ValueKey('record-no-dawamom')), findsNothing);
      // The care plan opens the tab it points at.
      await tester.tap(find.byKey(const ValueKey('care-1')));
      await tester.pumpAndSettle();
      expect(find.text('children body'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a clinic-only mother: blue badge and an invite, no sync line',
        (tester) async {
      const summary = PatientShellSummary(name: 'Synthetic Bupe', phone: '0970000001');
      _desktop(tester);
      await tester.pumpWidget(_host(_shell(summary)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('badge-clinic-only')), findsOneWidget);
      expect(find.textContaining('Synced from DawaMom'), findsNothing);
      expect(find.text('No DawaMom data yet. Record here.'), findsOneWidget);
      expect(find.byKey(const ValueKey('care-plan-empty')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('record-invite')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('invite-sheet')), findsOneWidget);
      expect(find.textContaining('Hello Synthetic'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone the record stacks and keeps every tab', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const summary = PatientShellSummary(name: 'Synthetic Bupe');
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: _shell(summary))));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('record-tab-timeline')), findsOneWidget);
      expect(find.byKey(const ValueKey('record-timeline-side')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('ClinicalFeedback', () {
    test('plays haptics when on, nothing when off, and throttles repeats', () async {
      final played = <String>[];
      ClinicalFeedback.debugSink = played.add;
      ClinicalFeedback.reset();
      await ClinicalFeedback.setEnabled(true);
      ClinicalFeedback.success();
      ClinicalFeedback.tap();
      expect(played, ['success']);
      ClinicalFeedback.reset();
      await ClinicalFeedback.setEnabled(false);
      ClinicalFeedback.tap();
      expect(played, ['success']);
      await ClinicalFeedback.setEnabled(true);
    });
  });
}
