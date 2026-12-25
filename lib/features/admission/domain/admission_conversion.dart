import 'admission_application.dart';
import 'admission_enquiry.dart';

/// The student details a conversion needs that are already on record: the
/// approved application's, else the enquiry's. Mirrors `recordedDetails` in
/// `functions/admission_conversion.js`.
///
/// New enquiries and applications always have both (they are required), but
/// older records may not: whatever is null here is the fallback the convert
/// dialog must ask for. The server decides; this only chooses the fields.
class RecordedStudentDetails {
  final String? dateOfBirth;
  final String? gender;
  const RecordedStudentDetails({this.dateOfBirth, this.gender});

  factory RecordedStudentDetails.of(
    AdmissionApplication application, {
    AdmissionEnquiry? enquiry,
  }) {
    String? pick(String? a, String? b) => (a != null && a.isNotEmpty)
        ? a
        : ((b != null && b.isNotEmpty) ? b : null);
    return RecordedStudentDetails(
      dateOfBirth: pick(application.dateOfBirth, enquiry?.dateOfBirth),
      gender: pick(application.gender, enquiry?.gender),
    );
  }

  bool get needsDateOfBirth => dateOfBirth == null;
  bool get needsGender => gender == null;
  bool get isComplete => !needsDateOfBirth && !needsGender;
}

/// The record of an application converted to a student
/// (`functions/admission_conversion.js`, phase 8).
class AdmissionConversion {
  final String studentId;
  final String admissionNumber;
  final List<String> parentIds;
  final int feeNetPaidMinor;
  final int feeBalanceMinor;
  final bool acceptedOutstandingFees;

  /// Details that were missing from the record and filled in at conversion
  /// (`dateOfBirth`, `gender`).
  final List<String> filledAtConversion;
  final DateTime? convertedAt;

  const AdmissionConversion({
    required this.studentId,
    required this.admissionNumber,
    this.parentIds = const [],
    this.feeNetPaidMinor = 0,
    this.feeBalanceMinor = 0,
    this.acceptedOutstandingFees = false,
    this.filledAtConversion = const [],
    this.convertedAt,
  });

  factory AdmissionConversion.fromMap(
    Map<String, dynamic> d, {
    DateTime? convertedAt,
  }) => AdmissionConversion(
    studentId: d['studentId'] as String? ?? '',
    admissionNumber: d['admissionNumber'] as String? ?? '',
    parentIds: [for (final p in (d['parentIds'] as List? ?? [])) p as String],
    feeNetPaidMinor: (d['feeNetPaidMinor'] as num?)?.toInt() ?? 0,
    feeBalanceMinor: (d['feeBalanceMinor'] as num?)?.toInt() ?? 0,
    acceptedOutstandingFees: d['acceptedOutstandingFees'] == true,
    filledAtConversion: [
      for (final f in (d['filledAtConversion'] as List? ?? [])) f as String,
    ],
    convertedAt: convertedAt,
  );
}

/// What the admin chooses when converting.
class ConversionInput {
  final String academicYearId;
  final String classId;
  final String sectionId;
  final String? rollNumber;
  final String? dateOfBirth;
  final String? gender;
  final bool acceptOutstandingFees;

  /// STU-01-DEF-03: why a child outside the class age range is placed.
  final String? ageOverrideReason;

  const ConversionInput({
    required this.academicYearId,
    required this.classId,
    required this.sectionId,
    this.rollNumber,
    this.dateOfBirth,
    this.gender,
    this.acceptOutstandingFees = false,
    this.ageOverrideReason,
  });

  ConversionInput withAgeOverride(String reason) => ConversionInput(
    academicYearId: academicYearId,
    classId: classId,
    sectionId: sectionId,
    rollNumber: rollNumber,
    dateOfBirth: dateOfBirth,
    gender: gender,
    acceptOutstandingFees: acceptOutstandingFees,
    ageOverrideReason: reason,
  );

  Map<String, dynamic> toWire() => {
    'academicYearId': academicYearId,
    'classId': classId,
    'sectionId': sectionId,
    'rollNumber': ?rollNumber,
    'dateOfBirth': ?dateOfBirth,
    'gender': ?gender,
    'acceptOutstandingFees': acceptOutstandingFees,
    'ageOverrideReason': ?ageOverrideReason,
  };
}

class ConversionResult {
  final String studentId;
  final String admissionNumber;
  final bool duplicate;
  const ConversionResult({
    required this.studentId,
    required this.admissionNumber,
    required this.duplicate,
  });
}
