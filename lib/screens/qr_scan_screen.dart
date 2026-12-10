import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/kamer_design.dart';

/// Scanne le QR code de la clé hors ligne (caméra ou image de la galerie).
/// Fonctionne sans internet. Renvoie le texte lu avec Navigator.pop.
class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key});

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _done = false;
  bool _busy = false;
  String? _message;

  void _finish(String? value) {
    if (_done || value == null || value.trim().isEmpty) return;
    _done = true;
    Navigator.of(context).pop(value.trim());
  }

  void _onDetect(BarcodeCapture capture) {
    for (final b in capture.barcodes) {
      final v = b.rawValue;
      if (v != null && v.trim().isNotEmpty) {
        _finish(v);
        return;
      }
    }
  }

  Future<void> _pickImage() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      final capture = await _controller.analyzeImage(file.path);
      String? value;
      if (capture != null) {
        for (final b in capture.barcodes) {
          if (b.rawValue != null && b.rawValue!.trim().isNotEmpty) {
            value = b.rawValue;
            break;
          }
        }
      }
      if (value == null) {
        if (mounted) setState(() => _message = 'Aucun QR code trouvé dans cette image.');
      } else {
        _finish(value);
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'Impossible de lire cette image.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Kv.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          const IgnorePointer(child: CustomPaint(painter: _ScanFramePainter())),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Row(
                    children: [
                      KvSquareButton(
                        onTap: () => Navigator.of(context).pop(),
                        child: const Icon(Icons.arrow_back_rounded, color: Kv.goldText, size: 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: KvGoldText(
                          'SCANNER LA CLÉ',
                          style: TextStyle(fontFamily: Kv.cinzel, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: 1.5),
                        ),
                      ),
                      KvSquareButton(
                        onTap: () => _controller.toggleTorch(),
                        child: const Icon(Icons.flashlight_on_rounded, color: Kv.goldText, size: 22),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    'Placez le QR code de votre clé hors ligne dans le cadre.\nAucune connexion internet n\'est nécessaire.',
                    textAlign: TextAlign.center,
                    style: Kv.t(13, color: Kv.text),
                  ),
                ),
                if (_message != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
                    child: Text(_message!, textAlign: TextAlign.center, style: Kv.t(13, w: FontWeight.w600, color: Kv.red)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: Kv.goldButton,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: _busy ? null : _pickImage,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _busy
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(strokeWidth: 2.4, color: Kv.ink),
                                    )
                                  : const Icon(Icons.photo_library_rounded, color: Kv.ink, size: 22),
                              const SizedBox(width: 10),
                              Text('Choisir une image', style: Kv.g(15, FontWeight.w700, color: Kv.ink)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Voile sombre avec une fenêtre carrée et des coins dorés.
class _ScanFramePainter extends CustomPainter {
  const _ScanFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.width * 0.72;
    final rect = Rect.fromCenter(center: Offset(size.width / 2, size.height * 0.45), width: side, height: side);
    final hole = RRect.fromRectAndRadius(rect, const Radius.circular(22));

    final veil = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(hole);
    canvas.drawPath(veil, Paint()..color = const Color(0xB315120E));

    final gold = Paint()
      ..color = Kv.gold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const l = 34.0;
    const r = 22.0;
    final corners = <List<Offset>>[
      [rect.topLeft + const Offset(0, l + r), rect.topLeft + const Offset(0, r)],
      [rect.topLeft + const Offset(r, 0), rect.topLeft + const Offset(l + r, 0)],
      [rect.topRight + const Offset(-l - r, 0), rect.topRight + const Offset(-r, 0)],
      [rect.topRight + const Offset(0, r), rect.topRight + const Offset(0, l + r)],
      [rect.bottomLeft + const Offset(0, -l - r), rect.bottomLeft + const Offset(0, -r)],
      [rect.bottomLeft + const Offset(r, 0), rect.bottomLeft + const Offset(l + r, 0)],
      [rect.bottomRight + const Offset(-l - r, 0), rect.bottomRight + const Offset(-r, 0)],
      [rect.bottomRight + const Offset(0, -r), rect.bottomRight + const Offset(0, -l - r)],
    ];
    for (final c in corners) {
      canvas.drawLine(c[0], c[1], gold);
    }
    canvas.drawArc(Rect.fromLTWH(rect.left, rect.top, r * 2, r * 2), 3.14159, 1.5708, false, gold);
    canvas.drawArc(Rect.fromLTWH(rect.right - r * 2, rect.top, r * 2, r * 2), -1.5708, 1.5708, false, gold);
    canvas.drawArc(Rect.fromLTWH(rect.left, rect.bottom - r * 2, r * 2, r * 2), 1.5708, 1.5708, false, gold);
    canvas.drawArc(Rect.fromLTWH(rect.right - r * 2, rect.bottom - r * 2, r * 2, r * 2), 0, 1.5708, false, gold);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
