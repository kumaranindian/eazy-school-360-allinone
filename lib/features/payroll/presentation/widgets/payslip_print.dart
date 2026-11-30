import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../../../../shared/branding/brand_logo.dart';
import '../../../../shared/branding/school_branding.dart';
import '../../../fees/presentation/widgets/fee_print.dart' show loadLetterhead;
import '../../../school_setup/presentation/providers/school_providers.dart';
import '../../domain/payslip_document.dart';
import 'payslip_pdf.dart';

/// Print and download entry points for a payslip. The letterhead is the
/// school's current address and contacts when they can be read, otherwise the
/// names stored on the payslip; the school logo comes from School profile and
/// the EazySchool 360 mark from the app's assets. Printing never fails because
/// of any of them.
class PayslipPrint {
  PayslipPrint._();

  /// The school's logo (when it has one and it can be read in time) and the
  /// app mark. The signed-in school is the payslip's school: a staff member
  /// reads only their own school's payslips, an administrator only their own
  /// school's runs.
  static Future<PayslipLogos> loadLogos(WidgetRef ref) async {
    final logoUrl = ref.read(schoolBrandingProvider)?.logoUrl;
    final schoolLogo = logoUrl == null
        ? null
        : await ref.read(schoolRepositoryProvider).schoolLogoBytes(logoUrl);
    Uint8List? appLogo;
    try {
      appLogo = (await rootBundle.load(
        BrandAssets.logoMark,
      )).buffer.asUint8List();
    } catch (_) {
      appLogo = null;
    }
    return PayslipLogos(schoolLogo: schoolLogo, appLogo: appLogo);
  }

  static Future<Uint8List> _bytes(
    WidgetRef ref,
    PayslipDocument d, {
    required String schoolId,
    required String branchId,
  }) async {
    final letterhead = loadLetterhead(
      ref,
      schoolId: schoolId,
      branchId: branchId,
      schoolName: d.schoolName,
      branchName: d.branchName,
    );
    final logos = loadLogos(ref);
    return PayslipPdf.build(
      d,
      letterhead: await letterhead,
      logos: await logos,
    );
  }

  static Future<void> print(
    WidgetRef ref,
    PayslipDocument d, {
    required String schoolId,
    required String branchId,
  }) async {
    final bytes = await _bytes(ref, d, schoolId: schoolId, branchId: branchId);
    await Printing.layoutPdf(
      onLayout: (_) async => bytes,
      name: d.fileName,
      format: PayslipPdf.pageFormat,
      usePrinterSettings: false,
    );
  }

  static Future<void> download(
    WidgetRef ref,
    PayslipDocument d, {
    required String schoolId,
    required String branchId,
  }) async => Printing.sharePdf(
    bytes: await _bytes(ref, d, schoolId: schoolId, branchId: branchId),
    filename: d.fileName,
  );
}
