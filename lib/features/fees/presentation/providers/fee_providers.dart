import 'package:flutter/widgets.dart';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../users/presentation/providers/user_providers.dart';
import '../../data/firebase_fee_config_repository.dart';
import '../../data/firebase_fee_report_repository.dart';
import '../../data/firebase_invoice_repository.dart';
import '../../data/firebase_payment_repository.dart';
import '../../domain/fee_repositories.dart';
import '../../domain/fee_structure.dart';
import '../../domain/fee_summary.dart';
import '../../domain/invoice.dart';
import '../../domain/payment.dart';
import '../../domain/student_fee_assignment.dart';

final feeConfigRepositoryProvider = Provider<FeeConfigRepository>(
  (ref) => FirebaseFeeConfigRepository(ref.watch(firestoreProvider)),
);
final invoiceRepositoryProvider = Provider<InvoiceRepository>(
  (ref) => FirebaseInvoiceRepository(ref.watch(firestoreProvider)),
);
final paymentRepositoryProvider = Provider<PaymentRepository>(
  (ref) => FirebasePaymentRepository(ref.watch(firestoreProvider)),
);
final feeReportRepositoryProvider = Provider<FeeReportRepository>(
  (ref) => FirebaseFeeReportRepository(ref.watch(firestoreProvider)),
);

typedef FeeYearKey = ({
  String schoolId,
  String branchId,
  String academicYearId,
});
typedef FeeStudentKey = ({
  String schoolId,
  String branchId,
  String studentId,
  String academicYearId,
});
typedef FeeInvoiceKey = ({String schoolId, String branchId, String invoiceId});
typedef FeeSummaryKey = ({
  String schoolId,
  String branchId,
  String academicYearId,
  String todayKey,
});

final feeStructuresProvider = StreamProvider.autoDispose
    .family<List<FeeStructure>, FeeYearKey>((ref, key) {
      return ref
          .watch(feeConfigRepositoryProvider)
          .watchStructures(key.schoolId, key.branchId, key.academicYearId);
    });

final studentAssignmentsProvider = StreamProvider.autoDispose
    .family<List<StudentFeeAssignment>, FeeStudentKey>((ref, key) {
      return ref
          .watch(feeConfigRepositoryProvider)
          .watchStudentAssignments(
            key.schoolId,
            key.branchId,
            key.studentId,
            key.academicYearId,
          );
    });

final invoiceProvider = StreamProvider.autoDispose
    .family<Invoice?, FeeInvoiceKey>((ref, key) {
      return ref
          .watch(invoiceRepositoryProvider)
          .watchInvoice(key.schoolId, key.branchId, key.invoiceId);
    });

/// An invoice's payments, pinned to the invoice's student (see
/// [PaymentRepository.watchInvoicePayments]).
final invoicePaymentsProvider = StreamProvider.autoDispose
    .family<
      List<Payment>,
      ({String schoolId, String branchId, String invoiceId, String studentId})
    >((ref, key) {
      return ref
          .watch(paymentRepositoryProvider)
          .watchInvoicePayments(
            key.schoolId,
            key.branchId,
            key.invoiceId,
            studentId: key.studentId,
          );
    });

final invoiceWaiversProvider = StreamProvider.autoDispose
    .family<List<InvoiceWaiver>, FeeInvoiceKey>((ref, key) {
      return ref
          .watch(invoiceRepositoryProvider)
          .watchWaivers(key.schoolId, key.branchId, key.invoiceId);
    });

final feeSummaryProvider = FutureProvider.autoDispose
    .family<FeeSummary, FeeSummaryKey>((ref, key) {
      // FEE-01-DEF-05: reloads after any payment, reversal, waiver, void or
      // billing run (they bump the version), never only on Refresh.
      ref.watch(feeDataVersionProvider);
      return ref
          .watch(feeReportRepositoryProvider)
          .loadSummary(
            schoolId: key.schoolId,
            branchId: key.branchId,
            academicYearId: key.academicYearId,
            todayKey: key.todayKey,
          );
    });

/// A fresh idempotency key for one payment attempt: created when the collect
/// dialog opens and reused on every retry of that attempt, so a double-click
/// or a retried request addresses the same payment document.
String newPaymentKey() {
  final random = Random.secure();
  final bytes = List<int>.generate(12, (_) => random.nextInt(256));
  return 'pay_${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
}

/// Bumped after anything that changes invoices or payments (a payment taken,
/// reversed, a waiver, a void, a billing run). Lists that fetch once — the
/// invoices and payments pages — listen to it and reload, so they never show
/// a stale balance after you come back to them.
class FeeDataVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final feeDataVersionProvider = NotifierProvider<FeeDataVersion, int>(
  FeeDataVersion.new,
);

/// Tells the fee lists to reload (see [feeDataVersionProvider]).
void notifyFeeDataChanged(BuildContext context) {
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(feeDataVersionProvider.notifier).bump();
}
