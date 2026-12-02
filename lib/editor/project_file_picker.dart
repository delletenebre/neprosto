import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

bool get canShowFilePicker => true;

void cancelProjectFileSelection() {}

Future<({String name, Future<Uint8List> Function() readBytes})?>
pickProjectFile(List<XTypeGroup> types, String confirm) async {
  final file = await openFile(
    acceptedTypeGroups: types,
    confirmButtonText: confirm,
  );
  if (file == null) return null;
  return (name: file.path, readBytes: file.readAsBytes);
}
