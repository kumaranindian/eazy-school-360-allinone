import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/errors/error_mapper.dart';
import '../../../../core/extensions/context_extensions.dart';
import '../../../../core/routing/app_routes.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/validators/validators.dart';
import '../../domain/mfa.dart';
import '../providers/auth_providers.dart';
import 'mfa_code_dialog.dart';
import 'phone_otp_form.dart';
import '../../../../shared/forms/app_form.dart';

class LoginForm extends ConsumerStatefulWidget {
  const LoginForm({super.key});

  @override
  ConsumerState<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends ConsumerState<LoginForm> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _phoneMode = false;

  /// PAR-01-DEF-03: why the sign-in failed, under the password field.
  String? _signInError;

  @override
  void dispose() {
    _forgetPassword();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// On the web, autofill-hinted fields are mirrored into hidden DOM inputs
  /// that keep their value until the autofill context is finished (QA
  /// DEF-04: the password stayed readable in the page after sign-in). Clear
  /// it and finish the context once the password has been used.
  void _forgetPassword() {
    _passwordController.clear();
    TextInput.finishAutofillContext();
  }

  Future<void> _submit() async {
    setState(() => _signInError = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    await ref
        .read(signInControllerProvider.notifier)
        .signIn(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );

    final state = ref.read(signInControllerProvider);
    if (!mounted) return;
    final error = state.error;
    if (error is MfaRequiredException) {
      // A correct password on an account with two-step verification: ask for
      // the code instead of showing an error.
      // The pending sign-in no longer needs the password.
      _forgetPassword();
      await MfaCodeDialog.show(context, error.pending);
      return;
    }
    if (state.hasError) {
      // Keep the email, clear the password, say what went wrong where the
      // person is looking (a snackbar was easy to miss).
      _passwordController.clear();
      setState(() => _signInError = userMessageFor(state.error!));
      return;
    }
    _forgetPassword();
  }

  Future<void> _submitGoogle() async {
    await ref.read(googleSignInControllerProvider.notifier).signInWithGoogle();

    final state = ref.read(googleSignInControllerProvider);
    if (!mounted) return;
    if (state.hasError) {
      context.showSnackBar(userMessageFor(state.error!), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signInState = ref.watch(signInControllerProvider);
    final googleSignInState = ref.watch(googleSignInControllerProvider);
    final isSubmitting = signInState.isLoading || googleSignInState.isLoading;

    if (_phoneMode) {
      return PhoneOtpForm(onBack: () => setState(() => _phoneMode = false));
    }

    // Finishes the autofill context when the form leaves the tree, so no
    // hidden password input outlives the sign-in page.
    return AutofillGroup(
      onDisposeAction: AutofillContextAction.commit,
      child: AppForm(
        formKey: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _emailController,
              enabled: !isSubmitting,
              // PAR-01-OBS-01: autocomplete="username" / "current-password";
              // nothing is pre-filled from app state.
              autofillHints: const [AutofillHints.username],
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.email_outlined),
              ),
              validator: Validators.email,
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _passwordController,
              enabled: !isSubmitting,
              autofillHints: const [AutofillHints.password],
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'Password',
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
              validator: Validators.password,
              onChanged: (_) {
                if (_signInError != null) setState(() => _signInError = null);
              },
              onFieldSubmitted: (_) => _submit(),
            ),
            if (_signInError != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _signInError!,
                    key: const ValueKey('sign-in-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: isSubmitting
                    ? null
                    : () => context.push(AppRoutes.forgotPassword),
                child: const Text('Forgot password?'),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            FilledButton(
              onPressed: isSubmitting ? null : _submit,
              child: signInState.isLoading
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Sign in'),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: Text(
                    'or',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            OutlinedButton.icon(
              onPressed: isSubmitting ? null : _submitGoogle,
              icon: googleSignInState.isLoading
                  ? const SizedBox(
                      height: 16,
                      width: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.g_mobiledata),
              label: const Text('Sign in with Google'),
            ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              onPressed: isSubmitting
                  ? null
                  : () => setState(() => _phoneMode = true),
              icon: const Icon(Icons.phone_outlined),
              label: const Text('Sign in with phone (WhatsApp code)'),
            ),
            const SizedBox(height: AppSpacing.lg),
            Center(
              child: TextButton(
                onPressed: isSubmitting
                    ? null
                    // `go`, not `push`: on the web only `go` gives the page
                    // its own address (/register), so it survives a refresh
                    // and can be shared. Drops any stale `?from=`.
                    : () => context.go(AppRoutes.register),
                child: const Text('Register your school'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
