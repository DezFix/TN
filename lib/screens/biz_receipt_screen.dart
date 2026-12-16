import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../src/app_log.dart';
import '../src/app_model.dart';
import '../src/biz.dart';
import '../src/biz_widgets.dart';
import '../src/models.dart';
import '../src/theme.dart';
import 'biz_record_screen.dart' show warrantyEnd;

/// One-page PDF holding a single JPEG, 80 mm wide like a till receipt.
Uint8List jpegToPdf(Uint8List jpg, int width, int height) {
  const pageW = 227.0; // 80 mm in points
  final pageH = pageW * height / width;
  final out = BytesBuilder();
  final offsets = <int>[];
  void text(String s) => out.add(latin1.encode(s));
  void object(int n, void Function() body) {
    offsets.add(out.length);
    text('$n 0 obj\n');
    body();
    text('\nendobj\n');
  }

  final draw = 'q ${pageW.toStringAsFixed(2)} 0 0 ${pageH.toStringAsFixed(2)} '
      '0 0 cm /Im0 Do Q';
  text('%PDF-1.4\n');
  object(1, () => text('<< /Type /Catalog /Pages 2 0 R >>'));
  object(2, () => text('<< /Type /Pages /Kids [3 0 R] /Count 1 >>'));
  object(
      3,
      () => text('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 '
          '${pageW.toStringAsFixed(2)} ${pageH.toStringAsFixed(2)}] '
          '/Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>'));
  object(4, () {
    text('<< /Type /XObject /Subtype /Image /Width $width /Height $height '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode '
        '/Length ${jpg.length} >>\nstream\n');
    out.add(jpg);
    text('\nendstream');
  });
  object(
      5,
      () => text(
          '<< /Length ${draw.length} >>\nstream\n$draw\nendstream'));
  final xref = out.length;
  text('xref\n0 6\n0000000000 65535 f \n');
  for (final o in offsets) {
    text('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  text('trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return out.toBytes();
}

Uint8List _pngToPdf(Uint8List png) {
  final image = img.decodePng(png)!;
  return jpegToPdf(
      img.encodeJpg(image, quality: 92), image.width, image.height);
}

class BizReceiptScreen extends StatefulWidget {
  const BizReceiptScreen({
    super.key,
    required this.model,
    required this.chat,
    required this.entry,
  });

  final AppModel model;
  final Chat chat;
  final Entry entry;

  @override
  State<BizReceiptScreen> createState() => _BizReceiptScreenState();
}

class _BizReceiptScreenState extends State<BizReceiptScreen> {
  final _paper = GlobalKey();
  bool _busy = false;

  Future<void> _share({required bool pdf}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final tr = widget.model.tr;
    try {
      final box =
          _paper.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      var bytes = data!.buffer.asUint8List();
      if (pdf) bytes = await compute(_pngToPdf, bytes);
      final n = widget.entry.biz!.number;
      final name =
          'receipt-${n ?? widget.entry.ts}.${pdf ? 'pdf' : 'png'}';
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles([
        XFile(file.path, mimeType: pdf ? 'application/pdf' : 'image/png'),
      ]);
    } catch (e, st) {
      AppLog.error('biz.receipt', e, st);
      if (mounted) bizToast(context, tr('biz_share_error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.model.p;
    final tr = widget.model.tr;
    return Scaffold(
      backgroundColor: p.bgChat,
      appBar: bizBar(context, p, tr('biz_receipt_title')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: RepaintBoundary(
            key: _paper,
            child: BizReceiptPaper(
                chat: widget.chat, entry: widget.entry, tr: tr),
          ),
        ),
      ),
      bottomNavigationBar: BizFooter(
        p: p,
        child: Row(
          children: [
            Expanded(
              child: BizButton(
                  label: 'PDF',
                  p: p,
                  icon: Icons.picture_as_pdf_outlined,
                  primary: false,
                  onTap: _busy ? null : () => _share(pdf: true)),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: BizButton(
                  label: tr('biz_send_client'),
                  p: p,
                  icon: Icons.share_outlined,
                  onTap: _busy ? null : () => _share(pdf: false)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The receipt itself: always black on white, whatever the app theme.
class BizReceiptPaper extends StatelessWidget {
  const BizReceiptPaper({
    super.key,
    required this.chat,
    required this.entry,
    required this.tr,
  });

  final Chat chat;
  final Entry entry;
  final Tr tr;

  @override
  Widget build(BuildContext context) {
    const p = lightPalette;
    final r = entry.biz!;
    final header = (chat.biz?.header ?? '').trim();
    final lines = header.split('\n');
    final d = DateTime.fromMillisecondsSinceEpoch(entry.ts);
    String two(int v) => v.toString().padLeft(2, '0');
    String money(int v) => fmtMoney(v, r.currency);
    const dash = Padding(
      padding: EdgeInsets.symmetric(vertical: 9),
      child: _Dashes(),
    );
    return Container(
      width: 320,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(header.isEmpty ? chat.name : lines.first,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w700, color: p.text)),
          if (lines.length > 1)
            Text(lines.skip(1).join('\n'),
                textAlign: TextAlign.center,
                style:
                    TextStyle(fontSize: 13, height: 1.4, color: p.textSoft)),
          dash,
          if (r.number != null)
            BizRow(tr('biz_receipt_no'), '№${r.number}', p: p),
          BizRow(tr('biz_date'), '${two(d.day)}.${two(d.month)}.${d.year}',
              p: p),
          if (r.client.isNotEmpty) BizRow(tr('biz_client'), r.client, p: p),
          if (r.title.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(r.title,
                style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: p.text)),
          ],
          dash,
          for (final l in r.lines.where((l) => !l.own))
            BizRow(
                l.qty == 1
                    ? l.name
                    : '${l.name}\n${fmtQty(l.qty)} × ${money(l.price)}',
                money(l.sum),
                p: p),
          if (r.lines.any((l) => !l.own)) dash,
          Row(
            children: [
              Text(tr('biz_total'),
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: p.text)),
              const SizedBox(width: 12),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(money(r.total),
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: p.text)),
                ),
              ),
            ],
          ),
          if (r.paid != 0) BizRow(tr('biz_paid'), money(r.paid), p: p),
          if (r.debt > 0)
            BizRow(tr('biz_to_pay'), money(r.debt), p: p, bold: true),
          if (r.cancelled) BizRow(tr('biz_cancelled'), '', p: p, bold: true),
          dash,
          if (r.isOrder && r.warrantyDays > 0 && !r.cancelled)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                  r.isClosed
                      ? '${tr('biz_warranty')}: ${tr('biz_until', [warrantyEnd(r)])}'
                      : '${tr('biz_warranty')}: ${tr('biz_days', ['${r.warrantyDays}'])}',
                  style: TextStyle(fontSize: 13, color: p.text)),
            ),
          Text(tr('biz_not_fiscal'),
              style: TextStyle(fontSize: 12, height: 1.4, color: p.textSoft)),
        ],
      ),
    );
  }
}

class _Dashes extends StatelessWidget {
  const _Dashes();
  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 1, child: CustomPaint(painter: _DashPainter()));
}

class _DashPainter extends CustomPainter {
  const _DashPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF8A98A5);
    for (var x = 0.0; x < size.width; x += 7) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 4, 1), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => false;
}
