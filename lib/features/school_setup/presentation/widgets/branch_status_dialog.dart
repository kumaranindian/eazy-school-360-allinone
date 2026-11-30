import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../shared/forms/app_form.dart';
import '../../domain/branch.dart';
import '../../domain/branch_status.dart';
import '../../domain/branch_status_rules.dart';
import '../providers/school_profile_providers.dart';
import '../providers/school_providers.dart';

/// Confirms (de)activating a branch (SET-01-DEF-03): shows what the branch
/// still holds (classes, staff, students — counted by the server) and asks
/// for a reason, which the server records with who and when. The school's
/// last active branch never gets this far: [showBranchStatusFlow] stops it.
class BranchStatusDialog extends ConsumerStatefulWidget {
  final Branch branch;
  const BranchStatusDialog({super.key, required this.branch});

  @override
  ConsumerState<BranchStatusDialog> createState() => _BranchStatusDialogState();
}

class _BranchStatusDialogState extends ConsumerState<BranchStatusDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  late final bool _deactivating = widget.branch.status == BranchStatus.active;
  late final Future<BranchImpact> _impact = _deactivating
      ? ref
            .read(schoolRepositoryProvider)
            .branchDeactivationImpact(
              widget.branch.schoolId,
              widget.branch.branchId,
            )
      : Future.value(const BranchImpact());
  String? _serverError;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    setState(() => _serverError = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final controller = ref.read(schoolProfileWriteControllerProvider.notifier);
    final ok = await controller.setBranchStatus(
      widget.branch.schoolId,
      widget.branch.branchId,
      active: !_deactivating,
      reason: _reason.text.trim(),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      final error = ref.read(schoolProfileWriteControllerProvider).error;
      setState(
        () => _serverError = error == null
            ? 'The branch could not be updated. Try again.'
            : userMessageFor(error),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final saving = ref.watch(schoolProfileWriteControllerProvider).isLoading;
    final name = widget.branch.name;
    return AppForm(
      formKey: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _deactivating ? 'Deactivate $name?' : 'Activate $name?',
            style: context.textStyles.titleLarge,
          ),
          const SizedBox(height: AppSpacing.sm),
          FutureBuilder<BranchImpact>(
            future: _impact,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(AppSpacing.sm),
                  child: LinearProgressIndicator(),
                );
              }
              if (snap.hasError) {
                return Text(
                  userMessageFor(snap.error!),
                  key: const ValueKey('branch-impact-error'),
                  style: TextStyle(color: context.colors.error),
                );
              }
              final summary = snap.data!.summary;
              return Text(
                !_deactivating
                    ? 'Staff and administrators can work in this branch again.'
                    : summary == null
                    ? 'This branch has no active classes, staff or students. '
                          'It will be hidden from branch pickers.'
                    : 'This branch still has $summary. They stay in the '
                          'branch but it is hidden from branch pickers and new '
                          'work cannot be added there.',
                key: const ValueKey('branch-impact'),
              );
            },
          ),
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            key: const ValueKey('branch-status-reason'),
            controller: _reason,
            maxLength: BranchStatusRules.maxReasonLength,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Reason',
              hintText: 'Why is this changing?',
            ),
            validator: BranchStatusRules.reasonProblem,
          ),
          if (_serverError != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                _serverError!,
                key: const ValueKey('branch-status-error'),
                style: TextStyle(color: context.colors.error),
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          FutureBuilder<BranchImpact>(
            future: _impact,
            builder: (context, snap) => Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton(
                  key: const ValueKey('branch-status-confirm'),
                  onPressed:
                      saving ||
                          snap.connectionState != ConnectionState.done ||
                          snap.hasError
                      ? null
                      : _confirm,
                  child: Text(_deactivating ? 'Deactivate' : 'Activate'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
