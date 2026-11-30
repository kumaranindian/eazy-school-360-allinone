// STU-02-DEF-02: a parent with a login keeps their sign-in email unless it is
// changed through "Change sign-in email" (server-checked).
import 'package:eazy_school_360/core/constants/activation_status.dart';
import 'package:eazy_school_360/core/errors/app_failure.dart';
import 'package:eazy_school_360/features/students/domain/parent.dart';
import 'package:eazy_school_360/features/students/presentation/widgets/parent_form_dialog.dart';
import 'package:eazy_school_360/features/users/data/sign_in_email_changer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Changer extends SignInEmailChanger {
  final calls = <String>[];
  Object? error;

  @override
  Future<String> change({
    required String schoolId,
    required String branchId,
    required String kind,
    required String id,
    required String newEmail,
  }) async {
    if (error != null) throw error!;
    calls.add('$kind:$id:$newEmail');
    return newEmail.trim().toLowerCase();
  }
}

const _ravi = Parent(
  parentId: 'p1',
  schoolId: 'school-1',
  branchId: 'main',
  firstName: 'Ravi',
  lastName: 'QAParent',
  phone: '9876543210',
  email: 'ravi@example.com',
  postalCode: '600001',
  state: 'Tamil Nadu',
  status: ActivationStatus.active,
  linkedUserId: 'uid-ravi',
);

Future<_Changer> _pump(WidgetTester tester, Parent parent) async {
  tester.view.physicalSize = const Size(600, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final changer = _Changer();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [signInEmailChangerProvider.overrideWithValue(changer)],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ParentFormDialog(
              schoolId: 'school-1',
              branchId: 'main',
              currentUserId: 'admin',
              existing: parent,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return changer;
}

void main() {
  testWidgets('with a login the email is locked and explained', (tester) async {
    await _pump(tester, _ravi);
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const ValueKey('parent-email')),
        matching: find.byType(TextField),
      ),
    );
    expect(field.readOnly, isTrue);
    expect(find.text('Ravi signs in with this email.'), findsOneWidget);
    expect(find.byKey(const ValueKey('change-sign-in-email')), findsOneWidget);
  });

  testWidgets('without a login the email is an ordinary field', (tester) async {
    await _pump(
      tester,
      const Parent(
        parentId: 'p2',
        schoolId: 'school-1',
        branchId: 'main',
        firstName: 'Meena',
        lastName: 'Nair',
        phone: '9876543211',
        email: 'meena@example.com',
        status: ActivationStatus.active,
      ),
    );
    expect(find.byKey(const ValueKey('change-sign-in-email')), findsNothing);
  });

  testWidgets(
    '"Change sign-in email" goes through the server and updates the field',
    (tester) async {
      final changer = await _pump(tester, _ravi);
      await tester.tap(find.byKey(const ValueKey('change-sign-in-email')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save-sign-in-email')));
      await tester.pumpAndSettle();
      expect(find.text('Enter the new email.'), findsOneWidget);
      expect(changer.calls, isEmpty);

      await tester.enterText(
        find.byKey(const ValueKey('new-sign-in-email')),
        'Ravi.New@example.com',
      );
      await tester.tap(find.byKey(const ValueKey('save-sign-in-email')));
      await tester.pumpAndSettle();
      expect(changer.calls, ['PARENT:p1:Ravi.New@example.com']);
      expect(find.text('ravi.new@example.com'), findsOneWidget);
    },
  );

  testWidgets('a refused email is shown in the dialog', (tester) async {
    final changer = await _pump(tester, _ravi)
      ..error = const ValidationFailure(
        'Another parent of this school already uses this email.',
        keys: ['newEmail'],
      );
    await tester.tap(find.byKey(const ValueKey('change-sign-in-email')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('new-sign-in-email')),
      'other@example.com',
    );
    await tester.tap(find.byKey(const ValueKey('save-sign-in-email')));
    await tester.pumpAndSettle();
    expect(
      find.text('Another parent of this school already uses this email.'),
      findsOneWidget,
    );
    expect(changer.calls, isEmpty);
  });
}
