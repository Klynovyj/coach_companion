import 'dart:typed_data';

import 'package:coach_companion/screens/photo_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('Foto-Editor: Größen-Schieber lässt sich verschieben, ohne '
      'Fehler, und der Editor bleibt benutzbar', (tester) async {
    final src = img.Image(width: 200, height: 200, numChannels: 4);
    img.fill(src, color: img.ColorRgba8(200, 30, 30, 255));
    final bytes = Uint8List.fromList(img.encodePng(src));

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push<Uint8List>(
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

    final slider = find.byKey(const Key('photo-size-slider'));
    expect(slider, findsOneWidget);
    await tester.drag(slider, const Offset(-300, 0));
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('photo-size-slider')), findsOneWidget);
  });
}
