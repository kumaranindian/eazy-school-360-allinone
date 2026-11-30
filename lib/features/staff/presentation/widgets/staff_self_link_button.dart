import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../domain/staff.dart';
import '../../domain/staff_self_link.dart';
import '../providers/staff_providers.dart';

/// "This is me — link my account" / "Unlink my account" on a staff profile
/// (see [StaffSelfLink]). Asks first; the profile refreshes by itself (the
/// staff record is a live stream).
class StaffSelfLinkButton extends ConsumerWidget {
  final Staff staff;
  final SelfLinkAction action;
  final String currentUserId;

  const StaffSelfLinkButton({
    super.key,
    required this.staff,
    required this.action,
    required this.currentUserId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (action == SelfLinkAction.none) return const SizedBox.shrink();
    final isSaving = ref.watch(staffWriteControllerProvider).isLoading;
    final linking = action == SelfLinkAction.link;
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        key: ValueKey(linking ? 'staff-self-link' : 'staff-self-unlink'),
        icon: Icon(linking ? Icons.link : Icons.link_off),
        label: Text(
          linking ? 'This is me — link my account' : 'Unlink my account',
        ),
        onPressed: isSaving ? null : () => _run(context, ref, linking),
      ),
    );
  }

  Future<void> _run(BuildContext context, WidgetRef ref, bool linking) async {
    final name = staff.displayName;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(linking ? 'Is this you?' : 'Unlink your account?'),
        content: Text(
          linking
              ? 'Link your own sign-in to the staff record of $name. Your '
                    'payslips, leave and staff profile will then reach you '
                    'through the account you are using now. Only do this if '
                    '$name is you.'
              : 'Your sign-in will no longer be linked to the staff record '
                    'of $name. Your payslips for this record will stop '
                    'showing under My payslips. Your admin access does not '
                    'change.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('staff-self-link-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(linking ? 'Yes, this is me' : 'Unlink'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final success = await ref
        .read(staffWriteControllerProvider.notifier)
        .linkUser(
          staff,
          linking ? currentUserId : null,
          updatedBy: currentUserId,
        );
    if (!context.mounted) return;
    if (success) {
      context.showSnackBar(
        linking
            ? 'Linked. This staff record is now your own.'
            : 'Your account is no longer linked to this record.',
      );
    } else {
      final error = ref.read(staffWriteControllerProvider).error;
      context.showSnackBar(
        error == null
            ? 'Unable to update the account link.'
            : userMessageFor(error),
        isError: true,
      );
    }
  }
}
