import 'package:flutter/foundation.dart';

import '/flutter_flow/flutter_flow_util.dart' show dateTimeFormat;
import '../data/child_health_repository.dart';
import 'who_growth.dart';

/// Latest weight against the previous visit, in plain words, plus flags from
/// the latest measurement.
@immutable
class GrowthTrend {
  const GrowthTrend._(this.summary, this.flags, this.action);

  factory GrowthTrend.of(
      ChildHealthRecord record, WhoGrowthReference reference) {
    final weighed =
        record.activeMeasurements.where((m) => m.weightKg != null).toList();
    final active = record.activeMeasurements;
    final flags = active.isEmpty
        ? const <GrowthFlag>[]
        : GrowthAssessment.of(
                child: record.child,
                measurement: active.last,
                reference: reference)
            .flags;
    if (weighed.isEmpty) {
      return GrowthTrend._(
          active.isEmpty ? 'No measurement yet' : 'No weight recorded yet',
          flags,
          null);
    }
    final last = weighed.last;
    final latest =
        '${last.weightKg!.toStringAsFixed(2)} kg on ${dateTimeFormat('d MMM', last.measuredOn)}';
    final previous = weighed.length > 1 ? weighed[weighed.length - 2] : null;
    final from = previous?.weightKg ??
        (record.child.birthWeightKg != null && previous == null
            ? record.child.birthWeightKg
            : null);
    if (from == null) return GrowthTrend._(latest, flags, null);
    final diff = last.weightKg! - from;
    final since = previous == null
        ? 'birth'
        : dateTimeFormat('d MMM', previous.measuredOn);
    if (diff > 0.05) {
      final summary =
          '$latest · gained ${diff.toStringAsFixed(2)} kg since $since';
      // Growth faltering: weight-for-age fell by a centile line (0.67 SD) or more.
      final before = previous == null
          ? null
          : GrowthAssessment.of(
                  child: record.child,
                  measurement: previous,
                  reference: reference)
              .waz;
      final now = GrowthAssessment.of(
              child: record.child, measurement: last, reference: reference)
          .waz;
      if (before != null && now != null && before - now >= 0.67) {
        return GrowthTrend._(
          '$summary, but weight-for-age fell from ${_z(before)} to ${_z(now)}',
          flags,
          'Gaining too slowly for age. Ask about feeding and illness, counsel the mother, and weigh again in 2 weeks.',
        );
      }
      return GrowthTrend._(summary, flags, null);
    }
    return GrowthTrend._(
      '$latest · ${diff.abs() <= 0.05 ? 'no gain' : 'lost ${diff.abs().toStringAsFixed(2)} kg'} since $since',
      flags,
      'Weight is not increasing. Ask about feeding and illness, counsel, and weigh again in 2 weeks. '
          'Refer if the child is unwell or weight is still not increasing.',
    );
  }

  static String _z(double z) =>
      '${z >= 0 ? '+' : '−'}${z.abs().toStringAsFixed(1)}';

  final String summary;
  final List<GrowthFlag> flags;

  /// What to do when the trend is a concern; null when it is not.
  final String? action;
}
