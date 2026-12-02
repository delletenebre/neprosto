import 'dart:typed_data';
import 'dart:ui' as ui;

Future<Uint8List> encodePrintImage(ui.Image image) async =>
    Uint8List.sublistView(
      (await image.toByteData(format: ui.ImageByteFormat.png))!,
    );
