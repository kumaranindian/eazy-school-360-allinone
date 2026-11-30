import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/validators/validators.dart';
import '../../domain/branch.dart';
import '../../../../core/regional/regional_providers.dart';
import '../../../../shared/forms/server_field_errors.dart';
import '../../domain/branch_status.dart';
import '../providers/school_profile_providers.dart';
import '../../../../shared/forms/app_form.dart';

/// Create/edit form for a [Branch], shown inside
/// `showAdaptiveAppDialog` by `branches_page.dart`. Pass [existing] to
/// edit; omit it to create a new branch.
class BranchFormDialog extends ConsumerStatefulWidget {
  final String schoolId;
  final String currentUserId;
  final Branch? existing;
  final List<Branch> siblingsForValidation;

  const BranchFormDialog({
    super.key,
    required this.schoolId,
    required this.currentUserId,
    this.existing,
    required this.siblingsForValidation,
  });

  @override
  ConsumerState<BranchFormDialog> createState() => _BranchFormDialogState();
}

class _BranchFormDialogState extends ConsumerState<BranchFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _code = TextEditingController(text: widget.existing?.code);
  late final _email = TextEditingController(text: widget.existing?.email);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  late final _addressLine1 = TextEditingController(
    text: widget.existing?.addressLine1,
  );
  late final _city = TextEditingController(text: widget.existing?.city);
  late final _state = TextEditingController(text: widget.existing?.state);
  late final _postalCode = TextEditingController(
    text: widget.existing?.postalCode,
  );
  final _serverErrors = ServerFieldErrors();
  static const _fields = ['name', 'code', 'email', 'phone', 'postalCode'];

  /// The school's country (Regional settings) decides the phone and PIN rules.
  String get _country => ref.read(regionalSettingsProvider).countryCode;

  bool get _isEditing => widget.existing != null;

  String? _validateCode(String? value) {
    final requiredError = Validators.required(value, fieldName: 'Branch code');
    if (requiredError != null) return requiredError;
    final duplicate = widget.siblingsForValidation.any(
      (b) =>
          b.branchId != widget.existing?.branchId &&
          b.code?.toLowerCase() == value!.trim().toLowerCase(),
    );
    if (duplicate) return 'This branch code is already used by another branch.';
    return null;
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final branch = Branch(
      branchId: widget.existing?.branchId ?? '',
      schoolId: widget.schoolId,
      name: _name.text.trim(),
      code: _code.text.trim(),
      email: _email.text.trim(),
      phone: Validators.normalizePhone(_phone.text, countryCode: _country),
      addressLine1: _addressLine1.text.trim(),
      // Not on this form: kept as they are.
      addressLine2: widget.existing?.addressLine2,
      city: _city.text.trim(),
      state: _state.text.trim(),
      postalCode: _postalCode.text.trim(),
      // A status change goes through BranchStatusDialog (with a reason).
      status: widget.existing?.status ?? BranchStatus.active,
    );

    final controller = ref.read(schoolProfileWriteControllerProvider.notifier);
    final success = _isEditing
        ? await controller.updateBranch(branch, updatedBy: widget.currentUserId)
        : await controller.createBranch(
            branch,
            createdBy: widget.currentUserId,
          );

    if (!mounted) return;
    if (success) {
      Navigator.of(context).pop(true);
    } else {
      final error = ref.read(schoolProfileWriteControllerProvider).error;
      if (_serverErrors.apply(error, _fields)) {
        setState(() {});
        _formKey.currentState?.validate();
        return;
      }
      context.showSnackBar(
        error == null
            ? 'Unable to save the branch. Please try again.'
            : userMessageFor(error),
        isError: true,
      );
    }
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _code,
      _email,
      _phone,
      _addressLine1,
      _city,
      _state,
      _postalCode,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isSaving = ref.watch(schoolProfileWriteControllerProvider).isLoading;

    return AppForm(
      formKey: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _isEditing ? 'Edit branch' : 'Add branch',
            style: context.textStyles.titleLarge,
          ),
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Branch name'),
            onChanged: (_) => _serverErrors.clear('name'),
            validator: _serverErrors.wrap(
              'name',
              (v) => Validators.required(v, fieldName: 'Branch name'),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            controller: _code,
            decoration: const InputDecoration(labelText: 'Branch code'),
            onChanged: (_) => _serverErrors.clear('code'),
            validator: _serverErrors.wrap('code', _validateCode),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            controller: _email,
            decoration: const InputDecoration(labelText: 'Email'),
            onChanged: (_) => _serverErrors.clear('email'),
            validator: _serverErrors.wrap(
              'email',
              (v) => v == null || v.trim().isEmpty ? null : Validators.email(v),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            key: const ValueKey('branch-phone'),
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone'),
            onChanged: (_) => _serverErrors.clear('phone'),
            validator: _serverErrors.wrap(
              'phone',
              (v) => Validators.phone(v, countryCode: _country),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            controller: _addressLine1,
            decoration: const InputDecoration(labelText: 'Address'),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _city,
                  decoration: const InputDecoration(labelText: 'City'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextFormField(
                  controller: _state,
                  decoration: const InputDecoration(labelText: 'State'),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            key: const ValueKey('branch-postal-code'),
            controller: _postalCode,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: _country == 'IN' ? 'PIN code' : 'Postal code',
            ),
            onChanged: (_) => _serverErrors.clear('postalCode'),
            validator: _serverErrors.wrap(
              'postalCode',
              (v) => Validators.postalCode(v, countryCode: _country),
            ),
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
