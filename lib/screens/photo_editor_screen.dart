import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../widgets/crop_zoom.dart';

/// Einfacher Foto-Editor (wie der Android-Editor): zuschneiden, drehen,
/// Helligkeit und Kontrast (Live-Vorschau). Gibt die bearbeiteten Bytes zurück
/// (JPEG), oder null bei Abbruch.
class PhotoEditorScreen extends StatefulWidget {
  const PhotoEditorScreen({
    super.key,
    required this.imageBytes,
    this.aspectRatio,
    this.maxSize = 1600,
    this.keepAlpha = false,
  });

  final Uint8List imageBytes;

  /// Fester Seitenverhältnis-Rahmen; null = frei.
  final double? aspectRatio;

  /// Längste Kante im Ergebnis (zum Begrenzen der Dateigröße).
  final int maxSize;

  /// Transparenz erhalten → Ergebnis als PNG (statt JPEG). Für freigestellte
  /// Spielerbilder, damit der Hintergrund dahinter durchscheint.
  final bool keepAlpha;

  @override
  State<PhotoEditorScreen> createState() => _PhotoEditorScreenState();
}

class _PhotoEditorScreenState extends State<PhotoEditorScreen> {
  final _controller = CropController();
  // Unverkleinertes (gedrehtes) Bild und die Vorschau-Fassung daraus.
  late Uint8List _base = widget.imageBytes;
  late Uint8List _bytes = widget.imageBytes;
  double _scale = 1.0; // Foto-Größe im Ausschnitt (1 = unverändert)
  int _rotation = 0; // nur für den Crop-Key beim Drehen
  double _brightness = 0; // -100..100
  double _contrast = 0; // -100..100
  bool _busy = false;
  // Zuschneider erst bereit, wenn das Bild dekodiert/angelegt ist. Vorher
  // schlägt ein crop() fehl („Zuschnitt fehlgeschlagen") – daher „Übernehmen"
  // bis dahin sperren.
  bool _ready = false;

  /// Farbmatrix für die Live-Vorschau (Helligkeit = Offset, Kontrast = Skalierung
  /// um 128). Entspricht ungefähr dem späteren Einrechnen.
  List<double> _previewMatrix() {
    final c = 1 + (_contrast / 100) * 0.8; // 0.2 .. 1.8
    final b = (_brightness / 100) * 80; // -80 .. 80 (Offset in 0..255)
    final t = 128 * (1 - c) + b;
    return [c, 0, 0, 0, t, 0, c, 0, 0, t, 0, 0, c, 0, t, 0, 0, 0, 1, 0];
  }

  /// Kleinste Größe des Fotos im Ausschnitt (30 %).
  static const _minScale = 0.3;

  /// Längste Kante der Leinwand beim Verkleinern (Speicher-Grenze).
  static const _maxCanvas = 4000;

  /// [base] auf [scale] verkleinern: transparenter Rand drumherum, das Foto
  /// selbst bleibt unverändert. Ergebnis als PNG.
  Uint8List _padded(Uint8List base, double scale) {
    if (scale >= 0.999) return base;
    final decoded = img.decodeImage(base);
    if (decoded == null) return base;
    final w = decoded.width, h = decoded.height;
    final longest = math.max(w, h);
    // Leinwand nicht über die Grenze hinaus wachsen lassen.
    final eff = longest / scale > _maxCanvas
        ? math.max(scale, longest / _maxCanvas)
        : scale;
    final cw = (w / eff).round(), ch = (h / eff).round();
    final canvas = img.Image(width: cw, height: ch, numChannels: 4);
    img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 0));
    img.compositeImage(
      canvas,
      decoded,
      dstX: (cw - w) ~/ 2,
      dstY: (ch - h) ~/ 2,
    );
    return Uint8List.fromList(img.encodePng(canvas));
  }

  /// Vorschau neu aufbauen (nach Drehen oder Größenänderung).
  void _rebuild() {
    try {
      _bytes = _padded(_base, _scale);
      _rotation++; // neuer Crop-Key → Zuschneider baut sich neu auf
      _ready = false; // wieder warten, bis bereit
    } catch (_) {
      // Bild bleibt wie es war.
    }
  }

  Future<void> _rotate() async {
    setState(() => _busy = true);
    try {
      final decoded = img.decodeImage(_base);
      if (decoded != null) {
        final rotated = img.copyRotate(decoded, angle: 90);
        // Transparenz automatisch behalten (sonst würde JPEG Weiß hinterlegen).
        final alpha = widget.keepAlpha || rotated.hasAlpha;
        _base = Uint8List.fromList(
          alpha ? img.encodePng(rotated) : img.encodeJpg(rotated, quality: 92),
        );
        _rebuild();
      }
    } catch (_) {
      // Drehen fehlgeschlagen – Bild bleibt wie es war.
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _sizeRow() {
    return Row(
      children: [
        const Icon(
          Icons.photo_size_select_small,
          color: Colors.white70,
          size: 20,
        ),
        const SizedBox(width: 6),
        const SizedBox(
          width: 78,
          child: Text(
            'Größe',
            style: TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
        Expanded(
          child: Slider(
            key: const Key('photo-size-slider'),
            value: _scale,
            min: _minScale,
            max: 1.0,
            onChanged: _busy ? null : (v) => setState(() => _scale = v),
            onChangeEnd: _busy
                ? null
                : (v) => setState(() {
                    _scale = v;
                    _rebuild();
                  }),
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '${(_scale * 100).round()}%',
            textAlign: TextAlign.right,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
      ],
    );
  }

  void _onCropped(CropResult result) {
    switch (result) {
      case CropSuccess(:final croppedImage):
        _finishWith(croppedImage, cropped: true);
      case CropFailure():
        // Der Zuschnitt im Paket kann bei manchen Bildern fehlschlagen. Statt
        // den Nutzer mit „Zuschnitt fehlgeschlagen" stehen zu lassen, nehmen wir
        // das ganze (angepasste) Bild – „Übernehmen" liefert also immer etwas.
        _finishWith(_bytes, cropped: false);
    }
  }

  /// Wendet Helligkeit/Kontrast an, begrenzt die Größe und gibt das Bild zurück.
  /// [cropped]=false (Fallback) → kurzer Hinweis, dass nicht zugeschnitten wurde.
  void _finishWith(Uint8List bytes, {required bool cropped}) {
    Uint8List out = bytes;
    try {
      var im = img.decodeImage(bytes);
      if (im != null) {
        if (_brightness != 0 || _contrast != 0) {
          im = img.adjustColor(
            im,
            brightness: 1 + (_brightness / 100) * 0.6,
            contrast: 1 + (_contrast / 100) * 0.6,
          );
        }
        final longer = im.width >= im.height ? im.width : im.height;
        if (longer > widget.maxSize) {
          im = im.width >= im.height
              ? img.copyResize(im, width: widget.maxSize)
              : img.copyResize(im, height: widget.maxSize);
        }
        // Transparenz automatisch behalten (PNG), sonst JPEG → Weiß im Grund.
        final alpha = widget.keepAlpha || im.hasAlpha;
        out = Uint8List.fromList(
          alpha ? img.encodePng(im) : img.encodeJpg(im, quality: 85),
        );
      }
    } catch (_) {
      // Nachbearbeitung fehlgeschlagen → Bild unverändert übernehmen.
    }
    if (!mounted) return;
    if (!cropped) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Zuschnitt nicht möglich – ganzes Bild übernommen.'),
          duration: Duration(seconds: 2),
        ),
      );
    }
    Navigator.pop(context, out);
  }

  Widget _sliderRow(
    IconData icon,
    String label,
    double value,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        Icon(icon, color: Colors.white70, size: 20),
        const SizedBox(width: 6),
        SizedBox(
          width: 78,
          child: Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: -100,
            max: 100,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(
            value.round().toString(),
            textAlign: TextAlign.right,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Foto bearbeiten'),
        actions: [
          IconButton(
            tooltip: 'Drehen',
            icon: const Icon(Icons.rotate_right),
            onPressed: _busy ? null : _rotate,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: FilledButton.icon(
              onPressed: (_busy || !_ready)
                  ? null
                  : () {
                      setState(() => _busy = true);
                      _controller.crop();
                    },
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.check, size: 18),
              label: Text(_ready ? 'Übernehmen' : 'Lädt …'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ColorFiltered(
              colorFilter: ColorFilter.matrix(_previewMatrix()),
              child: CropZoomOverlay(
                child: Crop(
                  key: ValueKey(_rotation),
                  image: _bytes,
                  controller: _controller,
                  aspectRatio: widget.aspectRatio,
                  // Bild zoom-/verschiebbar (zwei Finger, Mausrad, −/+).
                  interactive: true,
                  initialRectBuilder: InitialRectBuilder.withBuilder((
                    viewport,
                    _,
                  ) {
                    final inset = viewport.shortestSide * 0.08;
                    return Rect.fromLTRB(
                      viewport.left + inset,
                      viewport.top + inset,
                      viewport.right - inset,
                      viewport.bottom - inset,
                    );
                  }),
                  baseColor: Colors.black,
                  maskColor: Colors.black.withValues(alpha: 0.6),
                  onStatusChanged: (status) {
                    final ready = status == CropStatus.ready;
                    if (ready != _ready && mounted) {
                      setState(() => _ready = ready);
                    }
                  },
                  onCropped: _onCropped,
                ),
              ),
            ),
          ),
          Container(
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _sliderRow(
                    Icons.brightness_6,
                    'Helligkeit',
                    _brightness,
                    (v) => setState(() => _brightness = v),
                  ),
                  _sliderRow(
                    Icons.contrast,
                    'Kontrast',
                    _contrast,
                    (v) => setState(() => _contrast = v),
                  ),
                  _sizeRow(),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: (_brightness == 0 && _contrast == 0)
                          ? null
                          : () => setState(() {
                              _brightness = 0;
                              _contrast = 0;
                            }),
                      child: const Text('Zurücksetzen'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
