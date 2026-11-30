import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/regional/school_time.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/date_formatting.dart';
import '../../../../shared/dates/school_date_picker.dart';
import '../../../fees/domain/money.dart';
import '../../domain/student.dart';
import '../../domain/student_lifecycle_rules.dart';
import '../../domain/student_repository.dart';
import '../../domain/student_status.dart';
import '../providers/student_providers.dart';
import 'placement_picker.dart';

/// A lifecycle status change (brief §20, STU-01-DEF-06), through the
/// `changeStudentStatus` callable; never deletes the student.
///
/// - Left / Withdrawn / Passed out: a leaving date (not in the future, not
///   before the admission) and a reason from the list (+ notes). The class
///   placement closes on that date and the roll number is freed. Unpaid
///   invoices are shown as a warning before saving.
/// - Re-admit (a student who left): a reason and the class to return to.
class StudentStatusDialog extends ConsumerStatefulWidget {
  final Student student;
  final String currentUserId;

  const StudentStatusDialog({
    super.key,
    required this.student,
    required this.currentUserId,
  });

  @override
  ConsumerState<StudentStatusDialog> createState() =>
      _StudentStatusDialogState();
}

class _StudentStatusDialogState extends ConsumerState<StudentStatusDialog> {
  late final List<StudentStatus> _choices = StudentLifecycleRules.choicesFrom(
    widget.student.status,
  );
  late StudentStatus? _status = _choices.length == 1 ? _choices.first : null;
  late DateTime _effectiveDate = SchoolTime.wallNow();
  String? _reasonCode;
  final _notes = TextEditingController();
  final _freeReason = TextEditingController();
  PlacementChoice _placement = const PlacementChoice();
  final _roll = TextEditingController();

  String? _statusError;
  String? _dateError;
  String? _reasonError;
  String? _notesError;
  String? _placementError;
  String? _rollError;

  bool get _readmit =>
      widget.student.status.isLeaving && _status == StudentStatus.active;

  /// Back to Active (re-admit or reactivate): a free-text reason.
  bool get _toActive => _status == StudentStatus.active;

  bool get _leaving => _status?.isLeaving ?? false;

  Future<void> _pickDate() async {
    final today = SchoolTime.wallNow();
    final admitted = widget.student.admissionDate;
    final first = DateTime(admitted.year, admitted.month, admitted.day);
    final last = DateTime(today.year, today.month, today.day);
    final d = _effectiveDate;
    final picked = await showSchoolDatePicker(
      context: context,
      initialDate: d.isBefore(first) ? first : (d.isAfter(last) ? last : d),
      firstDate: first.isAfter(last) ? last : first,
      lastDate: last,
      helpText: _leaving ? 'Leaving date' : 'Effective date',
    );
    if (picked != null) {
      setState(() {
        _effectiveDate = picked;
        _dateError = null;
      });
    }
  }

  bool _validate() {
    final s = _status;
    setState(() {
      _statusError = s == null ? 'Choose the new status.' : null;
      _dateError = StudentLifecycleRules.dateProblem(
        _effectiveDate,
        today: SchoolTime.wallNow(),
        admissionDate: widget.student.admissionDate,
        notBefore: _toActive ? widget.student.statusChangeDate : null,
        notBeforeLabel: widget.student.status.isLeaving
            ? 'the student left'
            : 'the student was set inactive',
        format: formatDisplayDate,
      );
      _reasonError = null;
      _notesError = null;
      _placementError = null;
      if (s != null && _toActive) {
        _reasonError = StudentLifecycleRules.freeReasonProblem(
          _freeReason.text,
        );
        if (_readmit && !_placement.isComplete) {
          _placementError = 'Choose the class and section to re-admit into.';
        }
      } else if (s != null) {
        final problem = StudentLifecycleRules.reasonProblem(
          _reasonCode,
          _notes.text,
        );
        if (problem == 'Choose a reason.') {
          _reasonError = problem;
        } else {
          _notesError = problem;
        }
      }
    });
    return [
      _statusError,
      _dateError,
      _reasonError,
      _notesError,
      _placementError,
    ].every((e) => e == null);
  }

  Future<bool> _confirmUnpaid(StudentStatusResult dry) async {
    final balance = dry.currency == null
        ? '${dry.unpaidMinor}'
        : Money.format(dry.unpaidMinor, currency: dry.currency!);
    final warning = StudentLifecycleRules.unpaidWarning(
      dry.unpaidInvoices,
      balance,
    );
    if (warning == null) return true;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Unpaid invoices'),
        content: Text(warning),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Go back'),
          ),
          FilledButton(
            key: const ValueKey('confirm-unpaid'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Change status anyway'),
          ),
        ],
      ),
    );
    return go ?? false;
  }

  Future<StudentStatusResult?> _call({bool dryRun = false}) {
    final s = widget.student;
    final notes = _notes.text.trim();
    if (dryRun) {
      // The warning comes from the server; a failed check never blocks.
      return ref
          .read(studentRepositoryProvider)
          .changeStudentStatus(
            schoolId: s.schoolId,
            branchId: s.branchId,
            studentId: s.studentId,
            status: _status!,
            effectiveDate: _effectiveDate,
            reasonCode: _reasonCode,
            notes: notes.isEmpty ? null : notes,
            dryRun: true,
            updatedBy: widget.currentUserId,
          )
          .then<StudentStatusResult?>((r) => r)
          .catchError((Object _) => null);
    }
    final roll = _roll.text.trim();
    return ref
        .read(studentWriteControllerProvider.notifier)
        .changeStatus(
          schoolId: s.schoolId,
          branchId: s.branchId,
          studentId: s.studentId,
          status: _status!,
          effectiveDate: _effectiveDate,
          reasonCode: _toActive ? null : _reasonCode,
          reason: _toActive ? _freeReason.text.trim() : null,
          notes: _toActive || notes.isEmpty ? null : notes,
          placement: _readmit
              ? ReadmitPlacement(
                  academicYearId: _placement.academicYearId!,
                  classId: _placement.classId!,
                  sectionId: _placement.sectionId!,
                  rollNumber: roll.isEmpty ? null : roll,
                )
              : null,
          updatedBy: widget.currentUserId,
        );
  }

  Future<void> _submit() async {
    if (!_validate()) return;
    if (_leaving) {
      final dry = await _call(dryRun: true);
      if (!mounted) return;
      if (dry != null && !await _confirmUnpaid(dry)) return;
      if (!mounted) return;
    }
    final result = await _call();
    if (!mounted) return;
    if (result != null) {
      final name = widget.student.displayName;
      context.showSnackBar(
        _readmit
            ? '$name was re-admitted to ${_placement.label}, roll number '
                  '${result.rollNumber ?? '—'}.'
            : '$name is now ${_status!.displayName.toLowerCase()}.',
      );
      Navigator.of(context).pop(true);
      return;
    }
    final error = ref.read(studentWriteControllerProvider).error;
    if (error is ValidationFailure && error.keys.isNotEmpty) {
      final k = error.keys.first;
      var placed = true;
      setState(() {
        switch (k) {
          case 'effectiveDate':
            _dateError = error.message;
          case 'reasonCode':
          case 'reason':
            _reasonError = error.message;
          case 'notes':
            _notesError = error.message;
          case 'sectionId':
          case 'classId':
            _placementError = error.message;
          case 'rollNumber':
            _rollError = error.message;
          case 'status':
            _statusError = error.message;
          default:
            placed = false;
        }
      });
      if (placed) return;
    }
    context.showSnackBar(
      error == null ? 'Unable to change status.' : userMessageFor(error),
      isError: true,
    );
  }

  @override
  void dispose() {
    _notes.dispose();
    _freeReason.dispose();
    _roll.dispose();
    super.dispose();
  }

  Widget _error(String? text, String key) => text == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            text,
            key: ValueKey(key),
            style: TextStyle(color: context.colors.error),
          ),
        );

  @override
  Widget build(BuildContext context) {
    final isSaving = ref.watch(studentWriteControllerProvider).isLoading;
    final s = widget.student;
    final title = s.status.isLeaving
        ? 'Re-admit ${s.displayName}'
        : 'Change status';

    if (_choices.isEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: context.textStyles.titleLarge),
          const SizedBox(height: AppSpacing.md),
          const Text(
            'This student was moved to another branch. Change the status '
            'there.',
          ),
          const SizedBox(height: AppSpacing.lg),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Close'),
            ),
          ),
        ],
      );
    }

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: context.textStyles.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Now: ${s.status.displayName}'
            '${s.statusChangeDate != null && s.status != StudentStatus.active ? ' since ${formatDisplayDate(s.statusChangeDate!)}' : ''}'
            '${s.statusChangeReason != null && s.status != StudentStatus.active ? ' (${s.statusChangeReason})' : ''}',
            style: context.textStyles.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          if (_choices.length > 1)
            DropdownButtonFormField<StudentStatus>(
              key: const ValueKey('status-choice'),
              isExpanded: true,
              value: _status,
              decoration: InputDecoration(
                labelText: 'New status',
                errorText: _statusError,
              ),
              items: [
                for (final c in _choices)
                  DropdownMenuItem(value: c, child: Text(c.displayName)),
              ],
              onChanged: (value) => setState(() {
                _status = value;
                _statusError = null;
                _reasonError = null;
                _notesError = null;
              }),
            ),
          if (_leaving)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                'The class placement closes on this date, the roll number is '
                'freed and the student leaves the class registers. The '
                'history is kept.',
                style: context.textStyles.bodySmall,
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            key: const ValueKey('status-date'),
            onPressed: _pickDate,
            icon: const Icon(Icons.event),
            label: Text(
              '${_leaving ? 'Leaving date' : 'Effective date'}: '
              '${formatDisplayDate(_effectiveDate)}',
            ),
          ),
          _error(_dateError, 'status-date-error'),
          const SizedBox(height: AppSpacing.sm),
          if (_status != null && !_toActive) ...[
            DropdownButtonFormField<String>(
              key: const ValueKey('status-reason'),
              isExpanded: true,
              value: _reasonCode,
              decoration: InputDecoration(
                labelText: 'Reason',
                errorText: _reasonError,
              ),
              items: [
                for (final r in StudentLifecycleRules.reasons)
                  DropdownMenuItem(value: r.code, child: Text(r.label)),
              ],
              onChanged: (v) => setState(() {
                _reasonCode = v;
                _reasonError = null;
                _notesError = null;
              }),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('status-notes'),
              controller: _notes,
              maxLines: 2,
              onChanged: (_) {
                if (_notesError != null) setState(() => _notesError = null);
              },
              decoration: InputDecoration(
                labelText:
                    StudentLifecycleRules.reasonFor(_reasonCode)?.needsNotes ??
                        false
                    ? 'Notes'
                    : 'Notes (optional)',
                errorText: _notesError,
              ),
            ),
          ],
          if (_toActive) ...[
            TextField(
              key: const ValueKey('status-free-reason'),
              controller: _freeReason,
              onChanged: (_) {
                if (_reasonError != null) setState(() => _reasonError = null);
              },
              decoration: InputDecoration(
                labelText: _readmit ? 'Reason for re-admission' : 'Reason',
                errorText: _reasonError,
              ),
            ),
            if (_readmit) ...[
              const SizedBox(height: AppSpacing.sm),
              PlacementPicker(
                schoolId: s.schoolId,
                branchId: s.branchId,
                initialYearId: s.currentAcademicYearId,
                sectionError: _placementError,
                onChanged: (c) => setState(() {
                  _placement = c;
                  _placementError = null;
                }),
              ),
              if (_placement.classId == null)
                _error(_placementError, 'status-placement-error'),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                key: const ValueKey('status-roll'),
                controller: _roll,
                onChanged: (_) {
                  if (_rollError != null) setState(() => _rollError = null);
                },
                decoration: InputDecoration(
                  labelText: 'Roll number',
                  helperText: 'Leave empty to give the next free number.',
                  errorText: _rollError,
                ),
              ),
            ],
          ],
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
                key: const ValueKey('status-save'),
                onPressed: isSaving ? null : _submit,
                child: isSaving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_readmit ? 'Re-admit' : 'Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
