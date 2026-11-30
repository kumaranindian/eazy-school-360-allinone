import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/responsive.dart';
import '../../../../core/regional/country.dart';
import '../../../../core/validators/validators.dart';
import '../../../../shared/forms/server_field_errors.dart';
import '../../domain/school.dart';
import '../providers/school_profile_providers.dart';
import 'school_logo_picker.dart';
import '../../../../shared/forms/app_form.dart';

/// Editable form for the three sections the brief asks for — Basic
/// Information, Contact, Address — laid out as two columns on
/// tablet/desktop and one on mobile. [onSaved] lets the page switch back
/// to view mode; [onCancel] discards edits without writing anything.
class SchoolProfileForm extends ConsumerStatefulWidget {
  final School school;
  final String updatedBy;
  final VoidCallback onSaved;
  final VoidCallback onCancel;

  const SchoolProfileForm({
    super.key,
    required this.school,
    required this.updatedBy,
    required this.onSaved,
    required this.onCancel,
  });

  @override
  ConsumerState<SchoolProfileForm> createState() => _SchoolProfileFormState();
}

class _SchoolProfileFormState extends ConsumerState<SchoolProfileForm> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.school.name);
  late final _shortName = TextEditingController(text: widget.school.shortName);
  late final _code = TextEditingController(text: widget.school.code);
  late final _email = TextEditingController(text: widget.school.email);
  late final _phone = TextEditingController(text: widget.school.phone);
  late final _alternatePhone = TextEditingController(
    text: widget.school.alternatePhone,
  );
  late final _website = TextEditingController(text: widget.school.website);
  late final _addressLine1 = TextEditingController(
    text: widget.school.addressLine1,
  );
  late final _addressLine2 = TextEditingController(
    text: widget.school.addressLine2,
  );
  late final _city = TextEditingController(text: widget.school.city);
  late final _state = TextEditingController(text: widget.school.state);

  /// Read-only: the country is set in Regional settings (SET-01-OBS-05).
  late final _country = TextEditingController(
    text:
        Countries.byCode(widget.school.regional.countryCode)?.name ??
        widget.school.country,
  );
  final _serverErrors = ServerFieldErrors();
  static const _fields = [
    'name',
    'email',
    'phone',
    'alternatePhone',
    'website',
    'postalCode',
    'ageCutoffDay',
  ];

  // STU-01-DEF-03: the admission age cut-off (31 March unless set).
  late int _cutoffMonth = widget.school.ageCutoffMonth ?? 3;
  late bool _parentsMessageClassTeachers =
      widget.school.parentsMessageClassTeachers;
  late int _cutoffDay = widget.school.ageCutoffDay ?? 31;
  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  String? _cutoffProblem() {
    final last = DateTime(2024, _cutoffMonth + 1, 0).day;
    return _cutoffDay > last
        ? '${_months[_cutoffMonth - 1]} has only $last days.'
        : _serverErrors['ageCutoffDay'];
  }

  String get _countryCode => widget.school.regional.countryCode;
  late final _postalCode = TextEditingController(
    text: widget.school.postalCode,
  );

  @override
  void dispose() {
    for (final c in [
      _name,
      _shortName,
      _code,
      _email,
      _phone,
      _alternatePhone,
      _website,
      _addressLine1,
      _addressLine2,
      _city,
      _state,
      _country,
      _postalCode,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final updated = widget.school.copyWith(
      name: _name.text.trim(),
      shortName: _shortName.text.trim(),
      code: _code.text.trim(),
      email: _email.text.trim(),
      phone: Validators.normalizePhone(_phone.text, countryCode: _countryCode),
      alternatePhone: Validators.normalizePhone(
        _alternatePhone.text,
        countryCode: _countryCode,
      ),
      website: _website.text.trim(),
      addressLine1: _addressLine1.text.trim(),
      addressLine2: _addressLine2.text.trim(),
      city: _city.text.trim(),
      state: _state.text.trim(),
      postalCode: _postalCode.text.trim(),
      ageCutoffMonth: _cutoffMonth,
      ageCutoffDay: _cutoffDay,
      parentsMessageClassTeachers: _parentsMessageClassTeachers,
    );

    final success = await ref
        .read(schoolProfileWriteControllerProvider.notifier)
        .updateProfile(updated, updatedBy: widget.updatedBy);

    if (!mounted) return;
    if (success) {
      context.showSnackBar('School profile updated successfully.');
      widget.onSaved();
    } else {
      final error = ref.read(schoolProfileWriteControllerProvider).error;
      if (_serverErrors.apply(error, _fields)) {
        setState(() {});
        _formKey.currentState?.validate();
        return;
      }
      context.showSnackBar(
        error == null
            ? 'Unable to update school profile. Please try again.'
            : userMessageFor(error),
        isError: true,
      );
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
    String? serverKey,
    int? maxLines,
    bool readOnly = false,
    String? helperText,
    TextInputType? keyboardType,
  }) {
    return TextFormField(
      key: serverKey == null ? null : ValueKey('profile-$serverKey'),
      controller: controller,
      readOnly: readOnly,
      keyboardType: keyboardType,
      decoration: InputDecoration(labelText: label, helperText: helperText),
      onChanged: serverKey == null
          ? null
          : (_) => _serverErrors.clear(serverKey),
      validator: serverKey == null
          ? validator
          : _serverErrors.wrap(serverKey, validator),
      maxLines: maxLines ?? 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSaving = ref.watch(schoolProfileWriteControllerProvider).isLoading;

    return ResponsiveBuilder(
      builder: (context, screenSize) {
        final columns = screenSize.isMobile ? 1 : 2;
        return AppForm(
          formKey: _formKey,
          child: IgnorePointer(
            ignoring: isSaving,
            child: Opacity(
              opacity: isSaving ? 0.6 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Basic Information',
                    style: context.textStyles.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  SchoolLogoPicker(
                    schoolId: widget.school.schoolId,
                    logoUrl: widget.school.logoUrl,
                    updatedBy: widget.updatedBy,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _ResponsiveFieldGrid(
                    columns: columns,
                    children: [
                      _field(
                        _name,
                        'School name',
                        serverKey: 'name',
                        validator: (v) =>
                            Validators.required(v, fieldName: 'School name'),
                      ),
                      _field(_shortName, 'Short name'),
                      _field(_code, 'School code'),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text('Contact', style: context.textStyles.titleMedium),
                  const SizedBox(height: AppSpacing.sm),
                  _ResponsiveFieldGrid(
                    columns: columns,
                    children: [
                      _field(
                        _email,
                        'Email',
                        serverKey: 'email',
                        keyboardType: TextInputType.emailAddress,
                        validator: Validators.email,
                      ),
                      _field(
                        _phone,
                        'Phone',
                        serverKey: 'phone',
                        keyboardType: TextInputType.phone,
                        validator: (v) =>
                            Validators.phone(v, countryCode: _countryCode),
                      ),
                      _field(
                        _alternatePhone,
                        'Alternate phone',
                        serverKey: 'alternatePhone',
                        keyboardType: TextInputType.phone,
                        validator: (v) =>
                            Validators.phone(v, countryCode: _countryCode),
                      ),
                      _field(
                        _website,
                        'Website',
                        serverKey: 'website',
                        keyboardType: TextInputType.url,
                        validator: Validators.website,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text('Address', style: context.textStyles.titleMedium),
                  const SizedBox(height: AppSpacing.sm),
                  _ResponsiveFieldGrid(
                    columns: columns,
                    children: [
                      _field(_addressLine1, 'Address line 1'),
                      _field(_addressLine2, 'Address line 2'),
                      _field(_city, 'City'),
                      _field(_state, 'State'),
                      _field(
                        _country,
                        'Country',
                        readOnly: true,
                        helperText: 'Set in Regional settings',
                      ),
                      _field(
                        _postalCode,
                        _countryCode == 'IN' ? 'PIN code' : 'Postal code',
                        serverKey: 'postalCode',
                        keyboardType: TextInputType.number,
                        validator: (v) =>
                            Validators.postalCode(v, countryCode: _countryCode),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text('Admissions', style: context.textStyles.titleSmall),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Ages for the class age ranges are counted on this day of '
                    "the academic year's start year.",
                    style: context.textStyles.bodySmall,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 110,
                        child: DropdownButtonFormField<int>(
                          key: const ValueKey('profile-ageCutoffDay'),
                          value: _cutoffDay,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Cut-off day',
                            errorMaxLines: 3,
                          ),
                          items: [
                            for (var d = 1; d <= 31; d++)
                              DropdownMenuItem(value: d, child: Text('$d')),
                          ],
                          validator: (_) => _cutoffProblem(),
                          onChanged: (v) => setState(() {
                            _cutoffDay = v ?? _cutoffDay;
                            _serverErrors.clear('ageCutoffDay');
                          }),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          key: const ValueKey('profile-ageCutoffMonth'),
                          value: _cutoffMonth,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Month'),
                          items: [
                            for (var m = 1; m <= 12; m++)
                              DropdownMenuItem(
                                value: m,
                                child: Text(_months[m - 1]),
                              ),
                          ],
                          onChanged: (v) => setState(() {
                            _cutoffMonth = v ?? _cutoffMonth;
                            _serverErrors.clear('ageCutoffDay');
                          }),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text('Messages', style: context.textStyles.titleSmall),
                  SwitchListTile(
                    key: const ValueKey('profile-parentsMessageClassTeachers'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Parents can message class teachers'),
                    subtitle: const Text(
                      'On: every class teacher accepts messages from the '
                      'parents of their class unless they switch it off in '
                      'Messages. Other teachers choose for themselves.',
                    ),
                    value: _parentsMessageClassTeachers,
                    onChanged: (v) =>
                        setState(() => _parentsMessageClassTeachers = v),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: isSaving ? null : widget.onCancel,
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      FilledButton(
                        onPressed: isSaving ? null : _save,
                        child: isSaving
                            ? const SizedBox(
                                height: 18,
                                width: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Save'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ResponsiveFieldGrid extends StatelessWidget {
  final int columns;
  final List<Widget> children;

  const _ResponsiveFieldGrid({required this.columns, required this.children});

  @override
  Widget build(BuildContext context) {
    if (columns == 1) {
      return Column(
        children: [
          for (final child in children)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: child,
            ),
        ],
      );
    }
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.md,
      children: [
        for (final child in children)
          SizedBox(width: (560 - AppSpacing.md) / 2, child: child),
      ],
    );
  }
}
