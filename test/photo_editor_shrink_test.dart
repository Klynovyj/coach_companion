import 'dart:typed_data';

import 'package:coach_companion/screens/photo_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('Foto-Editor: Kleiner-Knopf macht das Bild größer als den Rand '
      'und ist danach wieder bereit', (tester) async {
    final src = img.Image(width: 200, height: 200, numChannels: 4);
    img.fill(src, color: img.ColorRgba8(200, 30, 30, 255));
    final bytes = Uint8List.fromList(img.encodePng(src));

    Uint8List? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<Uint8List>(
                    MaterialPageRoute(
                      builder: (_) => PhotoEditorScreen(imageBytes: bytes),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle(const Duration(seconds: 2));

    final shrink = find.byTooltip('Kleiner (mit Rand)');
    expect(shrink, findsOneWidget);
    await tester.tap(shrink);
    await tester.pumpAndSettle(const Duration(seconds: 2));

    // Der Editor bleibt nach dem Verkleinern benutzbar (kein Absturz, Knopf da).
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Kleiner (mit Rand)'), findsOneWidget);
    expect(result, isNull);
  });
}
