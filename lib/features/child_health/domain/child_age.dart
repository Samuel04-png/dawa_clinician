/// Plain age wording for a young child: days in the first week, weeks under
/// three months, months under two years, then years and months.
abstract final class ChildAge {
  static int days(DateTime dob, DateTime today) =>
      _dateOnly(today).difference(_dateOnly(dob)).inDays;

  /// Whole calendar months completed since birth.
  static int completedMonths(DateTime dob, DateTime today) {
    final d = _dateOnly(dob);
    final t = _dateOnly(today);
    var months = (t.year - d.year) * 12 + t.month - d.month;
    if (t.day < d.day) months -= 1;
    return months < 0 ? 0 : months;
  }

  static String label(DateTime dob, DateTime today) {
    final ageDays = days(dob, today);
    if (ageDays < 0) return 'Not born yet';
    if (ageDays < 7) {
      return ageDays == 1 ? '1 day' : '$ageDays days';
    }
    final months = completedMonths(dob, today);
    if (months < 3) {
      final weeks = ageDays ~/ 7;
      return weeks == 1 ? '1 week' : '$weeks weeks';
    }
    if (months < 24) return '$months months';
    final years = months ~/ 12;
    final rest = months % 12;
    final yearText = years == 1 ? '1 year' : '$years years';
    if (rest == 0) return yearText;
    return '$yearText ${rest == 1 ? '1 month' : '$rest months'}';
  }

  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);
}
