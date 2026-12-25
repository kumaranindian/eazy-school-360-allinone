import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../academic_setup/presentation/widgets/age_override_dialog.dart';
import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/regional/regional_providers.dart';
import '../../../academic_setup/presentation/providers/academic_structure_providers.dart';
import '../../../fees/domain/money.dart';
import '../../../students/presentation/widgets/parents/parents_ui.dart';
import '../../domain/admission_application.dart';
import '../../../../core/regional/school_time.dart';
import '../../../../shared/dates/school_date_picker.dart';
import '../../domain/admission_conversion.dart';
import '../../domain/admission_enquiry.dart';
import '../../domain/admission_fee.dart';
import '../providers/admission_providers.dart';
import 'admission_widgets.dart';

/// Shown on an APPROVED application: converts it into a student (admission
/// number, placement, parents and links, all in one server step), or shows
/// the student it became.
class ConversionCard extends ConsumerWidget {
  final AdmissionApplication application;

  /// The enquiry behind the application: the second place a missing date of
  /// birth or gender is looked up before the dialog asks for it.
  final AdmissionEnquiry? enquiry;
  final EnquiryKey keyData;
  final bool canConvert;
  const ConversionCard({
    super.key,
    required this.application,
    this.enquiry,
    required this.keyData,
    required this.canConvert,
  });

  Future<void> _convert(
    BuildContext context,
    WidgetRef ref,
    int balanceMinor,
    String currency,
  ) async {
    final recorded = RecordedStudentDetails.of(application, enquiry: enquiry);
    final input = await showDialog<ConversionInput>(
      context: context,
      builder: (_) => ConvertDialog(
        application: application,
        recorded: recorded,
        keyData: keyData,
        balanceMinor: balanceMinor,
        currency: currency,
      ),
    );
    if (input == null || !context.mounted) return;
    var attempt = input;
    var r = await ref
        .read(admissionWriteControllerProvider.notifier)
        .convertToStudent(key: keyData, input: attempt);
    // The server found a detail missing that this screen thought was on
    // record (the record changed meanwhile): ask again, now for those fields.
    final missingErr = ref.read(admissionWriteControllerProvider).error;
    if (r == null &&
        context.mounted &&
        missingErr is ValidationFailure &&
        (missingErr.keys.contains('dateOfBirth') ||
            missingErr.keys.contains('gender'))) {
      final retry = await showDialog<ConversionInput>(
        context: context,
        builder: (_) => ConvertDialog(
          application: application,
          recorded: RecordedStudentDetails(
            dateOfBirth: missingErr.keys.contains('dateOfBirth')
                ? null
                : recorded.dateOfBirth,
            gender: missingErr.keys.contains('gender') ? null : recorded.gender,
          ),
          keyData: keyData,
          balanceMinor: balanceMinor,
          currency: currency,
          initial: attempt,
        ),
      );
      if (retry == null || !context.mounted) return;
      attempt = retry;
      r = await ref
          .read(admissionWriteControllerProvider.notifier)
          .convertToStudent(key: keyData, input: attempt);
    }
    // STU-01-DEF-03: outside the class age range, ask for the reason once.
    final ageErr = ref.read(admissionWriteControllerProvider).error;
    if (r == null &&
        context.mounted &&
        ageErr is ValidationFailure &&
        ageErr.keys.contains('AGE_OUT_OF_RANGE')) {
      final reason = await showAgeOverrideDialog(
        context,
        warning: ageErr.message,
      );
      if (reason == null || !context.mounted) return;
      attempt = attempt.withAgeOverride(reason);
      r = await ref
          .read(admissionWriteControllerProvider.notifier)
          .convertToStudent(key: keyData, input: attempt);
    }
    ref.invalidate(enquiryConversionProvider(keyData));
    ref.invalidate(enquiryFeesProvider(keyData));
    if (!context.mounted) return;
    if (r != null) {
      context.showSnackBar('Student created: ${r.admissionNumber}.');
    } else {
      final err = ref.read(admissionWriteControllerProvider).error;
      context.showSnackBar(
        err == null ? 'That did not work.' : userMessageFor(err),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conversion = ref.watch(enquiryConversionProvider(keyData));
    final fees = ref.watch(enquiryFeesProvider(keyData)).value ?? const [];
    final currency = ref.watch(regionalSettingsProvider).currency;
    final busy = ref.watch(admissionWriteControllerProvider).isLoading;
    final balance = AdmissionFeeSummary.of(fees).balanceMinor;
    return conversion.when(
      loading: () => const SizedBox.shrink(),
      error: (e, _) => ParentsCard(child: Text(userMessageFor(e))),
      data: (c) {
        if (c != null) {
          return ParentsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ParentsSectionTitle(
                  icon: Icons.school_outlined,
                  title: 'Converted to student',
                ),
                const SizedBox(height: 8),
                ParentsFactRow(
                  icon: Icons.badge_outlined,
                  label: 'Admission number',
                  text: c.admissionNumber,
                ),
                ParentsFactRow(
                  icon: Icons.family_restroom_outlined,
                  label: 'Parents linked',
                  text: '${c.parentIds.length}',
                ),
                if (c.filledAtConversion.isNotEmpty)
                  ParentsFactRow(
                    icon: Icons.edit_note_outlined,
                    label: 'Added at conversion',
                    text: [
                      for (final f in c.filledAtConversion)
                        f == 'dateOfBirth' ? 'Date of birth' : 'Gender',
                    ].join(', '),
                  ),
                if (c.studentId.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => context.push('/students/${c.studentId}'),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Open student'),
                    ),
                  ),
                ],
                if (c.feeNetPaidMinor > 0 || c.feeBalanceMinor > 0)
                  ParentsFactRow(
                    icon: Icons.payments_outlined,
                    label: 'Admission fees',
                    text:
                        'Paid ${Money.format(c.feeNetPaidMinor, currency: currency)}'
                        ' · Balance ${Money.format(c.feeBalanceMinor, currency: currency)}',
                  ),
              ],
            ),
          );
        }
        if (!canConvert) {
          return const ParentsCard(
            child: Text(
              'An administrator who may decide admissions converts this '
              'approved application into a student.',
            ),
          );
        }
        return ParentsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ParentsSectionTitle(
                icon: Icons.school_outlined,
                title: 'Convert to student',
              ),
              const SizedBox(height: 8),
              const Text(
                'Creates the student with the next admission number, places '
                'them in a section, and links the parents. This cannot be '
                'done twice.',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: busy
                    ? null
                    : () => _convert(context, ref, balance, currency),
                icon: const Icon(Icons.how_to_reg_outlined),
                label: const Text('Convert to student'),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Chooses the placement for a conversion and, as a fallback for older
/// records, asks for the date of birth and gender when neither the
/// application nor the enquiry has them ([recorded]).
class ConvertDialog extends ConsumerStatefulWidget {
  final AdmissionApplication application;
  final RecordedStudentDetails recorded;
  final EnquiryKey keyData;
  final int balanceMinor;
  final String currency;

  /// A previous attempt to start from (section, roll number, fee choice).
  final ConversionInput? initial;
  const ConvertDialog({
    super.key,
    required this.application,
    required this.recorded,
    required this.keyData,
    required this.balanceMinor,
    required this.currency,
    this.initial,
  });

  @override
  ConsumerState<ConvertDialog> createState() => _ConvertDialogState();
}

class _ConvertDialogState extends ConsumerState<ConvertDialog> {
  String? _sectionId;
  final _roll = TextEditingController();
  bool _accept = false;
  String? _dob;
  String? _gender;
  String? _error;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i != null) {
      _sectionId = i.sectionId;
      _roll.text = i.rollNumber ?? '';
      _accept = i.acceptOutstandingFees;
      _dob = i.dateOfBirth;
      _gender = i.gender;
    }
  }

  @override
  void dispose() {
    _roll.dispose();
    super.dispose();
  }

  Future<void> _pickDob() async {
    final today = SchoolTime.today();
    final picked = await showSchoolDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_dob ?? '') ?? DateTime(today.year - 5),
      firstDate: DateTime(today.year - 25),
      // At least 2 years old, as on the enquiry and application forms.
      lastDate: DateTime(today.year - 2, today.month, today.day),
    );
    if (picked != null) setState(() => _dob = SchoolTime.keyOf(picked));
  }

  void _submit() {
    final r = widget.recorded;
    if (_sectionId == null) {
      setState(() => _error = 'Choose a section.');
      return;
    }
    if (r.needsDateOfBirth && _dob == null) {
      setState(() => _error = 'Enter the date of birth.');
      return;
    }
    if (r.needsGender && _gender == null) {
      setState(() => _error = 'Choose the gender.');
      return;
    }
    if (widget.balanceMinor > 0 && !_accept) {
      setState(() => _error = 'Confirm that the unpaid fees may remain due.');
      return;
    }
    final roll = _roll.text.trim();
    Navigator.pop(
      context,
      ConversionInput(
        academicYearId: widget.application.academicYearId,
        classId: widget.application.classId,
        sectionId: _sectionId!,
        rollNumber: roll.isEmpty ? null : roll,
        // Only what is missing is sent: details on record are never replaced.
        dateOfBirth: r.needsDateOfBirth ? _dob : null,
        gender: r.needsGender ? _gender : null,
        acceptOutstandingFees: _accept,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.application;
    final r = widget.recorded;
    final scheme = Theme.of(context).colorScheme;
    final sections =
        ref
            .watch(
              sectionsProvider((
                schoolId: widget.keyData.schoolId,
                branchId: widget.keyData.branchId,
                academicYearId: a.academicYearId,
                classId: a.classId,
              )),
            )
            .value ??
        const [];
    return AlertDialog(
      title: const Text('Convert to student'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(a.studentName),
            if (!r.isComplete) ...[
              const SizedBox(height: 12),
              Container(
                key: const Key('conversion-missing-details'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'The application has no '
                  '${[if (r.needsDateOfBirth) 'date of birth', if (r.needsGender) 'gender'].join(' or ')}'
                  '. Fill it in here to create the student; it is also saved '
                  'to the application and the enquiry.',
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
            ],
            if (r.needsDateOfBirth) ...[
              const SizedBox(height: 12),
              InkWell(
                key: const Key('conversion-dob'),
                onTap: _pickDob,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Date of birth *',
                    suffixIcon: Icon(Icons.calendar_today_outlined, size: 18),
                  ),
                  child: Text(_dob == null ? 'Select date' : shortDate(_dob)),
                ),
              ),
            ],
            if (r.needsGender) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('conversion-gender'),
                value: _gender,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Gender *'),
                items: const [
                  DropdownMenuItem(value: 'MALE', child: Text('Male')),
                  DropdownMenuItem(value: 'FEMALE', child: Text('Female')),
                  DropdownMenuItem(value: 'OTHER', child: Text('Other')),
                ],
                onChanged: (v) => setState(() => _gender = v),
              ),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _sectionId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Section *'),
              items: [
                for (final s in sections)
                  DropdownMenuItem(value: s.sectionId, child: Text(s.name)),
              ],
              onChanged: (v) => setState(() => _sectionId = v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _roll,
              decoration: const InputDecoration(
                labelText: 'Roll number (optional)',
              ),
            ),
            if (widget.balanceMinor > 0) ...[
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _accept,
                onChanged: (v) => setState(() => _accept = v ?? false),
                title: Text(
                  'Admission fees of '
                  '${Money.format(widget.balanceMinor, currency: widget.currency)}'
                  ' are still due. Convert anyway.',
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: scheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Convert')),
      ],
    );
  }
}
