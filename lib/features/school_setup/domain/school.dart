import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/constants/firestore_fields.dart';
import '../../../core/features/feature_catalogue.dart';
import '../../../core/regional/country.dart';
import '../../../core/regional/regional_settings.dart';
import 'school_status.dart';

/// The `/schools/{schoolId}` document — the tenant root. Every
/// tenant-owned collection traces back to a `schoolId` that must exist
/// here (see FIRESTORE_ARCHITECTURE.md).
class School {
  final String schoolId;
  final String name;
  final String? shortName;
  final String? code;
  final String? logoUrl;
  final String email;
  final String? phone;
  final String? alternatePhone;
  final String? website;
  final String? addressLine1;
  final String? addressLine2;
  final String? city;
  final String? state;
  final String? country;
  final String? postalCode;

  /// The admission age cut-off (STU-01-DEF-03); null = 31 March. Ages are
  /// counted on this day of the academic year's start year.
  final int? ageCutoffMonth;
  final int? ageCutoffDay;

  /// PAR-01-TC-22: class teachers accept parent messages unless they opt out
  /// (default on).
  final bool parentsMessageClassTeachers;

  /// The branch shown by default where a single branch must be assumed
  /// (e.g. a future single-branch report). Null until an admin picks one;
  /// never required for tenant isolation itself.
  final String? defaultBranchId;
  final SchoolStatus status;

  /// Country, currency, time zone and date format; every branch follows it.
  /// [regionalConfigured] is false for a school that predates the setting
  /// (it then behaves as [RegionalSettings.legacy]).
  final RegionalSettings regional;
  final bool regionalConfigured;

  /// Set by the server when the first fee structure, invoice or payment is
  /// created: from then on the currency can no longer be changed.
  final bool currencyLocked;

  /// Modules the platform has switched on or off for this school (server-written;
  /// a missing entry means on). See [moduleEnabled].
  final Map<String, bool> features;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? createdBy;
  final String? updatedBy;

  const School({
    required this.schoolId,
    required this.name,
    this.shortName,
    this.code,
    this.logoUrl,
    required this.email,
    this.phone,
    this.alternatePhone,
    this.website,
    this.addressLine1,
    this.addressLine2,
    this.city,
    this.state,
    this.country,
    this.postalCode,
    this.ageCutoffMonth,
    this.ageCutoffDay,
    this.parentsMessageClassTeachers = true,
    this.defaultBranchId,
    required this.status,
    this.regional = RegionalSettings.legacy,
    this.regionalConfigured = false,
    this.currencyLocked = false,
    this.features = const {},
    this.createdAt,
    this.updatedAt,
    this.createdBy,
    this.updatedBy,
  });

  School copyWith({
    String? name,
    String? shortName,
    String? code,
    String? logoUrl,
    String? email,
    String? phone,
    String? alternatePhone,
    String? website,
    String? addressLine1,
    String? addressLine2,
    String? city,
    String? state,
    String? country,
    String? postalCode,
    int? ageCutoffMonth,
    int? ageCutoffDay,
    bool? parentsMessageClassTeachers,
    String? defaultBranchId,
    RegionalSettings? regional,
  }) {
    return School(
      schoolId: schoolId,
      name: name ?? this.name,
      shortName: shortName ?? this.shortName,
      code: code ?? this.code,
      logoUrl: logoUrl ?? this.logoUrl,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      alternatePhone: alternatePhone ?? this.alternatePhone,
      website: website ?? this.website,
      addressLine1: addressLine1 ?? this.addressLine1,
      addressLine2: addressLine2 ?? this.addressLine2,
      city: city ?? this.city,
      state: state ?? this.state,
      country: country ?? this.country,
      postalCode: postalCode ?? this.postalCode,
      ageCutoffMonth: ageCutoffMonth ?? this.ageCutoffMonth,
      ageCutoffDay: ageCutoffDay ?? this.ageCutoffDay,
      parentsMessageClassTeachers:
          parentsMessageClassTeachers ?? this.parentsMessageClassTeachers,
      defaultBranchId: defaultBranchId ?? this.defaultBranchId,
      status: status,
      regional: regional ?? this.regional,
      regionalConfigured: regional != null || regionalConfigured,
      currencyLocked: currencyLocked,
      features: features,
      createdAt: createdAt,
      updatedAt: updatedAt,
      createdBy: createdBy,
      updatedBy: updatedBy,
    );
  }

  factory School.fromFirestore(String schoolId, Map<String, dynamic> data) {
    return School(
      schoolId: schoolId,
      name: data[FirestoreFields.name] as String? ?? '',
      shortName: data['shortName'] as String?,
      code: data['code'] as String?,
      logoUrl: data['logoUrl'] as String?,
      email: data['email'] as String? ?? '',
      phone: data['phone'] as String?,
      alternatePhone: data['alternatePhone'] as String?,
      website: data['website'] as String?,
      addressLine1: data['addressLine1'] as String?,
      addressLine2: data['addressLine2'] as String?,
      city: data['city'] as String?,
      state: data['state'] as String?,
      country: data['country'] as String?,
      postalCode: data['postalCode'] as String?,
      ageCutoffMonth: (data['ageCutoffMonth'] as num?)?.toInt(),
      ageCutoffDay: (data['ageCutoffDay'] as num?)?.toInt(),
      parentsMessageClassTeachers: data['parentsMessageClassTeachers'] != false,
      defaultBranchId: data['defaultBranchId'] as String?,
      status: SchoolStatus.fromWireValue(
        data[FirestoreFields.status] as String,
      ),
      regional: RegionalSettings.fromSchoolMap(data),
      regionalConfigured: data['currency'] is String,
      currencyLocked: data['currencyLocked'] == true,
      features: {
        for (final e in Map<String, dynamic>.from(
          (data['features'] as Map?) ?? const {},
        ).entries)
          if (e.value is bool) e.key: e.value as bool,
      },
      createdAt: (data[FirestoreFields.createdAt] as Timestamp?)?.toDate(),
      updatedAt: (data[FirestoreFields.updatedAt] as Timestamp?)?.toDate(),
      createdBy: data[FirestoreFields.createdBy] as String?,
      updatedBy: data[FirestoreFields.updatedBy] as String?,
    );
  }

  /// True unless the platform switched [feature] off for this school.
  bool moduleEnabled(String feature) => featureUsable(features, feature);

  Map<String, dynamic> toFirestoreCreate({required String createdBy}) {
    return {
      ..._profileFields(),
      ...regional.toMap(),
      FirestoreFields.status: status.wireValue,
      FirestoreFields.createdAt: FieldValue.serverTimestamp(),
      FirestoreFields.updatedAt: FieldValue.serverTimestamp(),
      FirestoreFields.createdBy: createdBy,
      FirestoreFields.updatedBy: createdBy,
    };
  }

  /// Fields a `SCHOOL_ADMIN` is allowed to change — must match exactly
  /// what `firestore.rules`' school-update rule permits via
  /// `diff().affectedKeys().hasOnly([...])`. Deliberately excludes
  /// `status` (a platform-level decision, see SECURITY_ARCHITECTURE.md).
  Map<String, dynamic> toFirestoreProfileUpdate({required String updatedBy}) {
    return {
      ..._profileFields(),
      FirestoreFields.updatedAt: FieldValue.serverTimestamp(),
      FirestoreFields.updatedBy: updatedBy,
    };
  }

  /// The regional settings only (country, currency, time zone, date format).
  /// Must match the keys `firestore.rules` lets a school admin change; the
  /// currency is refused once the server has set [currencyLocked].
  Map<String, dynamic> toFirestoreRegionalUpdate({required String updatedBy}) {
    return {
      ...regional.toMap(),
      // The profile shows this one value (SET-01-OBS-05).
      'country': Countries.byCode(regional.countryCode)?.name,
      FirestoreFields.updatedAt: FieldValue.serverTimestamp(),
      FirestoreFields.updatedBy: updatedBy,
    };
  }

  /// The profile as the `saveSchoolProfile` callable takes it (the server
  /// checks and normalises the phones, PIN and website). The country is not
  /// part of it: it follows Regional settings (SET-01-OBS-05).
  Map<String, dynamic> toProfileCallable() => {
    'name': name,
    'shortName': shortName,
    'code': code,
    'email': email,
    'phone': phone,
    'alternatePhone': alternatePhone,
    'website': website,
    'addressLine1': addressLine1,
    'addressLine2': addressLine2,
    'city': city,
    'state': state,
    'postalCode': postalCode,
    'parentsMessageClassTeachers': parentsMessageClassTeachers,
    if (ageCutoffMonth != null && ageCutoffDay != null) ...{
      'ageCutoffMonth': ageCutoffMonth,
      'ageCutoffDay': ageCutoffDay,
    },
  };

  Map<String, dynamic> _profileFields() {
    return {
      FirestoreFields.name: name,
      'shortName': shortName,
      'code': code,
      'logoUrl': logoUrl,
      'email': email,
      'phone': phone,
      'alternatePhone': alternatePhone,
      'website': website,
      'addressLine1': addressLine1,
      'addressLine2': addressLine2,
      'city': city,
      'state': state,
      'country': country,
      'postalCode': postalCode,
      'defaultBranchId': defaultBranchId,
    };
  }
}
