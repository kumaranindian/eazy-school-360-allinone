/// A class, or one of its sections, whose status is changing.
class ClassRef {
  final String schoolId;
  final String branchId;
  final String academicYearId;
  final String classId;

  /// Null for the whole class.
  final String? sectionId;

  const ClassRef({
    required this.schoolId,
    required this.branchId,
    required this.academicYearId,
    required this.classId,
    this.sectionId,
  });
}

/// What deactivating a class or section without students still affects
/// (counted by the server: `setClassStatus` with `dryRun`). A class WITH
/// active students is refused outright (SET-01-DEF-07): "Grade 1 has 3
/// active students. Move them to another class first."
class ClassImpact {
  final int timetables;
  final List<String> feeStructures;
  final List<String> exams;

  const ClassImpact({
    this.timetables = 0,
    this.feeStructures = const [],
    this.exams = const [],
  });

  factory ClassImpact.fromMap(Map<String, dynamic>? m) => ClassImpact(
    timetables: (m?['timetables'] as num?)?.toInt() ?? 0,
    feeStructures: [
      for (final f in (m?['feeStructures'] as List?) ?? const []) f.toString(),
    ],
    exams: [for (final e in (m?['exams'] as List?) ?? const []) e.toString()],
  );

  bool get hasLinks =>
      timetables > 0 || feeStructures.isNotEmpty || exams.isNotEmpty;

  /// "Also linked: 1 timetable; fee structures: Term fee." or null.
  String? get linksText {
    final parts = [
      if (timetables > 0) '$timetables timetable${timetables == 1 ? '' : 's'}',
      if (feeStructures.isNotEmpty)
        'fee structures: ${feeStructures.join(', ')}',
      if (exams.isNotEmpty) 'exams: ${exams.join(', ')}',
    ];
    return parts.isEmpty ? null : 'Also linked: ${parts.join('; ')}.';
  }
}
