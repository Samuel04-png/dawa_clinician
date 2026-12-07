import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/data/child_schedule_admin_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/presentation/child_schedule_admin_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _FakeRepository extends ChildScheduleAdminRepository {
  _FakeRepository({this.admin = true, this.failLoad = false, this.failSave});

  final bool admin;
  bool failLoad;
  final String? failSave;
  final saved = <(String, ScheduleEdit)>[];

  List<ScheduleDose> doseList = [
    const ScheduleDose(vaccineCode: 'BCG', vaccineName: 'BCG', doseNumber: 1, doseLabel: 'BCG',
        active: true, displayOrder: 10, ageInDays: 0, maxAgeInDays: 365),
    const ScheduleDose(vaccineCode: 'OPV', vaccineName: 'Polio (OPV)', doseNumber: 1, doseLabel: 'OPV 1',
        active: true, displayOrder: 30, ageInDays: 42),
    const ScheduleDose(vaccineCode: 'IPV', vaccineName: 'Polio (IPV)', doseNumber: 2, doseLabel: 'IPV 2',
        active: false, displayOrder: 155, ageInDays: 274,
        note: 'Inactive: no Zambian source confirms IPV dose 2 at 9 months. Clinical review pending.'),
    const ScheduleDose(vaccineCode: 'VITA', vaccineName: 'Vitamin A 100,000 IU', doseNumber: 1,
        doseLabel: 'Vitamin A 1', active: true, displayOrder: 301, ageInDays: 183,
        category: ChildScheduleCategory.vitaminA),
  ];

  List<ScheduleChange> changeList = [];

  @override
  Future<bool> isAdmin() async => admin;

  @override
  Future<List<ScheduleDose>> doses() async {
    if (failLoad) {
      throw const ChildHealthException('The schedule could not be loaded. Check your connection and try again.');
    }
    return doseList;
  }

  @override
  Future<List<ScheduleChange>> recentChanges({int limit = 30}) async => changeList;

  @override
  Future<void> update(ScheduleDose dose, ScheduleEdit edit) async {
    if (failSave != null) throw ChildHealthException(failSave!);
    saved.add((dose.key, edit));
    doseList = [
      for (final d in doseList)
        d.key == dose.key
            ? ScheduleDose(vaccineCode: d.vaccineCode, vaccineName: d.vaccineName, doseNumber: d.doseNumber,
                doseLabel: d.doseLabel, active: edit.active, displayOrder: d.displayOrder,
                ageInDays: edit.ageInDays, maxAgeInDays: edit.maxAgeInDays, category: d.category, note: d.note)
            : d,
    ];
    changeList = [
      ScheduleChange(id: 'x${changeList.length}', doseLabel: dose.doseLabel, oldActive: dose.active,
          newActive: edit.active, oldAgeInDays: dose.ageInDays, newAgeInDays: edit.ageInDays,
          reason: edit.reason.trim(), changedByName: 'Synthetic Admin', changedAt: DateTime(2026, 12, 6, 14, 5)),
      ...changeList,
    ];
  }
}

Future<void> _pump(WidgetTester tester, _FakeRepository repo, {Size size = const Size(360, 1400)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: ChildScheduleAdminWidget(repository: repo, wrapInShell: false)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('lists doses by group with on/off state and timing', (tester) async {
    await _pump(tester, _FakeRepository());
    expect(find.text('Vaccines'), findsOneWidget);
    expect(find.text('Vitamin A'), findsOneWidget);
    expect(find.text('2 on, 1 off'), findsOneWidget);
    expect(find.text('Due at birth · give by 12 months'), findsOneWidget);
    expect(find.text('Due at 6 weeks'), findsOneWidget);
    expect(find.textContaining('Clinical review pending'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    expect(find.textContaining('No changes yet'), findsOneWidget);
  });

  testWidgets('switching a dose on needs a reason, then saves and shows in history', (tester) async {
    final repo = _FakeRepository();
    await _pump(tester, repo);
    await tester.tap(find.byKey(const ValueKey('schedule-dose-IPV#2')));
    await tester.pumpAndSettle();
    expect(find.text('Change IPV 2'), findsOneWidget);
    expect(find.text('= 9 months (274 days)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('schedule-edit-active')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('Give a reason of at least 5 characters.'), findsOneWidget);
    expect(repo.saved, isEmpty);

    await tester.enterText(find.byKey(const ValueKey('schedule-edit-reason')), 'MoH circular 14/2026');
    await tester.ensureVisible(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.tap(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.pumpAndSettle();

    expect(repo.saved.single.$1, 'IPV#2');
    expect(repo.saved.single.$2.active, isTrue);
    expect(repo.saved.single.$2.ageInDays, 274);
    expect(find.textContaining('IPV 2 saved'), findsOneWidget);
    expect(find.text('3 on'), findsOneWidget);
    expect(find.text('Switched on'), findsOneWidget);
    expect(find.text('Reason: MoH circular 14/2026'), findsOneWidget);
  });

  testWidgets('client checks catch impossible ages before saving', (tester) async {
    final repo = _FakeRepository();
    await _pump(tester, repo);
    await tester.tap(find.byKey(const ValueKey('schedule-dose-OPV#1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('schedule-edit-latest')), '30');
    await tester.enterText(find.byKey(const ValueKey('schedule-edit-reason')), 'Testing a bad window');
    await tester.ensureVisible(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.tap(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Latest age must be on or after the due age'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('schedule-edit-latest')), '');
    await tester.ensureVisible(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.tap(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing has changed.'), findsOneWidget);
    expect(repo.saved, isEmpty);
  });

  testWidgets('a server error keeps the sheet open with the message', (tester) async {
    final repo = _FakeRepository(failSave: 'Only admins can change the schedule');
    await _pump(tester, repo);
    await tester.tap(find.byKey(const ValueKey('schedule-dose-OPV#1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('schedule-edit-age')), '49');
    await tester.enterText(find.byKey(const ValueKey('schedule-edit-reason')), 'Moved to 7 weeks');
    await tester.ensureVisible(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.tap(find.byKey(const ValueKey('schedule-edit-save')));
    await tester.pumpAndSettle();
    expect(find.text('Only admins can change the schedule'), findsOneWidget);
    expect(find.text('Change OPV 1'), findsOneWidget);
  });

  testWidgets('non-admins see an explanation, not the schedule', (tester) async {
    await _pump(tester, _FakeRepository(admin: false));
    expect(find.text('Admins only'), findsOneWidget);
    expect(find.byKey(const ValueKey('schedule-dose-BCG#1')), findsNothing);
  });

  testWidgets('a load failure offers a retry', (tester) async {
    final repo = _FakeRepository(failLoad: true);
    await _pump(tester, repo);
    expect(find.text('Schedule not loaded'), findsOneWidget);
    repo.failLoad = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('schedule-dose-BCG#1')), findsOneWidget);
  });

  test('change summaries read in plain words', () {
    ScheduleChange change({bool oldOn = true, bool newOn = true, int? oldAge, int? newAge}) => ScheduleChange(
        id: '1', doseLabel: 'IPV 2', oldActive: oldOn, newActive: newOn, oldAgeInDays: oldAge,
        newAgeInDays: newAge, reason: 'r', changedAt: DateTime(2026));
    expect(scheduleChangeSummary(change(oldOn: false, oldAge: 274, newAge: 274)), 'Switched on');
    expect(scheduleChangeSummary(change(oldAge: 98, newAge: 274)), 'Due age 14 weeks → 9 months');
    expect(scheduleChangeSummary(change(newOn: false, oldAge: 42, newAge: 49)),
        'Switched off, due age 6 weeks → 7 weeks');
  });
}
