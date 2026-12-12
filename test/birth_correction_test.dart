import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/presentation/child_health_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _Repo extends ChildHealthRepository {
  final calls = <Map<String, Object?>>[];
  @override
  Future<String> correctBirthDetails({
    required String childId,
    required String name,
    required ChildSex sex,
    required DateTime dateOfBirth,
    double? birthWeightKg,
    double? birthLengthCm,
    String? placeOfBirth,
    required String reason,
  }) async {
    calls.add({'id': childId, 'name': name, 'dob': dateOfBirth, 'weight': birthWeightKg, 'reason': reason});
    return 'correction-1';
  }
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  final child = ChildProfile(
    id: 'c1', motherId: 'm1', name: 'Bupe', sex: ChildSex.female,
    dateOfBirth: DateTime.now().subtract(const Duration(days: 40)), birthWeightKg: 3.1,
  );

  testWidgets('a correction needs a reason and sends the edited details', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    bool? saved;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async =>
                saved = await showCorrectBirthDialog(context, repository: repo, child: child),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Correct birth details'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Bupe'), findsOneWidget); // prefilled
    await tester.enterText(find.byKey(const ValueKey('add-child-name')), 'Bupe Banda');
    await tester.tap(find.text('Save correction'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Say why'), findsOneWidget);
    expect(repo.calls, isEmpty);

    await tester.enterText(find.byKey(const ValueKey('correct-birth-reason')), 'Name spelt wrongly');
    await tester.tap(find.text('Save correction'));
    await tester.pumpAndSettle();
    expect(repo.calls.single['name'], 'Bupe Banda');
    expect(repo.calls.single['reason'], 'Name spelt wrongly');
    expect(repo.calls.single['weight'], 3.1);
    expect(saved, isTrue);
  });

  test('a saved correction lists only what changed', () {
    final c = BirthCorrection.fromMap({
      'created_at': '2026-12-12T09:00:00Z',
      'reason': 'Date copied wrongly from the card',
      'corrected_by_name': 'Nurse Test Banda',
      'previous': {'name': 'Bupe', 'sex': 'female', 'date_of_birth': '2026-11-01', 'birth_weight_kg': 3.1},
      'corrected': {'name': 'Bupe', 'sex': 'female', 'date_of_birth': '2026-10-30', 'birth_weight_kg': 3.10},
    })!;
    expect(c.changes, ['Date of birth 1 Nov 2026 → 30 Oct 2026']);
    expect(c.byName, 'Nurse Test Banda');
  });
}
