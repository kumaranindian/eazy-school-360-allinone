import '../../../../core/regional/school_time.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/date_formatting.dart';
import '../../../../core/validators/validators.dart';
import '../../domain/academic_year.dart';
import '../../domain/academic_year_status.dart';
import '../../domain/school_academic_year.dart';
import '../providers/academic_structure_providers.dart';
import '../../../../shared/forms/app_form.dart';
import '../../../../shared/dates/school_date_picker.dart';

class AcademicYearFormDialog extends ConsumerStatefulWidget {
  final String schoolId;
  final String branchId;
  final String currentUserId;
  final AcademicYear existing;

  /// Years are created by opening a school-wide year (see
  /// `OpenSchoolYearDialog`); this dialog only edits one. A year opened from the
  /// school-wide registry keeps the school's name and dates — only its status
  /// is the branch's to change.
  const AcademicYearFormDialog({
    super.key,
    required this.schoolId,
    required this.branchId,
    required this.currentUserId,
    required this.existing,
  });

  @override
  ConsumerState<AcademicYearFormDialog> createState() =>
      _AcademicYearFormDialogState();
}

class _AcademicYearFormDialogState
    extends ConsumerState<AcademicYearFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing.name);
  late DateTime? _startDate = widget.existing.startDate;
  late DateTime? _endDate = widget.existing.endDate;
  late AcademicYearStatus _status = widget.existing.status;

  bool get _linked => widget.existing.schoolYearId != null;

  /// Shown under the dates (SET-01-DEF-04), cleared on a new pick.
  String? _dateError;

  Future<void> _pickDate({required bool isStart}) async {
    final picked = await showSchoolDatePicker(
      context: context,
      initialDate: (isStart ? _startDate : _endDate) ?? SchoolTime.wallNow(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        isStart ? _startDate = picked : _endDate = picked;
        _dateError = null;
      });
    }
  }

  Future<void> _submit({bool makeCurrent = false}) async {
    setState(() => _dateError = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final range = SchoolYearRules.rangeProblem(_startDate, _endDate);
    if (range != null) {
      setState(() => _dateError = range);
      return;
    }

    final year = AcademicYear(
      academicYearId: widget.existing.academicYearId,
      schoolId: widget.schoolId,
      branchId: widget.branchId,
      name: _name.text.trim(),
      startDate: _startDate!,
      endDate: _endDate!,
      status: _status,
      schoolYearId: widget.existing.schoolYearId,
    );

    final repository = ref.read(academicStructureRepositoryProvider);
    final success = await ref
        .read(academicStructureWriteControllerProvider.notifier)
        .run(
          () => repository.updateAcademicYear(
            year,
            updatedBy: widget.currentUserId,
            makeCurrent: makeCurrent,
          ),
        );

    if (!mounted) return;
    if (success) {
      Navigator.of(context).pop(true);
    } else {
      final error = ref.read(academicStructureWriteControllerProvider).error;
      // One current year per branch: confirm, then switch in one go.
      if (error is ValidationFailure &&
          error.keys.contains('CURRENT_YEAR_EXISTS') &&
          !makeCurrent) {
        final sure = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Change the current year?'),
            content: Text(error.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('confirm-make-current'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Make current'),
              ),
            ],
          ),
        );
        if (sure == true && mounted) await _submit(makeCurrent: true);
        return;
      }
      if (error is ValidationFailure &&
          error.keys.any((k) => k == 'startDate' || k == 'endDate')) {
        setState(() => _dateError = error.message);
        return;
      }
      context.showSnackBar(
        error == null
            ? 'Unable to save the academic year.'
            : userMessageFor(error),
        isError: true,
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isSaving = ref
        .watch(academicStructureWriteControllerProvider)
        .isLoading;

    return AppForm(
      formKey: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Edit academic year', style: context.textStyles.titleLarge),
          if (_linked)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                'Set by the school. Only the status can be changed here.',
                style: context.textStyles.bodySmall,
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            controller: _name,
            readOnly: _linked,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'e.g. 2026-2027',
            ),
            validator: (v) => Validators.required(v, fieldName: 'Name'),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _linked ? null : () => _pickDate(isStart: true),
                  child: Text(
                    _startDate == null
                        ? 'Start date'
                        : formatDisplayDate(_startDate!),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton(
                  onPressed: _linked ? null : () => _pickDate(isStart: false),
                  child: Text(
                    _endDate == null
                        ? 'End date'
                        : formatDisplayDate(_endDate!),
                  ),
                ),
              ),
            ],
          ),
          if (_dateError != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                _dateError!,
                key: const ValueKey('academic-year-date-error'),
                style: TextStyle(color: context.colors.error),
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          DropdownButtonFormField<AcademicYearStatus>(
            isExpanded: true,
            value: _status,
            decoration: const InputDecoration(labelText: 'Status'),
            items: [
              for (final s in AcademicYearStatus.values)
                DropdownMenuItem(value: s, child: Text(s.displayName)),
            ],
            onChanged: (value) => setState(() => _status = value ?? _status),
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
                onPressed: isSaving ? null : _submit,
                child: isSaving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
