import 'package:flutter/material.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../domain/age_band_rules.dart';

/// STU-01-DEF-03 / ADM-01-DEF-01: the child's age is outside the class
/// range. Shows [warning] and asks for the reason to go ahead; returns the
/// reason, or null when the user goes back.
Future<String?> showAgeOverrideDialog(
  BuildContext context, {
  required String warning,
  String? initialReason,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _AgeOverrideDialog(warning: warning, initialReason: initialReason),
  );
}

class _AgeOverrideDialog extends StatefulWidget {
  final String warning;
  final String? initialReason;
  const _AgeOverrideDialog({required this.warning, this.initialReason});

  @override
  State<_AgeOverrideDialog> createState() => _AgeOverrideDialogState();
}

class _AgeOverrideDialogState extends State<_AgeOverrideDialog> {
  late final _reason = TextEditingController(text: widget.initialReason);
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _confirm() {
    final problem = AgeBandRules.overrideReasonProblem(_reason.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.of(context).pop(_reason.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('age-override-dialog'),
      title: const Text('Age outside the class range'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.warning),
          const SizedBox(height: AppSpacing.md),
          TextField(
            key: const ValueKey('age-override-reason'),
            controller: _reason,
            autofocus: true,
            maxLines: 2,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(labelText: 'Reason', errorText: _error),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Go back'),
        ),
        FilledButton(
          key: const ValueKey('age-override-confirm'),
          onPressed: _confirm,
          child: const Text('Continue with this reason'),
        ),
      ],
    );
  }
}
