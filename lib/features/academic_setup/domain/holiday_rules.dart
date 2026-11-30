import '../../../core/constants/activation_status.dart';
import 'holiday.dart';

/// Pure checks for the holiday calendar, so the dialog, the page and the tests
/// agree on what counts as a duplicate, an overlap or a bad range.
abstract final class HolidayRules {
  /// The longest vacation one entry may cover (a year, plus a leap day).
  static const int maxDays = 366;

  /// Why the range is not acceptable, or null.
  static String? checkRange(DateTime start, DateTime? end) {
    if (end == null) return null;
    final s = DateTime.utc(start.year, start.month, start.day);
    final e = DateTime.utc(end.year, end.month, end.day);
    if (e.isBefore(s)) return 'The last day cannot be before the first day.';
    if (e.difference(s).inDays + 1 > maxDays) {
      return 'A holiday can cover at most $maxDays days.';
    }
    return null;
  }

  /// SET-01-DEF-06: both the first and the last day must fall inside the
  /// academic year (mirrored by `saveHoliday` in functions/school_setup.js).
  /// [format] renders a date in the school's format.
  static String? outsideYear(
    DateTime start,
    DateTime? end, {
    required DateTime yearStart,
    required DateTime yearEnd,
    required String yearName,
    required String Function(DateTime) format,
  }) {
    DateTime civil(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final s = civil(start);
    final e = civil(end ?? start);
    if (s.isBefore(civil(yearStart)) || e.isAfter(civil(yearEnd))) {
      return 'Holidays must fall inside $yearName '
          '(${format(yearStart)} – ${format(yearEnd)}).';
    }
    return null;
  }

  /// SET-01-OBS-04: when EVERY day of the holiday is already a weekly off,
  /// a warning such as "28/11/2026 is already a weekly off (Saturday). Save
  /// anyway?"; null when at least one day is a working day. [offLabel] tells
  /// why a day is off (the branch's `WorkingDays.weeklyOffLabel`).
  static String? weeklyOffWarning(
    DateTime start,
    DateTime? end, {
    required String? Function(DateTime) offLabel,
    required String Function(DateTime) format,
  }) {
    final s = DateTime.utc(start.year, start.month, start.day);
    final e = end == null ? s : DateTime.utc(end.year, end.month, end.day);
    if (e.isBefore(s) || e.difference(s).inDays > 31) return null;
    final labels = <String>[];
    for (var d = s; !d.isAfter(e); d = d.add(const Duration(days: 1))) {
      final label = offLabel(d);
      if (label == null) return null;
      if (!labels.contains(label)) labels.add(label);
    }
    if (s == e) {
      return '${format(s)} is already a weekly off (${labels.single}). '
          'Save anyway?';
    }
    return '${format(s)} – ${format(e)} are already weekly offs '
        '(${labels.join(', ')}). Save anyway?';
  }

  static String normalizeName(String name) =>
      name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  /// An accidental duplicate: the same name starting on the same day. The
  /// record being edited ([candidate]'s own id) is never its own duplicate.
  static Holiday? duplicateOf(Holiday candidate, Iterable<Holiday> existing) {
    for (final h in existing) {
      if (h.holidayId == candidate.holidayId) continue;
      if (normalizeName(h.name) == normalizeName(candidate.name) &&
          h.date.toUtc().year == candidate.date.year &&
          h.date.toUtc().month == candidate.date.month &&
          h.date.toUtc().day == candidate.date.day) {
        return h;
      }
    }
    return null;
  }

  /// Other ACTIVE entries whose days overlap [candidate]. Overlap is allowed
  /// (a festival inside a vacation is real) but must be shown, never silent.
  static List<Holiday> overlapping(
    Holiday candidate,
    Iterable<Holiday> existing,
  ) => [
    for (final h in existing)
      if (h.holidayId != candidate.holidayId &&
          h.status == ActivationStatus.active &&
          h.overlaps(candidate))
        h,
  ];

  /// The deterministic order labels are chosen in when several entries cover a
  /// date: by type precedence, then the earlier start, then name. The records
  /// themselves are never merged or dropped.
  static int compareForLabel(Holiday a, Holiday b) {
    final byType = a.type.precedence.compareTo(b.type.precedence);
    if (byType != 0) return byType;
    final byStart = a.date.compareTo(b.date);
    if (byStart != 0) return byStart;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
}
