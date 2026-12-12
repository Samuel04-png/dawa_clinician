import 'dart:convert';
import 'dart:io';

import 'package:clinician/features/child_health/data/child_health_repository.dart';
import 'package:clinician/features/child_health/domain/child_records.dart';
import 'package:clinician/features/child_health/domain/growth_trend.dart';
import 'package:clinician/features/child_health/domain/who_growth.dart';
import 'package:flutter_test/flutter_test.dart';

// Regression: rows came back newest first (postgrest orders descending by
// default), so the trend compared the oldest weight with an earlier one.
void main() {
  final reference = WhoGrowthReference.fromJson(
      jsonDecode(File('assets/who_growth/who_growth_lms.json').readAsStringSync()) as Map<String, dynamic>);

  test('the latest measurement is the newest, whatever order rows arrive in', () {
    final child = ChildProfile(
      id: 'c', motherId: 'm', name: 'Child', sex: ChildSex.male,
      dateOfBirth: DateTime(2026, 6, 1), birthWeightKg: 3.3,
    );
    final newestFirst = [
      GrowthMeasurement(id: '3', childId: 'c', measuredOn: DateTime(2026, 12, 1), weightKg: 7.9),
      GrowthMeasurement(id: '2', childId: 'c', measuredOn: DateTime(2026, 10, 1), weightKg: 7.0),
      GrowthMeasurement(id: '1', childId: 'c', measuredOn: DateTime(2026, 8, 1), weightKg: 5.6),
    ];
    final record = ChildHealthRecord(
        child: child, schedule: const [], immunizations: const [], measurements: newestFirst);

    expect(record.activeMeasurements.last.id, '3');
    final trend = GrowthTrend.of(record, reference);
    expect(trend.summary, startsWith('7.90 kg on 1 Dec · gained 0.90 kg since 1 Oct'));
  });
}
