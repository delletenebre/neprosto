import '../l10n/strings.dart';

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'bazis/binary.dart';
import 'bazis/model.dart';
import 'drawing.dart';
import 'project_file_picker.dart'
    if (dart.library.js_interop) 'project_file_picker_web.dart';

export 'project_file_picker.dart'
    if (dart.library.js_interop) 'project_file_picker_web.dart'
    show canShowFilePicker, cancelProjectFileSelection;
import 'model.dart';
import 'palette.dart';
import 'scene.dart';
import 'parts_workbook.dart';
import 'pro100.dart';

XTypeGroup get projectType =>
    XTypeGroup(label: editorStrings.neprostoProject, extensions: ['neprosto']);
XTypeGroup get bazisType =>
    XTypeGroup(label: editorStrings.bazisModel, extensions: ['b3d']);
const _files = MethodChannel('neprosto/project-files');
bool get _mac => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// A desktop document chosen by the user. AppKit bookmarks retain sandbox access.
class ProjectFile {
  const ProjectFile(this.path, {this.bookmark, this.modified});
  final String path;
  final String? bookmark;
  final double? modified;
  bool get needsImportSnapshot => _mac && _isPro100(path) && bookmark == null;

  Map<String, Object?> toJson() => {
    'path': path,
    if (bookmark != null) 'bookmark': bookmark,
    if (modified != null) 'modified': modified,
  };

  factory ProjectFile.fromJson(Map data) => ProjectFile(
    data['path'] as String,
    bookmark: data['bookmark'] as String?,
    modified: (data['modified'] as num?)?.toDouble(),
  );
}

typedef ProjectInput = ({String name, Future<Uint8List> Function() readBytes});

Future<ProjectInput?> chooseProjectInput() => pickProjectFile([
  projectType,
  bazisType,
  const XTypeGroup(label: 'PRO100', extensions: ['sto', 'meb']),
  XTypeGroup(label: editorStrings.brusDrafts, extensions: ['brus']),
], editorStrings.open);

Future<({Project project, ProjectFile? file, int omitted})?> openProject(
  ProjectInput input, {
  Future<Project?> Function(Project)? confirmPro100Bands,
}) async {
  if (!kIsWeb) {
    return readProjectFile(
      ProjectFile(input.name),
      confirmPro100Bands: confirmPro100Bands,
    );
  }
  final result = _decodeFile(input.name, await input.readBytes());
  final project = _isPro100(input.name) && confirmPro100Bands != null
      ? await confirmPro100Bands(result.project)
      : result.project;
  if (project == null) return null;
  return (project: project, file: null, omitted: result.omitted);
}

bool _isPro100(String name) =>
    RegExp(r'\.(sto|meb)$', caseSensitive: false).hasMatch(name);

class Pro100ImportFailure implements Exception {
  const Pro100ImportFailure(this.filename, this.message);
  final String filename, message;
}

String projectOpenErrorMessage(Object error) {
  if (error is Pro100ImportFailure) {
    return '${error.filename}\n${error.message}';
  }
  if (error is FormatException &&
      error.message == editorStrings.bazisNoPanels) {
    return error.message;
  }
  return editorStrings.openProjectError;
}

Future<({Project project, ProjectFile file, int omitted})?> readProjectFile(
  ProjectFile file, {
  Future<Project?> Function(Project)? confirmPro100Bands,
}) async {
  late Uint8List bytes;
  if (_mac) {
    try {
      final data = (await _files.invokeMapMethod('read', file.toJson()))!;
      bytes = data['bytes'] as Uint8List;
      file = ProjectFile.fromJson(data);
    } on PlatformException {
      if (!_isPro100(file.path) || file.bookmark != null) rethrow;
      // A selected import may be readable even when AppKit cannot create
      // a persistent bookmark (for example, in a locally signed build).
      bytes = await XFile(file.path).readAsBytes();
    }
  } else {
    bytes = await XFile(file.path).readAsBytes();
  }
  final result = _decodeFile(file.path, bytes);
  final project = _isPro100(file.path) && confirmPro100Bands != null
      ? await confirmPro100Bands(result.project)
      : result.project;
  if (project == null) return null;
  return (project: project, file: file, omitted: result.omitted);
}

String _fileStem(Project p) {
  final stem = p.name
      .trim()
      .replaceAll(RegExp(r'[/\\:]'), '_')
      .replaceFirst(RegExp(r'(\.neprosto)+$', caseSensitive: false), '');
  return stem.isEmpty ? editorStrings.untitled : stem;
}

Future<FileSaveLocation?> _choose(String stem, XTypeGroup type) =>
    getSaveLocation(
      // NSSavePanel supplies the extension from its allowed content type.
      suggestedName: _mac ? stem : '$stem.${type.extensions!.single}',
      acceptedTypeGroups: [type],
      confirmButtonText: editorStrings.save,
    );

Future<ProjectFile?> chooseProjectFile(Project project) async {
  final stem = _fileStem(project);
  if (kIsWeb) return ProjectFile('$stem.neprosto');
  final location = await _choose(stem, projectType);
  return location == null ? null : ProjectFile(location.path);
}

Future<ProjectFile> writeProject(Project project, ProjectFile file) async {
  final bytes = utf8.encode(project.encode());
  if (_mac) {
    final result = await _files.invokeMapMethod('write', {
      ...file.toJson(),
      'bytes': bytes,
    });
    return ProjectFile.fromJson(result!);
  }
  await XFile.fromData(
    bytes,
    name: file.path,
    mimeType: 'application/json',
  ).saveTo(file.path);
  return file;
}

Future<bool> savePartsWorkbook(
  Project p,
  List<StockRow> rows, {
  required LengthUnit unit,
  bool bazis = false,
}) async {
  final stem = bazis
      ? '${_fileStem(p)} - BAZIS'
      : editorStrings.partsFilename(_fileStem(p));
  final name = '$stem.xlsx';
  final location = kIsWeb
      ? null
      : await _choose(
          stem,
          XTypeGroup(label: editorStrings.excelWorkbook, extensions: ['xlsx']),
        );
  if (!kIsWeb && location == null) return false;
  await XFile.fromData(
    bazis ? encodeBazisCutList(rows) : encodePartsWorkbook(unit, rows),
    name: name,
    mimeType:
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  ).saveTo(location?.path ?? name);
  return true;
}

({Project project, int omitted}) _decodeFile(String name, Uint8List bytes) {
  if (_isPro100(name)) {
    final base = Uri.file(name, windows: name.contains('\\')).pathSegments.last;
    try {
      return decodePro100(
        bytes,
        filename: base.substring(0, base.lastIndexOf('.')),
      );
    } on FormatException catch (error) {
      throw Pro100ImportFailure(
        base,
        error.message == editorStrings.bazisNoPanels
            ? error.message
            : editorStrings.pro100Unsupported,
      );
    }
  }
  if (name.toLowerCase().endsWith('.b3d')) {
    final stem = Uri.file(name, windows: name.contains('\\')).pathSegments.last;
    return decodeBazis(bytes, filename: stem.substring(0, stem.length - 4));
  }
  return (project: Project.decode(utf8.decode(bytes)), omitted: 0);
}

Future<Uint8List> bazisThumbnail(Project project) async {
  const size = ui.Size.square(256);
  final camera = Camera()
    ..fitPoints(project.beams.expand((b) => b.corners).toList(), size);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  DrawingPainter(
    scene: Scene(project, camera, size),
    selection: const {},
    colors: EditorPalette.light,
    dimensions: false,
    dimensionsVisible: false,
  ).paint(canvas, size);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(256, 256);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return Uint8List.sublistView(data);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<int?> saveBazisModel(Project project) async {
  final stem = _fileStem(project);
  final location = kIsWeb ? null : await _choose(stem, bazisType);
  if (!kIsWeb && location == null) return null;
  final data = encodeBazis(project, thumbnail: await bazisThumbnail(project));
  final name = '$stem.b3d';
  await XFile.fromData(
    data.bytes,
    name: name,
    mimeType: 'application/octet-stream',
  ).saveTo(location?.path ?? name);
  return data.omitted;
}

Future<String?> cleanBazisCopy() async {
  final file = await openFile(
    acceptedTypeGroups: [bazisType],
    confirmButtonText: editorStrings.open,
  );
  if (file == null) return null;
  final result = maskBazisTags(await file.readAsBytes());
  if (result.count == 0) return editorStrings.bazisNoTags;
  final stem =
      '${file.name.replaceFirst(RegExp(r'\.b3d$', caseSensitive: false), '')} - ${editorStrings.cleanBazisCopy}';
  final location = kIsWeb ? null : await _choose(stem, bazisType);
  if (!kIsWeb && location == null) return null;
  if (!kIsWeb && location!.path.toLowerCase() == file.path.toLowerCase()) {
    return editorStrings.bazisChooseCopy;
  }
  final name = '$stem.b3d';
  await XFile.fromData(
    result.bytes,
    name: name,
    mimeType: 'application/octet-stream',
  ).saveTo(location?.path ?? name);
  return editorStrings.bazisTagsMasked(result.count);
}

Future<bool> savePro100(Project project, {required bool library}) async {
  final stem = _fileStem(project);
  final ext = library ? 'meb' : 'sto';
  final type = XTypeGroup(label: 'PRO100 (.$ext)', extensions: [ext]);
  final location = kIsWeb ? null : await _choose(stem, type);
  if (!kIsWeb && location == null) return false;
  final name = '$stem.$ext';
  await XFile.fromData(
    encodePro100(project, selection: library),
    name: name,
    mimeType: 'application/octet-stream',
  ).saveTo(location?.path ?? name);
  return true;
}
