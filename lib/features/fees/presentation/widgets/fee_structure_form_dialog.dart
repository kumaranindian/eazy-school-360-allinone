import '../../../../core/theme/brand_theme.dart';
import '../../../../core/regional/school_time.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/activation_status.dart';
import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../academic_setup/presentation/providers/academic_structure_providers.dart';
import '../../domain/fee_dates.dart';
import '../../domain/fee_enums.dart';
import '../../domain/fee_extras.dart';
import '../../domain/fee_structure.dart';
import '../../domain/money.dart';
import '../providers/fee_providers.dart';
import 'fee_scope.dart';
import '../../../../shared/forms/app_form.dart';
import '../../../../shared/dates/school_date_picker.dart';

/// Opens the fee form: a full-screen page on a phone, a wide two-pane dialog
/// (step list on the left, form on the right) on tablet and desktop.
Future<bool?> showFeeStructureForm(
  BuildContext context, {
  required FeeContext fee,
  FeeStructure? existing,
}) {
  final phone = MediaQuery.sizeOf(context).width < 600;
  final form = FeeStructureFormDialog(fee: fee, existing: existing);
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => phone
        ? Dialog.fullscreen(child: form)
        : Dialog(
            insetPadding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: form,
            ),
          ),
  );
}

/// Create or edit a fee structure. The code (with the academic year) is the
/// document id, so it is chosen once. Changes apply to invoices generated
/// from now on; issued invoices keep their own snapshot — the dialog says so.
class FeeStructureFormDialog extends ConsumerStatefulWidget {
  final FeeContext fee;
  final FeeStructure? existing;

  const FeeStructureFormDialog({super.key, required this.fee, this.existing});

  @override
  ConsumerState<FeeStructureFormDialog> createState() =>
      _FeeStructureFormDialogState();
}

class _FeeStructureFormDialogState
    extends ConsumerState<FeeStructureFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _code = TextEditingController(text: widget.existing?.code);
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _amount = TextEditingController(
    text: widget.existing == null
        ? ''
        : Money.plain(
            widget.existing!.amountMinor,
            currency: widget.fee.currency,
          ),
  );
  late final _customCategory = TextEditingController(
    text: widget.existing?.customCategoryLabel,
  );
  late final _dueDays = TextEditingController(
    text: '${widget.existing?.dueOffsetDays ?? 15}',
  );
  late final _description = TextEditingController(
    text: widget.existing?.description,
  );
  late final _instructions = TextEditingController(
    text: widget.existing?.paymentInstructions,
  );
  late FeeCategory _category = widget.existing?.category ?? FeeCategory.tuition;
  late FeeFrequency _frequency =
      widget.existing?.frequency ?? FeeFrequency.monthly;
  late String? _classId = widget.existing?.classId;
  late String? _sectionId = widget.existing?.sectionId;
  late bool _optional = widget.existing?.isOptional ?? false;
  late bool _active = widget.existing?.isActive ?? true;
  // FEE-01-OBS-01: late fee.
  late bool _lateOn = widget.existing?.lateFee != null;
  late String _lateKind = widget.existing?.lateFee?.kind ?? 'FLAT';
  late final _lateAmount = TextEditingController(
    text: widget.existing?.lateFee == null
        ? ''
        : Money.plain(
            widget.existing!.lateFee!.amountMinor,
            currency: widget.fee.currency,
          ),
  );
  late final _lateGrace = TextEditingController(
    text: '${widget.existing?.lateFee?.graceDays ?? 0}',
  );
  late final _lateMax = TextEditingController(
    text: widget.existing?.lateFee?.maxMinor == null
        ? ''
        : Money.plain(
            widget.existing!.lateFee!.maxMinor!,
            currency: widget.fee.currency,
          ),
  );
  late String? _from = widget.existing?.effectiveFromKey;
  late String? _to = widget.existing?.effectiveToKey;
  bool _busy = false;
  int _step = 0;
  final _stepKeys = [GlobalKey(), GlobalKey(), GlobalKey()];

  bool get _editing => widget.existing != null;

  Future<void> _pickDate(bool from) async {
    final now = SchoolTime.wallNow();
    final picked = await showSchoolDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 3),
    );
    if (picked != null) {
      setState(
        () => from
            ? _from = FeeDates.todayKey(picked)
            : _to = FeeDates.todayKey(picked),
      );
    }
  }

  int? _minor(TextEditingController c) =>
      Money.parseMinor(c.text, currency: widget.fee.currency);

  LateFeeRule _lateRule() => LateFeeRule(
    kind: _lateKind,
    amountMinor: _minor(_lateAmount) ?? 0,
    graceDays: int.tryParse(_lateGrace.text.trim()) ?? 0,
    maxMinor: _lateMax.text.trim().isEmpty ? null : _minor(_lateMax),
  );

  Future<void> _submit() async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    final fee = widget.fee;
    final structure = FeeStructure(
      structureId:
          widget.existing?.structureId ??
          FeeStructure.idFor(fee.year.academicYearId, _code.text),
      schoolId: fee.schoolId,
      branchId: fee.branchId,
      academicYearId: fee.year.academicYearId,
      code: widget.existing?.code ?? _code.text.trim(),
      name: _name.text.trim(),
      category: _category,
      customCategoryLabel: _customCategory.text.trim().isEmpty
          ? null
          : _customCategory.text.trim(),
      frequency: _frequency,
      amountMinor: Money.parseMinor(_amount.text, currency: fee.currency)!,
      classId: _classId,
      sectionId: _classId == null ? null : _sectionId,
      isOptional: _optional,
      effectiveFromKey: _from,
      effectiveToKey: _to,
      dueOffsetDays: int.tryParse(_dueDays.text.trim()) ?? 15,
      description: _description.text.trim().isEmpty
          ? null
          : _description.text.trim(),
      paymentInstructions: _instructions.text.trim().isEmpty
          ? null
          : _instructions.text.trim(),
      lateFee: _lateOn ? _lateRule() : null,
      status: _active ? ActivationStatus.active : ActivationStatus.inactive,
    );
    setState(() => _busy = true);
    try {
      final repo = ref.read(feeConfigRepositoryProvider);
      _editing
          ? await repo.updateStructure(structure, actorId: fee.userId)
          : await repo.createStructure(structure, actorId: fee.userId);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        context.showSnackBar(userMessageFor(error), isError: true);
      }
    }
  }

  @override
  void dispose() {
    for (final c in [
      _code,
      _name,
      _amount,
      _customCategory,
      _dueDays,
      _description,
      _instructions,
      _lateAmount,
      _lateGrace,
      _lateMax,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _field(Widget a, [Widget? b]) {
    if (b == null) return a;
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth >= 480
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: a),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: b),
              ],
            )
          : Column(
              children: [
                a,
                const SizedBox(height: AppSpacing.sm),
                b,
              ],
            ),
    );
  }

  Widget _section(
    int index,
    String title, {
    String? subtitle,
    required List<Widget> children,
  }) {
    final theme = Theme.of(context);
    return Column(
      key: _stepKeys[index],
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        if (subtitle != null)
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        const SizedBox(height: AppSpacing.sm + 4),
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.sm),
          children[i],
        ],
      ],
    );
  }

  void _goTo(int i) {
    setState(() => _step = i);
    final ctx = _stepKeys[i].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 250),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fee = widget.fee;
    final theme = Theme.of(context);
    final classes = (ref.watch(classesProvider(fee.yearKey)).value ?? const [])
        .where((c) => c.status.wireValue == 'ACTIVE')
        .toList();
    final sections = _classId == null
        ? const []
        : (ref
                      .watch(
                        sectionsProvider((
                          schoolId: fee.schoolId,
                          branchId: fee.branchId,
                          academicYearId: fee.year.academicYearId,
                          classId: _classId!,
                        )),
                      )
                      .value ??
                  const [])
              .where((s) => s.status.wireValue == 'ACTIVE')
              .toList();

    final details = _section(
      0,
      'Fee details',
      subtitle: _editing
          ? 'Changes apply to invoices generated from now on. Invoices already issued keep the amounts they were billed with.'
          : 'Create a new fee head for the selected academic year.',
      children: [
        _field(
          TextFormField(
            controller: _code,
            enabled: !_editing && !_busy,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: 'Fee code',
              hintText: 'e.g. TUITION-5',
              helperText: _editing
                  ? 'The code cannot be changed.'
                  : 'Unique for the academic year',
            ),
            validator: (v) =>
                FeeStructure.codePattern.hasMatch((v ?? '').trim())
                ? null
                : '2-20 letters, digits, "-" or "_".',
          ),
          TextFormField(
            controller: _name,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Fee name',
              hintText: 'e.g. Tuition Fee',
            ),
            validator: (v) =>
                (v ?? '').trim().length < 2 ? 'Enter a fee name.' : null,
          ),
        ),
        _field(
          DropdownButtonFormField<FeeCategory>(
            isExpanded: true,
            value: _category,
            decoration: const InputDecoration(
              labelText: 'Category',
              prefixIcon: Icon(Icons.school_outlined),
            ),
            items: [
              for (final c in FeeCategory.values)
                DropdownMenuItem(value: c, child: Text(c.displayName)),
            ],
            onChanged: _busy
                ? null
                : (v) => setState(() => _category = v ?? _category),
          ),
          DropdownButtonFormField<FeeFrequency>(
            isExpanded: true,
            value: _frequency,
            decoration: const InputDecoration(
              labelText: 'Billed',
              prefixIcon: Icon(Icons.event_repeat_outlined),
            ),
            items: [
              for (final f in FeeFrequency.values)
                DropdownMenuItem(value: f, child: Text(f.displayName)),
            ],
            onChanged: _busy
                ? null
                : (v) => setState(() => _frequency = v ?? _frequency),
          ),
        ),
        if (_category == FeeCategory.other)
          TextFormField(
            controller: _customCategory,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Category name'),
            validator: (v) =>
                (v ?? '').trim().isEmpty ? 'Name the category.' : null,
          ),
        TextFormField(
          controller: _amount,
          enabled: !_busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Amount (${fee.currency})',
            hintText: 'e.g. 2,500',
            helperText: 'Per billing period.',
            prefixIcon: const Icon(Icons.currency_rupee),
          ),
          validator: (v) {
            final minor = Money.parseMinor(v ?? '', currency: fee.currency);
            if (minor == null) {
              return Money.invalidAmountMessage(fee.currency);
            }
            if (minor <= 0) return 'The amount must be greater than zero.';
            if (minor > FeeStructure.maxAmountMinor) {
              return 'The amount is too large.';
            }
            return null;
          },
        ),
      ],
    );

    final dateStyle = theme.textTheme.bodyLarge;
    Widget dateBox(String label, String? key, bool from) => InkWell(
      onTap: _busy ? null : () => _pickDate(from),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event_outlined),
        ),
        child: Text(
          key == null ? 'Any' : FeeDates.display(key),
          style: dateStyle,
        ),
      ),
    );

    final applicability = _section(
      1,
      'Applicability',
      children: [
        _field(
          DropdownButtonFormField<String?>(
            isExpanded: true,
            value: classes.any((c) => c.classId == _classId) ? _classId : null,
            decoration: const InputDecoration(
              labelText: 'Class',
              prefixIcon: Icon(Icons.groups_outlined),
            ),
            items: [
              const DropdownMenuItem(value: null, child: Text('All classes')),
              for (final c in classes)
                DropdownMenuItem(value: c.classId, child: Text(c.name)),
            ],
            onChanged: _busy
                ? null
                : (v) => setState(() {
                    _classId = v;
                    _sectionId = null;
                  }),
          ),
          _classId == null
              ? null
              : DropdownButtonFormField<String?>(
                  isExpanded: true,
                  value: sections.any((s) => s.sectionId == _sectionId)
                      ? _sectionId
                      : null,
                  decoration: const InputDecoration(labelText: 'Section'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All sections'),
                    ),
                    for (final s in sections)
                      DropdownMenuItem(value: s.sectionId, child: Text(s.name)),
                  ],
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _sectionId = v),
                ),
        ),
        _field(
          dateBox('Effective from', _from, true),
          dateBox('Effective to', _to, false),
        ),
        if (_from != null || _to != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _from = _to = null),
              child: const Text('Clear dates'),
            ),
          ),
        if (_from != null && _to != null && _from!.compareTo(_to!) > 0)
          Text(
            'The start date is after the end date.',
            style: TextStyle(color: context.colors.error),
          ),
        TextFormField(
          controller: _dueDays,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Days until due after issue',
            prefixIcon: Icon(Icons.event_available_outlined),
          ),
          validator: (v) {
            final n = int.tryParse((v ?? '').trim());
            return n == null || n < 0 || n > 365
                ? 'Enter a number from 0 to 365.'
                : null;
          },
        ),
        SwitchListTile(
          key: const ValueKey('late-fee-on'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Late fee'),
          subtitle: const Text(
            'Added as a separate line once the invoice is overdue; it can be '
            'waived like any other amount.',
          ),
          value: _lateOn,
          onChanged: _busy ? null : (v) => setState(() => _lateOn = v),
        ),
        if (_lateOn) ...[
          DropdownButtonFormField<String>(
            key: const ValueKey('late-fee-kind'),
            value: _lateKind,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Charged'),
            items: const [
              DropdownMenuItem(value: 'FLAT', child: Text('Once (flat)')),
              DropdownMenuItem(value: 'PER_DAY', child: Text('Per day late')),
            ],
            onChanged: _busy
                ? null
                : (v) => setState(() => _lateKind = v ?? _lateKind),
          ),
          TextFormField(
            key: const ValueKey('late-fee-amount'),
            controller: _lateAmount,
            enabled: !_busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _lateKind == 'FLAT'
                  ? 'Late fee (${widget.fee.currency})'
                  : 'Late fee per day (${widget.fee.currency})',
            ),
            validator: (_) {
              final p = LateFeeRule.problem(
                kind: _lateKind,
                amountMinor: _minor(_lateAmount),
                graceDays: 0,
              );
              return p;
            },
          ),
          TextFormField(
            key: const ValueKey('late-fee-grace'),
            controller: _lateGrace,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Grace period (days after the due date)',
            ),
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return n == null || n < 0 || n > 365
                  ? 'Grace period: 0 to 365 days.'
                  : null;
            },
          ),
          TextFormField(
            key: const ValueKey('late-fee-max'),
            controller: _lateMax,
            enabled: !_busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Maximum late fee (optional, ${widget.fee.currency})',
            ),
            validator: (v) {
              if ((v ?? '').trim().isEmpty) return null;
              final max = _minor(_lateMax);
              if (max == null) {
                return Money.invalidAmountMessage(widget.fee.currency);
              }
              // Amount problems show under the amount field, not here.
              return LateFeeRule.problem(
                kind: _lateKind,
                amountMinor: _minor(_lateAmount) ?? 1,
                graceDays: 0,
                maxMinor: max,
              );
            },
          ),
        ],
      ],
    );

    final additional = _section(
      2,
      'Additional information',
      children: [
        _field(
          TextFormField(
            controller: _description,
            enabled: !_busy,
            maxLines: 3,
            // The rules accept up to 500 characters; the counter shows that.
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Description (shown on invoices)',
              hintText: 'e.g. Monthly tuition fee',
              alignLabelWithHint: true,
            ),
          ),
          TextFormField(
            controller: _instructions,
            enabled: !_busy,
            maxLines: 3,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Payment instructions (optional)',
              hintText: 'e.g. Pay online or at the school office',
              alignLabelWithHint: true,
            ),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Optional fee'),
          subtitle: const Text(
            'Not assigned in bulk unless chosen (e.g. transport).',
          ),
          value: _optional,
          onChanged: _busy ? null : (v) => setState(() => _optional = v),
        ),
        if (_editing)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Active'),
            subtitle: const Text('Inactive fees are not billed.'),
            value: _active,
            onChanged: _busy ? null : (v) => setState(() => _active = v),
          ),
      ],
    );

    final footer = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          const SizedBox(width: AppSpacing.sm),
          FilledButton.icon(
            onPressed: _busy ? null : _submit,
            icon: _busy
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            label: const Text('Save fee'),
          ),
        ],
      ),
    );

    final steps = [
      ('Fee details', 'Basic information'),
      ('Applicability', 'Classes & duration'),
      ('Additional info', 'Description & instructions'),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = MediaQuery.sizeOf(context).width >= 720;
        final scroll = SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              details,
              const SizedBox(height: AppSpacing.lg),
              applicability,
              const SizedBox(height: AppSpacing.lg),
              additional,
            ],
          ),
        );
        return AppForm(
          formKey: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).pop(false),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    Text(
                      _editing ? 'Edit fee' : 'Add fee',
                      style: theme.textTheme.titleLarge,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: wide
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 640),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: 240,
                              child: ListView(
                                padding: const EdgeInsets.all(12),
                                children: [
                                  for (var i = 0; i < steps.length; i++)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _StepTile(
                                        number: i + 1,
                                        title: steps[i].$1,
                                        subtitle: steps[i].$2,
                                        selected: _step == i,
                                        onTap: () => _goTo(i),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const VerticalDivider(width: 1),
                            Expanded(child: scroll),
                          ],
                        ),
                      )
                    : scroll,
              ),
              const Divider(height: 1),
              footer,
            ],
          ),
        );
      },
    );
  }
}

class _StepTile extends StatelessWidget {
  final int number;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _StepTile({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? Colors.white : theme.colorScheme.onSurface;
    return Material(
      color: selected
          ? context.brandTone(AppColors.primary)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: selected
                    ? context.brandTone(AppColors.primaryLight)
                    : theme.colorScheme.outlineVariant,
                child: Text(
                  '$number',
                  style: TextStyle(
                    color: selected
                        ? Colors.white
                        : theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: fg.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
