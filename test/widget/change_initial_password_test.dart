// PAR-01-DEF-02 / STF-01-DEF-05: the new password follows the registration
// rule, cannot be the temporary one, and the server's refusal shows under the
// field it names.
import 'package:eazy_school_360/core/errors/app_failure.dart';
import 'package:eazy_school_360/features/authentication/presentation/pages/change_initial_password_page.dart';
import 'package:eazy_school_360/features/authentication/presentation/providers/auth_providers.dart';
import 'package:eazy_school_360/features/authentication/presentation/providers/initial_password_providers.dart';
import 'package:eazy_school_360/features/authentication/domain/app_user.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

Future<List<(String, String)>> _pump(
  WidgetTester tester, {
  Object? serverError,
}) async {
  tester.view.physicalSize = const Size(600, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final calls = <(String, String)>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            signedInAs: const AppUser(uid: 'u1', email: 'p@x.com'),
          ),
        ),
        changeInitialPasswordProvider.overrideWithValue(({
          required currentPassword,
          required newPassword,
        }) async {
          if (serverError != null) throw serverError;
          calls.add((currentPassword, newPassword));
        }),
      ],
      child: const MaterialApp(home: ChangeInitialPasswordPage()),
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}

Future<void> _fill(WidgetTester tester, String temp, String next) async {
  await tester.enterText(
    find.byKey(const ValueKey('temporary-password')),
    temp,
  );
  await tester.enterText(find.byKey(const ValueKey('new-password')), next);
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Confirm password'),
    next,
  );
  await tester.tap(find.text('Save password'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the temporary password cannot be chosen again', (tester) async {
    final calls = await _pump(tester);
    await _fill(tester, 'Temp2026x', 'Temp2026x');
    expect(
      find.text('Choose a password different from the temporary one.'),
      findsOneWidget,
    );
    expect(calls, isEmpty);
  });

  testWidgets('the registration strength rule applies', (tester) async {
    final calls = await _pump(tester);
    await _fill(tester, 'Temp2026x', 'password');
    expect(
      find.text('Include at least one letter and one number.'),
      findsOneWidget,
    );
    expect(calls, isEmpty);
  });

  testWidgets('a good password sends both to the server', (tester) async {
    final calls = await _pump(tester);
    await _fill(tester, 'Temp2026x', 'Mine2026x');
    expect(calls, [('Temp2026x', 'Mine2026x')]);
  });

  testWidgets('a wrong temporary password is shown under its field', (
    tester,
  ) async {
    await _pump(
      tester,
      serverError: const ValidationFailure(
        'The temporary password is not correct.',
        keys: ['currentPassword'],
      ),
    );
    await _fill(tester, 'Wrong2026x', 'Mine2026x');
    expect(find.text('The temporary password is not correct.'), findsOneWidget);
  });
}
