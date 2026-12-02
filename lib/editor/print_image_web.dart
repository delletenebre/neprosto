import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:web/web.dart' as web;

// The browser encodes the opaque cover image. The PDF can embed JPEG directly
// instead of decoding and recompressing a multi-megapixel PNG on the UI thread.
Future<Uint8List> encodePrintImage(ui.Image image) async {
  final rgba = (await image.toByteData())!;
  final canvas = web.HTMLCanvasElement()
    ..width = image.width
    ..height = image.height;
  final context = canvas.getContext('2d') as web.CanvasRenderingContext2D;
  context.putImageData(
    web.ImageData(Uint8ClampedList.sublistView(rgba).toJS, image.width),
    0,
    0,
  );
  final encoded = Completer<web.Blob>();
  canvas.toBlob(
    ((web.Blob? blob) {
      if (blob == null) {
        encoded.completeError(StateError('Could not encode drawing'));
      } else {
        encoded.complete(blob);
      }
    }).toJS,
    'image/jpeg',
    0.97.toJS,
  );
  try {
    return (await (await encoded.future).arrayBuffer().toDart).toDart
        .asUint8List();
  } finally {
    canvas.width = 0;
    canvas.height = 0;
  }
}
