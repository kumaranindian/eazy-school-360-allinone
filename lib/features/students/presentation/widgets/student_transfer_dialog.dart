import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/regional/school_time.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/date_formatting.dart';
import '../../../../shared/dates/school_date_picker.dart';
import '../../domain/academic_record_status.dart';
import '../../domain/student.dart';
import '../../domain/student_lifecycle_rules.dart';
import '../providers/student_providers.dart';
import 'placement_picker.dart';

/// Moves an ACTIVE student to a new class/section/academic year (brief §19,
/// STU-01-DEF-05). The old academic record is closed (never overwritten)
/// with the chosen [AcademicRecordStatus] on the effective date: a same-year
/// section change as `transferred`, an end-of-year promotion as `completed`.
/// The current section is refused; the roll number is unique in the new
/// section (left empty, the server gives the next free one).
///
/// A move to another branch is a separate, audited action — see
/// `StudentBranchTransferDialog`.
class StudentTransferDialog extends ConsumerStatefulWidget {
  final Student student;
  final String currentUserId;

  const StudentTransferDialog({
    super.key,
    required this.student,
    required this.currentUserId,
  });

  @override
  ConsumerState<StudentTransferDialog> createState() =>
      _StudentTransferDialogState();
}

class _StudentTransferDialogState extends ConsumerState<StudentTransferDialog> {
  PlacementChoice _choice = const PlacementChoice();
  final _rollNumber = TextEditingController();
  final _reason = TextEditingController();
  late DateTime _effectiveDate = SchoolTime.wallNow();
  AcademicRecordStatus _closeOldRecordAs = AcademicRecordStatus.transferred;

  String? _sectionError;
  String? _dateError;
  String? _reasonError;
  String? _rollError;

  String? _sameSection(PlacementChoice c) => !c.isComplete
      ? null
      : StudentLifecycleRules.sameSectionProblem(
          studentName: widget.student.displayName,
          currentYearId: widget.student.currentAcademicYearId,
          currentClassId: widget.student.currentClassId,
          currentSectionId: widget.student.currentSectionId,
          yearId: c.academicYearId!,
          classId: c.classId!,
          sectionId: c.sectionId!,
          placementLabel: c.label,
        );

  Future<void> _pickDate() async {
    final first = _choice.yearStart ?? DateTime(2000);
    final last = _choice.yearEnd ?? DateTime(2100);
    final d = _effectiveDate;
    final initial = d.isBefore(first) ? first : (d.isAfter(last) ? last : d);
    final picked = await showSchoolDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      helpText: 'Date of the move',
    );
    if (picked != null) {
      setState(() {
        _effectiveDate = picked;
        _dateError = null;
      });
    }
  }

  String? _dateProblem() {
    final s = _choice.yearStart;
    final e = _choice.yearEnd;
    final d = DateTime(
      _effectiveDate.year,
      _effectiveDate.month,
      _effectiveDate.day,
    );
    if (s != null &&
        e != null &&
        (d.isBefore(DateTime(s.year, s.month, s.day)) ||
            d.isAfter(DateTime(e.year, e.month, e.day)))) {
      return 'The date must fall inside ${_choice.yearName} '
          '(${formatDisplayDate(s)} – ${formatDisplayDate(e)}).';
    }
    final admitted = widget.student.admissionDate;
    if (d.isBefore(DateTime(admitted.year, admitted.month, admitted.day))) {
      return 'The date cannot be before the admission date '
          '(${formatDisplayDate(admitted)}).';
    }
    return null;
  }

  Future<void> _submit() async {
    setState(() {
      _sectionError = _choice.isComplete
          ? _sameSection(_choice)
          : 'Choose an academic year, class and section.';
      _reasonError = StudentLifecycleRules.freeReasonProblem(_reason.text);
      _dateError = _dateProblem();
      _rollError = null;
    });
    if (_sectionError != null || _reasonError != null || _dateError != null) {
      return;
    }
    final roll = _rollNumber.text.trim();
    final result = await ref
        .read(studentWriteControllerProvider.notifier)
        .transferStudent(
          schoolId: widget.student.schoolId,
          branchId: widget.student.branchId,
          studentId: widget.student.studentId,
          newAcademicYearId: _choice.academicYearId!,
          newClassId: _choice.classId!,
          newSectionId: _choice.sectionId!,
          newRollNumber: roll.isEmpty ? null : roll,
          closeOldRecordAs: _closeOldRecordAs,
          effectiveDate: _effectiveDate,
          reason: _reason.text.trim(),
          updatedBy: widget.currentUserId,
        );
    if (!mounted) return;
    if (result != null) {
      context.showSnackBar(
        '${widget.student.displayName} moved to '
        '${result.placement.isEmpty ? _choice.label : result.placement}, '
        'roll number ${result.rollNumber}.',
      );
      Navigator.of(context).pop(true);
      return;
    }
    final error = ref.read(studentWriteControllerProvider).error;
    if (error is ValidationFailure && error.keys.isNotEmpty) {
      final k = error.keys.first;
      setState(() {
        if (k == 'sectionId' || k == 'classId') _sectionError = error.message;
        if (k == 'effectiveDate') _dateError = error.message;
        if (k == 'reason') _reasonError = error.message;
        if (k == 'rollNumber') _rollError = error.message;
      });
      if (const [
        'sectionId',
        'classId',
        'effectiveDate',
        'reason',
        'rollNumber',
      ].contains(k)) {
        return;
      }
    }
    context.showSnackBar(
      error == null
          ? 'Unable to transfer this student.'
          : userMessageFor(error),
      isError: true,
    );
  }

  @override
  void dispose() {
    _rollNumber.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isSaving = ref.watch(studentWriteControllerProvider).isLoading;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Transfer or promote', style: context.textStyles.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Moves ${widget.student.displayName} to another class or section '
            'of this branch. The current class is kept in the history.',
            style: context.textStyles.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          PlacementPicker(
            schoolId: widget.student.schoolId,
            branchId: widget.student.branchId,
            initialYearId: widget.student.currentAcademicYearId,
            sectionError: _sectionError,
            onChanged: (c) => setState(() {
              _choice = c;
              _sectionError = _sameSection(c);
              _dateError = null;
            }),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            key: const ValueKey('transfer-date'),
            onPressed: _pickDate,
            icon: const Icon(Icons.event),
            label: Text(
              'Date of the move: ${formatDisplayDate(_effectiveDate)}',
            ),
          ),
          if (_dateError != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                _dateError!,
                key: const ValueKey('transfer-date-error'),
                style: TextStyle(color: context.colors.error),
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            key: const ValueKey('transfer-roll'),
            controller: _rollNumber,
            onChanged: (_) {
              if (_rollError != null) setState(() => _rollError = null);
            },
            decoration: InputDecoration(
              labelText: 'Roll number in the new section',
              helperText: 'Leave empty to give the next free number.',
              errorText: _rollError,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            key: const ValueKey('transfer-reason'),
            controller: _reason,
            onChanged: (_) {
              if (_reasonError != null) setState(() => _reasonError = null);
            },
            decoration: InputDecoration(
              labelText: 'Reason',
              errorText: _reasonError,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          DropdownButtonFormField<AcademicRecordStatus>(
            isExpanded: true,
            value: _closeOldRecordAs,
            decoration: const InputDecoration(
              labelText: 'Close previous placement as',
            ),
            items: const [
              DropdownMenuItem(
                value: AcademicRecordStatus.transferred,
                child: Text('Transferred (section change)'),
              ),
              DropdownMenuItem(
                value: AcademicRecordStatus.completed,
                child: Text('Completed (promotion)'),
              ),
            ],
            onChanged: (value) =>
                setState(() => _closeOldRecordAs = value ?? _closeOldRecordAs),
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: isSaving
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: AppSpacing.sm),
              FilledButton(
                key: const ValueKey('transfer-save'),
                onPressed: isSaving ? null : _submit,
                child: isSaving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Move'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
