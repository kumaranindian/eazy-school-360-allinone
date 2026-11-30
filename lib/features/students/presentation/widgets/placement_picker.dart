import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../academic_setup/presentation/providers/academic_structure_providers.dart';

/// The academic year, class and section a student is placed in.
class PlacementChoice {
  final String? academicYearId;
  final String? classId;
  final String? sectionId;
  final String yearName;
  final String className;
  final String sectionName;
  final DateTime? yearStart;
  final DateTime? yearEnd;

  const PlacementChoice({
    this.academicYearId,
    this.classId,
    this.sectionId,
    this.yearName = '',
    this.className = '',
    this.sectionName = '',
    this.yearStart,
    this.yearEnd,
  });

  bool get isComplete =>
      academicYearId != null && classId != null && sectionId != null;

  /// "Grade 1-A".
  String get label => '$className-$sectionName';
}

/// Year → class → section dropdowns (transfer, re-admit). Only active classes
/// and sections are offered. [sectionError] is shown under the section.
class PlacementPicker extends ConsumerStatefulWidget {
  final String schoolId;
  final String branchId;
  final String? initialYearId;
  final ValueChanged<PlacementChoice> onChanged;
  final String? sectionError;

  const PlacementPicker({
    super.key,
    required this.schoolId,
    required this.branchId,
    required this.onChanged,
    this.initialYearId,
    this.sectionError,
  });

  @override
  ConsumerState<PlacementPicker> createState() => _PlacementPickerState();
}

class _PlacementPickerState extends ConsumerState<PlacementPicker> {
  late String? _yearId = widget.initialYearId;
  String? _classId;
  String? _sectionId;

  void _emit() {
    final branchKey = (schoolId: widget.schoolId, branchId: widget.branchId);
    final years = ref.read(academicYearsProvider(branchKey)).value ?? const [];
    final year = years.where((y) => y.academicYearId == _yearId).firstOrNull;
    final classes = _yearId == null
        ? const []
        : ref
                  .read(
                    classesProvider((
                      schoolId: widget.schoolId,
                      branchId: widget.branchId,
                      academicYearId: _yearId!,
                    )),
                  )
                  .value ??
              const [];
    final cls = classes.where((c) => c.classId == _classId).firstOrNull;
    final sections = _yearId == null || _classId == null
        ? const []
        : ref
                  .read(
                    sectionsProvider((
                      schoolId: widget.schoolId,
                      branchId: widget.branchId,
                      academicYearId: _yearId!,
                      classId: _classId!,
                    )),
                  )
                  .value ??
              const [];
    final section = sections
        .where((s) => s.sectionId == _sectionId)
        .firstOrNull;
    widget.onChanged(
      PlacementChoice(
        academicYearId: _yearId,
        classId: _classId,
        sectionId: _sectionId,
        yearName: year?.name ?? '',
        className: cls?.name ?? '',
        sectionName: section?.name ?? '',
        yearStart: year?.startDate,
        yearEnd: year?.endDate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final branchKey = (schoolId: widget.schoolId, branchId: widget.branchId);
    final yearsAsync = ref.watch(academicYearsProvider(branchKey));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        yearsAsync.when(
          data: (years) => DropdownButtonFormField<String>(
            key: const ValueKey('placement-year'),
            isExpanded: true,
            value: years.any((y) => y.academicYearId == _yearId)
                ? _yearId
                : null,
            decoration: const InputDecoration(labelText: 'Academic year'),
            items: [
              for (final y in years)
                DropdownMenuItem(value: y.academicYearId, child: Text(y.name)),
            ],
            onChanged: (value) {
              setState(() {
                _yearId = value;
                _classId = null;
                _sectionId = null;
              });
              _emit();
            },
          ),
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => const Text('Unable to load academic years.'),
        ),
        if (_yearId != null) ...[
          const SizedBox(height: AppSpacing.sm),
          ref
              .watch(
                classesProvider((
                  schoolId: widget.schoolId,
                  branchId: widget.branchId,
                  academicYearId: _yearId!,
                )),
              )
              .when(
                data: (all) {
                  final classes = all
                      .where((c) => c.status.wireValue == 'ACTIVE')
                      .toList();
                  return DropdownButtonFormField<String>(
                    key: const ValueKey('placement-class'),
                    isExpanded: true,
                    value: classes.any((c) => c.classId == _classId)
                        ? _classId
                        : null,
                    decoration: const InputDecoration(labelText: 'Class'),
                    items: [
                      for (final c in classes)
                        DropdownMenuItem(value: c.classId, child: Text(c.name)),
                    ],
                    onChanged: (value) {
                      setState(() {
                        _classId = value;
                        _sectionId = null;
                      });
                      _emit();
                    },
                  );
                },
                loading: () => const LinearProgressIndicator(),
                error: (_, _) => const Text('Unable to load classes.'),
              ),
        ],
        if (_yearId != null && _classId != null) ...[
          const SizedBox(height: AppSpacing.sm),
          ref
              .watch(
                sectionsProvider((
                  schoolId: widget.schoolId,
                  branchId: widget.branchId,
                  academicYearId: _yearId!,
                  classId: _classId!,
                )),
              )
              .when(
                data: (all) {
                  final sections = all
                      .where((s) => s.status.wireValue == 'ACTIVE')
                      .toList();
                  return DropdownButtonFormField<String>(
                    key: const ValueKey('placement-section'),
                    isExpanded: true,
                    value: sections.any((s) => s.sectionId == _sectionId)
                        ? _sectionId
                        : null,
                    decoration: InputDecoration(
                      labelText: 'Section',
                      errorText: widget.sectionError,
                      errorMaxLines: 3,
                    ),
                    items: [
                      for (final s in sections)
                        DropdownMenuItem(
                          value: s.sectionId,
                          child: Text(s.name),
                        ),
                    ],
                    onChanged: (value) {
                      setState(() => _sectionId = value);
                      _emit();
                    },
                  );
                },
                loading: () => const LinearProgressIndicator(),
                error: (_, _) => const Text('Unable to load sections.'),
              ),
        ],
      ],
    );
  }
}
