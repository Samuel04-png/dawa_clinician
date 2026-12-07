// Review captures for the child schedule admin screen (synthetic data only).
//   flutter test --update-goldens tool/child_schedule_admin_capture_test.dart
// Output: docs/qa/schedule-admin/*.png
import 'package:clinician/features/child_health/data/child_schedule_admin_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/presentation/child_schedule_admin_widget.dart';
import 'package:clinician/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/clinician_navigation_test.dart' show loadNavigationFonts;

const _rows = [
  ('BCG', 1, 'BCG', 0, 365, true, 'vaccine'), ('OPV', 0, 'OPV 0', 0, 14, true, 'vaccine'),
  ('OPV', 1, 'OPV 1', 42, null, true, 'vaccine'), ('PENTA', 1, 'Penta 1', 42, null, true, 'vaccine'),
  ('PCV', 1, 'PCV 1', 42, null, true, 'vaccine'), ('ROTA', 1, 'Rota 1', 42, null, true, 'vaccine'),
  ('IPV', 1, 'IPV 1', 98, null, true, 'vaccine'), ('IPV', 2, 'IPV 2', 274, null, false, 'vaccine'),
  ('MALARIA', 1, 'Malaria 1', 183, null, true, 'vaccine'), ('MR', 1, 'MR 1', 274, null, true, 'vaccine'),
  ('OPV', 4, 'OPV 4', null, null, false, 'vaccine'),
  ('VITA', 1, 'Vitamin A 1', 183, null, true, 'vitamin_a'), ('VITA', 2, 'Vitamin A 2', 365, null, true, 'vitamin_a'),
  ('DEWORM', 1, 'Deworming 1', 365, null, true, 'deworming'),
];

class _Repo extends ChildScheduleAdminRepository {
  _Repo({this.history = false});
  final bool history;
  @override
  Future<bool> isAdmin() async => true;
  @override
  Future<List<ScheduleDose>> doses() async => [
        for (final (i, (c, d, l, a, m, on, cat)) in _rows.indexed)
          ScheduleDose(vaccineCode: c, vaccineName: c, doseNumber: d, doseLabel: l, active: on,
              displayOrder: i, ageInDays: a, maxAgeInDays: m, category: childScheduleCategoryFrom(cat),
              note: on ? null : (c == 'IPV'
                  ? 'Inactive: no Zambian source confirms IPV dose 2 at 9 months. Clinical review pending.'
                  : 'Inactive: OPV 4 has no defined due age in Zambian guidance found. Clinical review pending.')),
      ];
  @override
  Future<List<ScheduleChange>> recentChanges({int limit = 30}) async => history
      ? [
          ScheduleChange(id: '2', doseLabel: 'Malaria 1', oldActive: true, newActive: true, oldAgeInDays: 152,
              newAgeInDays: 183, reason: 'Align with the 6-month visit (MoH circular 14/2026)',
              changedByName: 'Dr Synthetic Admin', changedAt: DateTime(2026, 12, 6, 14, 5)),
          ScheduleChange(id: '1', doseLabel: 'IPV 2', oldActive: true, newActive: false, oldAgeInDays: 274,
              newAgeInDays: 274, reason: 'Paused until Dr Kalisto confirms the 9-month dose',
              changedByName: 'Dr Synthetic Admin', changedAt: DateTime(2026, 12, 5, 9, 40)),
        ]
      : [];
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await FlutterFlowTheme.initialize();
    await loadNavigationFonts();
    GoogleFonts.config.allowRuntimeFetching = false;
    for (final w in [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700]) {
      GoogleFonts.dmSans(fontWeight: w);
    }
    await GoogleFonts.pendingFonts();
  });

  Future<void> capture(WidgetTester tester, String name, Size size, _Repo repo,
      {Future<void> Function()? before}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(textTheme: GoogleFonts.dmSansTextTheme(), colorScheme: const ColorScheme.light(primary: Color(0xFF1E3A8A))),
      home: Scaffold(backgroundColor: const Color(0xFFF8FAFC),
          body: ChildScheduleAdminWidget(repository: repo, wrapInShell: false)),
    ));
    await tester.pumpAndSettle();
    if (before != null) await before();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/qa/schedule-admin/$name.png'));
    await tester.pumpWidget(const SizedBox.shrink());
  }

  testWidgets('schedule list mobile', (tester) async {
    await capture(tester, 'schedule-list-mobile', const Size(360, 1700), _Repo());
  });
  testWidgets('history mobile', (tester) async {
    await capture(tester, 'schedule-history-mobile', const Size(360, 800), _Repo(history: true), before: () async {
      await tester.ensureVisible(find.byKey(const ValueKey('schedule-history')));
      await tester.pumpAndSettle();
    });
  });
  testWidgets('edit sheet mobile', (tester) async {
    await capture(tester, 'schedule-edit-sheet-mobile', const Size(360, 780), _Repo(), before: () async {
      await tester.tap(find.byKey(const ValueKey('schedule-dose-IPV#2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('schedule-edit-active')));
      await tester.enterText(find.byKey(const ValueKey('schedule-edit-reason')), 'MoH circular 14/2026');
      await tester.pumpAndSettle();
    });
  });
  testWidgets('schedule desktop', (tester) async {
    await capture(tester, 'schedule-list-desktop', const Size(1280, 1500), _Repo(history: true));
  });
}
