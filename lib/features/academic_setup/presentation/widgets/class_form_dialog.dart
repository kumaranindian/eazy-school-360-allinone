import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/activation_status.dart';
import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/validators/validators.dart';
import '../../domain/age_band_rules.dart';
import '../../domain/class_status_rules.dart';
import '../../domain/school_class.dart';
import 'class_status_flow.dart';
import '../providers/academic_structure_providers.dart';
import '../../../../shared/forms/app_form.dart';

class ClassFormDialog extends ConsumerStatefulWidget {
  final String schoolId;
  final String branchId;
  final String academicYearId;
  final String currentUserId;
  final int nextDisplayOrder;
  final SchoolClass? existing;

  const ClassFormDialog({
    super.key,
    required this.schoolId,
    required this.branchId,
    required this.academicYearId,
    required this.currentUserId,
    required this.nextDisplayOrder,
    this.existing,
  });

  @override
  ConsumerState<ClassFormDialog> createState() => _ClassFormDialogState();
}

class _ClassFormDialogState extends ConsumerState<ClassFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _code = TextEditingController(text: widget.existing?.code);
  late ActivationStatus _status =
      widget.existing?.status ?? ActivationStatus.active;

  // STU-01-DEF-03: the admission age range, prefilled from the stored band
  // or the name's default (Grade 1 -> 5-7). Both empty = no range.
  late final AgeBand? _initialBand = widget.existing?.ageBand;
  late final _minAge = TextEditingController(
    text: _initialBand?.minAge.toString() ?? '',
  );
  late final _maxAge = TextEditingController(
    text: _initialBand?.maxAge.toString() ?? '',
  );
  bool _ageTouched = false;

  int? _intOf(TextEditingController c) => int.tryParse(c.text.trim());

  String? _ageProblem() {
    final minText = _minAge.text.trim();
    final maxText = _maxAge.text.trim();
    if ((minText.isNotEmpty && _intOf(_minAge) == null) ||
        (maxText.isNotEmpty && _intOf(_maxAge) == null)) {
      return 'Enter whole years.';
    }
    return AgeBandRules.settingsProblem(_intOf(_minAge), _intOf(_maxAge));
  }

  /// A new class gets the name's default band until the user types one.
  void _suggestBand(String name) {
    if (_isEditing || _ageTouched) return;
    final band = AgeBandRules.defaultBand(name);
    _minAge.text = band?.minAge.toString() ?? '';
    _maxAge.text = band?.maxAge.toString() ?? '';
  }

  bool get _isEditing => widget.existing != null;

  /// Why the class cannot be deactivated (shown under Status).
  String? _statusError;

  ClassRef get _ref => ClassRef(
    schoolId: widget.schoolId,
    branchId: widget.branchId,
    academicYearId: widget.academicYearId,
    classId: widget.existing!.classId,
  );

  Future<void> _submit() async {
    setState(() => _statusError = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final statusChanged = _isEditing && _status != widget.existing!.status;
    if (statusChanged && _status == ActivationStatus.inactive) {
      final check = await checkClassDeactivation(
        context,
        ref,
        target: _ref,
        label: widget.existing!.name,
      );
      if (!mounted) return;
      switch (check) {
        case DeactivationBlocked(:final message):
          setState(() => _statusError = message);
          return;
        case DeactivationCancelled():
          return;
        case DeactivationConfirmed():
          break;
      }
    }

    final schoolClass = SchoolClass(
      classId: widget.existing?.classId ?? '',
      schoolId: widget.schoolId,
      branchId: widget.branchId,
      academicYearId: widget.academicYearId,
      name: _name.text.trim(),
      code: _code.text.trim(),
      displayOrder: widget.existing?.displayOrder ?? widget.nextDisplayOrder,
      status: _status,
      minAge: _intOf(_minAge),
      maxAge: _intOf(_maxAge),
    );

    final repository = ref.read(academicStructureRepositoryProvider);
    final success = await ref
        .read(academicStructureWriteControllerProvider.notifier)
        .run(
          () => _isEditing
              ? repository
                    .updateClass(schoolClass, updatedBy: widget.currentUserId)
                    .then(
                      (_) => statusChanged
                          ? repository.setClassStatus(
                              _ref,
                              active: _status == ActivationStatus.active,
                            )
                          : null,
                    )
              : repository
                    .createClass(schoolClass, createdBy: widget.currentUserId)
                    .then((_) {}),
        );

    if (!mounted) return;
    if (success) {
      Navigator.of(context).pop(true);
    } else {
      final error = ref.read(academicStructureWriteControllerProvider).error;
      if (statusChanged && error != null) {
        setState(() => _statusError = userMessageFor(error));
        return;
      }
      context.showSnackBar(
        error == null ? 'Unable to save the class.' : userMessageFor(error),
        isError: true,
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _minAge.dispose();
    _maxAge.dispose();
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
          Text(
            _isEditing ? 'Edit class' : 'Add class',
            style: context.textStyles.titleLarge,
          ),
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Class name',
              hintText: 'e.g. Class 5',
            ),
            onChanged: _suggestBand,
            validator: (v) => Validators.required(v, fieldName: 'Class name'),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            controller: _code,
            decoration: const InputDecoration(
              labelText: 'Class code (optional)',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextFormField(
                  key: const ValueKey('class-min-age'),
                  controller: _minAge,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _ageTouched = true,
                  decoration: const InputDecoration(labelText: 'Minimum age'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextFormField(
                  key: const ValueKey('class-max-age'),
                  controller: _maxAge,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _ageTouched = true,
                  decoration: const InputDecoration(
                    labelText: 'Maximum age',
                    errorMaxLines: 3,
                  ),
                  validator: (_) => _ageProblem(),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              'Age in completed years on the admission cut-off date '
              '(Settings › School profile). A child outside this range can '
              'still be admitted with a reason. Leave both empty for no range.',
              style: context.textStyles.bodySmall,
            ),
          ),
          if (_isEditing) ...[
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<ActivationStatus>(
              isExpanded: true,
              value: _status,
              key: const ValueKey('class-status'),
              decoration: InputDecoration(
                labelText: 'Status',
                errorText: _statusError,
                errorMaxLines: 6,
              ),
              items: [
                DropdownMenuItem(
                  value: ActivationStatus.active,
                  child: const Text('Active'),
                ),
                DropdownMenuItem(
                  value: ActivationStatus.inactive,
                  child: const Text('Inactive'),
                ),
              ],
              onChanged: (value) => setState(() {
                _status = value ?? _status;
                _statusError = null;
              }),
            ),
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
