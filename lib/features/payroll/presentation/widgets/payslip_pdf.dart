import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../fees/domain/fee_letterhead.dart';
import '../../../fees/presentation/widgets/fee_pdf.dart';
import '../../domain/payroll_preview.dart';
import '../../domain/payslip_attendance.dart';
import '../../domain/payslip_document.dart';

/// The pictures on a payslip's letterhead: the school's logo (School profile)
/// on the left and the EazySchool 360 mark on the right. Either may be
/// missing; the payslip still prints (the school slot then shows the school's
/// initial, as the app does).
class PayslipLogos {
  final Uint8List? schoolLogo;
  final Uint8List? appLogo;

  const PayslipLogos({this.schoolLogo, this.appLogo});

  /// Only PNG and JPEG can be embedded in the PDF (a WebP logo, a broken
  /// download or anything else is treated as "no logo").
  static bool embeddable(Uint8List? b) {
    if (b == null || b.length < 4) return false;
    final png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;
    final jpeg = b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
    return png || jpeg;
  }
}

/// The printable payslip: A4 portrait on the school's letterhead, with the
/// school logo left, the school details centred and the EazySchool 360 mark
/// right, an "OFFICIAL" watermark behind the content, and the month's
/// attendance summary.
///
/// The built-in PDF fonts have no rupee glyph, so amounts are written
/// "INR 21,000.00" (the same text as invoices and receipts, [FeePdf.money]).
/// Everything printed comes from the stored payslip; nothing is recomputed.
abstract final class PayslipPdf {
  static final PdfPageFormat pageFormat = PdfPageFormat.a4;

  static const double _logoSize = 56;
  static const String watermark = 'OFFICIAL';

  static pw.Widget _headerLine(String text, double size, {bool bold = false}) =>
      pw.Text(
        text,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(
          fontSize: size,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      );

  static pw.ImageProvider? _image(Uint8List? bytes) {
    if (!PayslipLogos.embeddable(bytes)) return null;
    try {
      return pw.MemoryImage(bytes!);
    } catch (_) {
      return null;
    }
  }

  static pw.Widget _logoBox(pw.ImageProvider image) => pw.SizedBox(
    width: _logoSize,
    height: _logoSize,
    child: pw.Image(image, fit: pw.BoxFit.contain),
  );

  /// The school's initial when it has no (usable) logo, so the slot still
  /// stands for the school and the product mark is never shown twice.
  static pw.Widget _initialBadge(String schoolName) {
    final t = schoolName.trim();
    final initial = t.isEmpty
        ? '?'
        : String.fromCharCode(t.runes.first).toUpperCase();
    return pw.Container(
      width: _logoSize,
      height: _logoSize,
      alignment: pw.Alignment.center,
      decoration: pw.BoxDecoration(
        color: PdfColors.blue50,
        border: pw.Border.all(color: PdfColors.blue200, width: 0.6),
        borderRadius: pw.BorderRadius.circular(10),
      ),
      child: pw.Text(
        initial,
        style: pw.TextStyle(
          fontSize: 26,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.blue900,
        ),
      ),
    );
  }

  static pw.Widget _letterhead(
    FeeLetterhead l,
    PayslipDocument d,
    PayslipLogos logos,
  ) {
    final name = (l.schoolName.isEmpty ? d.schoolName : l.schoolName).trim();
    final branch = (l.branchName.isEmpty ? d.branchName : l.branchName).trim();
    final school = _image(logos.schoolLogo);
    final app = _image(logos.appLogo);
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            school == null ? _initialBadge(name) : _logoBox(school),
            pw.SizedBox(width: 10),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  _headerLine(
                    (name.isEmpty ? 'School' : name).toUpperCase(),
                    16,
                    bold: true,
                  ),
                  if (branch.isNotEmpty && branch != name)
                    _headerLine(branch, 11, bold: true),
                  for (final line in l.addressLines) _headerLine(line, 9),
                  if (l.contactLine.isNotEmpty) _headerLine(l.contactLine, 9),
                ],
              ),
            ),
            pw.SizedBox(width: 10),
            // An empty box of the same width keeps the details centred when
            // the app mark cannot be read.
            app == null
                ? pw.SizedBox(width: _logoSize, height: _logoSize)
                : _logoBox(app),
          ],
        ),
        pw.SizedBox(height: 8),
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 8),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(width: 0.7),
            color: PdfColors.grey200,
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'PAYSLIP',
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text(
                periodLabel(d.period),
                style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// "OFFICIAL" across the middle of every page, light enough to read through.
  static pw.Widget _watermark(pw.Context context) => pw.FullPage(
    ignoreMargins: true,
    child: pw.Center(
      child: pw.Transform.rotate(
        angle: 35 * math.pi / 180,
        child: pw.Text(
          watermark,
          style: pw.TextStyle(
            fontSize: 110,
            fontWeight: pw.FontWeight.bold,
            letterSpacing: 10,
            color: PdfColors.grey200,
          ),
        ),
      ),
    ),
  );

  static pw.Widget _kv(
    String k,
    String v, {
    bool bold = false,
    double size = 10,
  }) {
    final style = pw.TextStyle(
      fontSize: size,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(child: pw.Text(k, style: style)),
          pw.SizedBox(width: 8),
          pw.Text(v, style: style, textAlign: pw.TextAlign.right),
        ],
      ),
    );
  }

  static pw.Widget _section(String title, List<pw.Widget> rows) => pw.Container(
    decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5)),
    padding: const pw.EdgeInsets.all(8),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Text(
          title,
          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
        ),
        pw.Divider(thickness: 0.4),
        ...rows,
      ],
    ),
  );

  static List<pw.Widget> _rows(
    Iterable<PayslipDocLine> lines,
    String currency,
  ) {
    final out = <pw.Widget>[];
    for (final l in lines) {
      out.add(
        _kv(
          l.oneOff ? '${l.name} (one-off)' : l.name,
          FeePdf.money(l.amountMinor, currency),
        ),
      );
      if (l.reduced) {
        out.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 8, bottom: 2),
            child: pw.Text(
              'Structure amount ${FeePdf.money(l.plannedMinor, currency)}, '
              'reduced for days not paid',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ),
        );
      }
    }
    if (out.isEmpty) {
      out.add(pw.Text('None', style: const pw.TextStyle(fontSize: 10)));
    }
    return out;
  }

  /// Status | Days | Paid | Not paid, then the stored totals. When an older
  /// payslip's counts do not add up to its totals, only the days per status
  /// are shown (never a paid / not paid figure that disagrees with the pay).
  static pw.Widget _attendance(PayslipAttendance a) {
    const cell = pw.TextStyle(fontSize: 9);
    final bold = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    final split = a.reconciles;
    pw.Widget c(
      String t, {
      pw.TextStyle style = cell,
      pw.TextAlign align = pw.TextAlign.right,
    }) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 3),
      child: pw.Text(t, style: style, textAlign: align),
    );
    pw.Widget status(String code, String label, {pw.TextStyle? style}) =>
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 3),
          child: pw.Row(
            children: [
              pw.SizedBox(width: 20, child: pw.Text(code, style: bold)),
              pw.Expanded(child: pw.Text(label, style: style ?? cell)),
            ],
          ),
        );
    final line = pw.BorderSide(width: 0.4, color: PdfColors.grey600);
    return _section('Attendance', [
      pw.Table(
        columnWidths: {
          0: const pw.FlexColumnWidth(4),
          1: const pw.FlexColumnWidth(1.2),
          if (split) 2: const pw.FlexColumnWidth(1.2),
          if (split) 3: const pw.FlexColumnWidth(1.4),
        },
        children: [
          pw.TableRow(
            decoration: pw.BoxDecoration(border: pw.Border(bottom: line)),
            children: [
              c('Status', style: bold, align: pw.TextAlign.left),
              c('Days', style: bold),
              if (split) c('Paid', style: bold),
              if (split) c('Not paid', style: bold),
            ],
          ),
          for (final r in a.rows)
            pw.TableRow(
              children: [
                status(r.code, r.label),
                c(daysText(r.days)),
                if (split) c(daysText(r.paid)),
                if (split) c(daysText(r.notPaid)),
              ],
            ),
          pw.TableRow(
            decoration: pw.BoxDecoration(border: pw.Border(top: line)),
            children: [
              c(a.totalLabel, style: bold, align: pw.TextAlign.left),
              c('${a.totalDays}', style: bold),
              if (split) c(daysText(a.paidDays), style: bold),
              if (split) c(daysText(a.unpaidDays), style: bold),
            ],
          ),
        ],
      ),
    ]);
  }

  static Future<Uint8List> build(
    PayslipDocument d, {
    FeeLetterhead letterhead = const FeeLetterhead(),
    PayslipLogos logos = const PayslipLogos(),
  }) {
    final c = d.currency;
    final attendance = d.attendance;
    final doc = pw.Document(
      title: 'Payslip ${d.period} ${d.staffName}',
      author: d.schoolName,
    );
    doc.addPage(
      pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: pageFormat,
          margin: const pw.EdgeInsets.all(36),
          buildBackground: _watermark,
        ),
        build: (context) => [
          _letterhead(letterhead, d, logos),
          pw.SizedBox(height: 12),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      d.staffName,
                      style: pw.TextStyle(
                        fontSize: 13,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    if (d.employeeCode.isNotEmpty)
                      pw.Text(
                        'Employee code ${d.employeeCode}',
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                  ],
                ),
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    d.paidDaysLabel,
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                  if (d.unpaidDays > 0)
                    pw.Text(
                      'Not paid: ${daysText(d.unpaidDays)} days',
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                ],
              ),
            ],
          ),
          if (!attendance.isEmpty) ...[
            pw.SizedBox(height: 12),
            _attendance(attendance),
          ],
          pw.SizedBox(height: 8),
          _section('Earnings', _rows(d.earnings, c)),
          pw.SizedBox(height: 8),
          _section('Deductions', _rows(d.deductions, c)),
          pw.SizedBox(height: 8),
          pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border.all(width: 0.8),
              color: PdfColors.grey100,
            ),
            padding: const pw.EdgeInsets.all(8),
            child: pw.Column(
              children: [
                _kv('Total earnings', FeePdf.money(d.grossMinor, c)),
                _kv('Total deductions', FeePdf.money(d.deductionsMinor, c)),
                pw.Divider(thickness: 0.5),
                _kv(
                  'NET PAY',
                  FeePdf.money(d.netMinor, c),
                  bold: true,
                  size: 12,
                ),
              ],
            ),
          ),
          if (d.unrecoveredDeductionMinor > 0)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 6),
              child: pw.Text(
                '${FeePdf.money(d.unrecoveredDeductionMinor, c)} of deductions could not be taken from this month\'s pay.',
                style: const pw.TextStyle(fontSize: 9),
              ),
            ),
          pw.SizedBox(height: 10),
          if (d.paidDate != null)
            pw.Text(
              'Paid on ${d.paidDate}${d.paymentModeLabel == null ? '' : ' by ${d.paymentModeLabel}'}.',
              style: const pw.TextStyle(fontSize: 10),
            ),
          pw.SizedBox(height: 18),
          pw.Container(
            padding: const pw.EdgeInsets.only(top: 6),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(width: 0.4, color: PdfColors.grey500),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'This is a computer-generated payslip.',
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PdfColors.grey700,
                  ),
                ),
                pw.Text(
                  'Powered by EazySchool 360',
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return doc.save();
  }
}
