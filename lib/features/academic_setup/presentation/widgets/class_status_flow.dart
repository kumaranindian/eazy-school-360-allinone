import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/error_mapper.dart';
import '../../domain/class_status_rules.dart';
import '../providers/academic_structure_providers.dart';

/// The outcome of asking to deactivate a class or section.
sealed class DeactivationCheck {
  const DeactivationCheck();
}

/// Go ahead (the user confirmed).
final class DeactivationConfirmed extends DeactivationCheck {
  const DeactivationConfirmed();
}

/// The user cancelled the confirmation.
final class DeactivationCancelled extends DeactivationCheck {
  const DeactivationCancelled();
}

/// Refused: show [message] under the Status field ("Grade 1 has 3 active
/// students. Move them to another class first. Also linked: ...").
final class DeactivationBlocked extends DeactivationCheck {
  final String message;
  const DeactivationBlocked(this.message);
}

/// SET-01-DEF-07: before a class or section is deactivated, asks the server
/// what it still holds. With active students it is refused; otherwise the
/// user confirms, seeing any linked timetables, fee structures and exams.
Future<DeactivationCheck> checkClassDeactivation(
  BuildContext context,
  WidgetRef ref, {
  required ClassRef target,
  required String label,
}) async {
  final ClassImpact impact;
  try {
    impact = await ref
        .read(academicStructureRepositoryProvider)
        .classDeactivationImpact(target);
  } catch (e) {
    return DeactivationBlocked(userMessageFor(e));
  }
  if (!context.mounted) return const DeactivationCancelled();
  final links = impact.linksText;
  final sure = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Deactivate $label?'),
      content: Text(
        '$label has no active students. Once inactive it is hidden from '
        'class pickers for new admissions, timetables and fees.'
        '${links == null ? '' : '\n\n$links'}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm-deactivate-class'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Deactivate'),
        ),
      ],
    ),
  );
  return sure == true
      ? const DeactivationConfirmed()
      : const DeactivationCancelled();
}
