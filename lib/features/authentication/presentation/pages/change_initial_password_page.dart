import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../../core/validators/validators.dart';
import '../../../../core/errors/error_mapper.dart';
import '../../../../core/routing/app_routes.dart';
import '../../../../core/tenant/tenant_context_provider.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../domain/login_method.dart';
import '../providers/auth_providers.dart';
import '../providers/initial_password_providers.dart';
import '../sign_out.dart';
import '../widgets/auth_scaffold.dart';
import '../../../../shared/forms/app_form.dart';

/// Shown on first sign-in after an administrator set (or derived) the
/// password. The person picks their own; the old one stops working.
class ChangeInitialPasswordPage extends ConsumerStatefulWidget {
  const ChangeInitialPasswordPage({super.key});

  @override
  ConsumerState<ChangeInitialPasswordPage> createState() =>
      _ChangeInitialPasswordPageState();
}

class _ChangeInitialPasswordPageState
    extends ConsumerState<ChangeInitialPasswordPage> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _show = false;
  bool _saving = false;
  String? _error;

  /// Server refusals shown under their field.
  String? _currentError;
  String? _newError;

  @override
  void initState() {
    super.initState();
    _skipIfNotPasswordSignIn();
  }

  /// A Google or phone-code session never used the password, so there is
  /// nothing to change here.
  Future<void> _skipIfNotPasswordSignIn() async {
    final method = await ref.read(authRepositoryProvider).currentSignInMethod();
    if (!mounted || method == null || method == LoginMethod.password) return;
    ref.read(initialPasswordGateDismissedProvider.notifier).dismiss();
    if (mounted) context.go(AppRoutes.dashboard);
  }

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  /// The registration rule, and never the temporary password again
  /// (PAR-01-DEF-02 / STF-01-DEF-05; the server checks both too).
  String? _policy(String? v) {
    if (_newError != null) return _newError;
    final value = v ?? '';
    if (value.isNotEmpty && value == _current.text) {
      return 'Choose a password different from the temporary one.';
    }
    return Validators.newPasswordProblem(value);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final email = ref.read(tenantContextProvider).value?.user.email;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(changeInitialPasswordProvider)(
        currentPassword: _current.text,
        newPassword: _password.text,
      );
      // The server ends every session when the password changes: sign in again
      // with the new one, then reload the profile (the flag is now cleared).
      if (email != null) {
        await ref
            .read(authRepositoryProvider)
            .signInWithEmailAndPassword(email: email, password: _password.text);
      }
      ref.invalidate(tenantContextProvider);
    } catch (e) {
      if (!mounted) return;
      if (e is ValidationFailure && e.keys.contains('currentPassword')) {
        setState(() => _currentError = e.message);
        _formKey.currentState?.validate();
      } else if (e is ValidationFailure && e.keys.contains('newPassword')) {
        setState(() => _newError = e.message);
        _formKey.currentState?.validate();
      } else {
        setState(() => _error = userMessageFor(e));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AuthScaffold(
      title: 'Choose your own password',
      subtitle:
          'Your administrator set a temporary password. Pick a new one to '
          'continue — the temporary one will stop working.',
      child: AppForm(
        formKey: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const ValueKey('temporary-password'),
              controller: _current,
              obscureText: !_show,
              enabled: !_saving,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(
                labelText: 'Temporary password',
              ),
              onChanged: (_) {
                if (_currentError != null) setState(() => _currentError = null);
              },
              validator: (v) =>
                  _currentError ??
                  ((v ?? '').isEmpty ? 'Enter the temporary password.' : null),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              key: const ValueKey('new-password'),
              controller: _password,
              onChanged: (_) {
                if (_newError != null) setState(() => _newError = null);
              },
              obscureText: !_show,
              enabled: !_saving,
              autofillHints: const [AutofillHints.newPassword],
              decoration: InputDecoration(
                labelText: 'New password',
                suffixIcon: IconButton(
                  tooltip: _show ? 'Hide password' : 'Show password',
                  icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _show = !_show),
                ),
              ),
              validator: _policy,
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _confirm,
              obscureText: !_show,
              enabled: !_saving,
              decoration: const InputDecoration(labelText: 'Confirm password'),
              validator: (v) =>
                  v == _password.text ? null : 'Passwords do not match.',
              onFieldSubmitted: (_) => _submit(),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.md),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: _saving
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save password'),
            ),
            TextButton(
              onPressed: _saving ? null : () => signOutWithCleanup(ref),
              child: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
  }
}
