// ADM-01-OBS-02: a required document can be "Verified original in person"
// instead of uploaded; it shows as verified and counts as complete.
import 'package:eazy_school_360/features/admission/domain/admission_application.dart';
import 'package:eazy_school_360/features/admission/domain/admission_settings.dart';
import 'package:eazy_school_360/features/admission/presentation/providers/admission_providers.dart';
import 'package:eazy_school_360/features/admission/presentation/widgets/enquiry_application_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/admission_fakes.dart';

const _key = (schoolId: 'school-1', branchId: 'main', enquiryId: '1');

Future<FakeAdmissionRepository> _pump(
  WidgetTester tester, {
  List<AdmissionDocument> docs = const [],
}) async {
  tester.view.physicalSize = const Size(600, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = FakeAdmissionRepository()
    ..application = fakeApplication('1', status: ApplicationStatus.underReview)
    ..documents = docs;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [admissionRepositoryProvider.overrideWithValue(repo)],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DocumentsTab(
              keyData: _key,
              settings: AdmissionSettings(enabled: true, version: 1),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  testWidgets('each document offers upload or "verified in person"', (
    tester,
  ) async {
    final repo = await _pump(tester);
    expect(find.text('Upload file'), findsWidgets);
    await tester.tap(
      find.byKey(const ValueKey('doc-in-person-BIRTH_CERTIFICATE')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'Original seen at the desk',
    );
    await tester.tap(find.text('Record verification'));
    await tester.pumpAndSettle();
    expect(repo.inPersonDocuments.single, (
      type: 'BIRTH_CERTIFICATE',
      note: 'Original seen at the desk',
    ));
  });

  testWidgets(
    'an in-person verification shows as verified and counts as complete',
    (tester) async {
      final inPerson = AdmissionDocument.fromMap('d1', {
        'type': 'BIRTH_CERTIFICATE',
        'label': 'Birth certificate',
        'mode': 'IN_PERSON',
        'status': 'VERIFIED',
        'verificationNote': 'Seen',
        'revision': 1,
      });
      await _pump(tester, docs: [inPerson]);
      expect(find.text('Original verified in person'), findsOneWidget);
      expect(
        find.textContaining('1 of 2 required documents verified'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('doc-in-person-BIRTH_CERTIFICATE')),
        findsNothing,
        reason: 'already verified',
      );
      expect(
        find.byKey(const ValueKey('doc-in-person-STUDENT_PHOTO')),
        findsOneWidget,
      );
    },
  );
}
