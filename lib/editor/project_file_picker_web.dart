import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XTypeGroup;
import 'package:web/web.dart' as web;

@JS('navigator.userActivation')
external web.UserActivation? get _activation;

bool get canShowFilePicker => _activation?.isActive ?? true;

void Function()? _cancelSelection;
void cancelProjectFileSelection() => _cancelSelection?.call();

Future<({String name, Future<Uint8List> Function() readBytes})?>
pickProjectFile(List<XTypeGroup> types, String confirm) async {
  cancelProjectFileSelection();
  final selection = Completer<web.File?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = types
        .expand((group) => group.extensions!)
        .map((ext) => '.$ext')
        .join(',')
    ..hidden = true.toJS;
  void finish(web.File? file) {
    if (!selection.isCompleted) selection.complete(file);
  }

  void cancel() => finish(null);
  final cancelThisPick = cancel;
  _cancelSelection = cancelThisPick;
  input.onchange = ((web.Event _) => finish(input.files?.item(0))).toJS;
  input.oncancel = ((web.Event _) => cancel()).toJS;
  input.onerror = ((web.Event event) {
    if (!selection.isCompleted) selection.completeError(StateError(event.type));
  }).toJS;
  try {
    web.document.body!.appendChild(input);
    if (input.has('showPicker')) {
      input.showPicker();
    } else if (canShowFilePicker) {
      input.click();
    } else {
      throw StateError('Opening a file requires a user gesture');
    }
    final file = await selection.future;
    if (file == null) return null;
    return (
      name: file.name,
      readBytes: () async =>
          (await file.arrayBuffer().toDart).toDart.asUint8List(),
    );
  } finally {
    input.remove();
    input.onchange = null;
    input.oncancel = null;
    input.onerror = null;
    if (identical(_cancelSelection, cancelThisPick)) _cancelSelection = null;
  }
}
