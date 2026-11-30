import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// BZ85 stores two independent trees with indexed field names. A list can
/// contain multiple fields with the same name (especially Obj and Butt).
class BField {
  const BField(this.name, this.value, [this.tag, this._children = const []]);
  final List<BField> _children;
  final String name;
  final Object value;
  final int? tag;

  List<BField> get children =>
      value is List<BField> ? value as List<BField> : _children;
  Iterable<BField> named(String key) => children.where((f) => f.name == key);
  BField? field(String key) => named(key).firstOrNull;
  double number(String key, [double fallback = 0]) =>
      (field(key)?.value as num?)?.toDouble() ?? fallback;
  String string(String key) => field(key)?.value as String? ?? '';
}

class _Reader {
  _Reader(this.bytes) : data = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData data;
  int pos = 0, fieldsRead = 0;
  late List<String> names;

  int take(int length) {
    if (length < 0 || length > bytes.length - pos) {
      throw const FormatException('B3D length');
    }
    final start = pos;
    pos += length;
    return start;
  }

  int integer() => data.getInt32(take(4), Endian.little);
  int byte() => data.getUint8(take(1));
  Uint8List block(int length) =>
      Uint8List.sublistView(bytes, take(length), pos);

  BField tree() {
    final count = integer();
    if (count < 1 || count > 65536 || count > (bytes.length - pos) ~/ 4) {
      throw const FormatException('B3D dictionary');
    }
    names = List.generate(count, (_) {
      final raw = block(integer());
      if (raw.length >= 2 && raw.length.isEven && raw[1] == 0) {
        final data = ByteData.sublistView(raw);
        return String.fromCharCodes(
          List.generate(
            raw.length ~/ 2,
            (i) => data.getUint16(i * 2, Endian.little),
          ),
        );
      }
      return latin1.decode(raw);
    });
    return field(0);
  }

  BField field(int depth) {
    final index = integer(), count = integer(), tag = byte();
    if (index < -1 ||
        index >= names.length ||
        depth > 100 ||
        ++fieldsRead > 1500000) {
      throw const FormatException('B3D field');
    }
    if (count < 0 || count > (bytes.length - pos) ~/ 9) {
      throw const FormatException('B3D children');
    }
    final Object value;
    switch (tag) {
      case 0 || 8:
        value = const <BField>[];
      case 1 || 2:
        value = tag == 1;
      case 3:
        value = byte();
      case 4:
        value = integer();
      case 5 || 9:
        value = data.getFloat64(take(8), Endian.little);
        if (!(value as double).isFinite) {
          throw const FormatException('B3D number');
        }
      case 6:
        final length = integer();
        final start = take(length * 2);
        value = String.fromCharCodes(
          List.generate(
            length,
            (i) => data.getUint16(start + i * 2, Endian.little),
          ),
        );
      case 7:
        value = block(integer());
      default:
        throw FormatException('B3D tag $tag');
    }
    final children = count == 0
        ? const <BField>[]
        : List.generate(count, (_) => field(depth + 1));
    return BField(
      index < 0 ? '' : names[index],
      tag == 0 || tag == 8 ? children : value,
      tag,
      children,
    );
  }
}

class _Writer {
  final out = BytesBuilder(copy: false);
  void int32(int v) => out.add(
    (ByteData(4)..setInt32(0, v, Endian.little)).buffer.asUint8List(),
  );

  Uint8List tree(BField root) {
    final names = <String>{''};
    void collect(BField f) {
      names.add(f.name);
      for (final child in f.children) {
        collect(child);
      }
    }

    collect(root);
    // BAZIS orders identifiers by byte length, then by name.
    final ordered = names.toList()
      ..sort(
        (a, b) => a.length == b.length
            ? a.compareTo(b)
            : a.length.compareTo(b.length),
      );
    final indices = {for (var i = 0; i < ordered.length; i++) ordered[i]: i};
    int32(ordered.length);
    for (final name in ordered) {
      final bytes = utf8.encode(name);
      int32(bytes.length);
      out.add(bytes);
    }
    void field(BField f) {
      int32(f.name.isEmpty ? -1 : indices[f.name]!);
      final v = f.value;
      final tag =
          f.tag ??
          switch (v) {
            List<BField>() => 0,
            bool() => v ? 1 : 2,
            int() => 4,
            double() => 5,
            String() => 6,
            Uint8List() => 7,
            _ => throw StateError('Unknown B3D field'),
          };
      int32(f.children.length);
      out.addByte(tag);
      switch (tag) {
        case 0 || 1 || 2 || 8:
          break;
        case 3:
          out.addByte(v as int);
        case 4:
          int32(v as int);
        case 5 || 9:
          out.add(
            (ByteData(
              8,
            )..setFloat64(0, v as double, Endian.little)).buffer.asUint8List(),
          );
        case 6:
          final units = (v as String).codeUnits;
          int32(units.length);
          final data = ByteData(units.length * 2);
          for (var i = 0; i < units.length; i++) {
            data.setUint16(i * 2, units[i], Endian.little);
          }
          out.add(data.buffer.asUint8List());
        case 7:
          int32((v as Uint8List).length);
          out.add(v);
      }
      for (final child in f.children) {
        field(child);
      }
    }

    field(root);
    return out.takeBytes();
  }
}

const _section = [1, 0, 0, 255];
const _maxDecoded = 96 * 1024 * 1024;

class _LimitedOutput extends OutputStream {
  void check(int amount) {
    if (amount > _maxDecoded - length) throw const FormatException('B3D size');
  }

  @override
  void writeByte(int value) {
    check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, [int? len]) {
    check(len ?? bytes.length);
    super.writeBytes(bytes, len);
  }

  @override
  void writeInputStream(InputStreamBase stream) {
    check(stream.length);
    super.writeInputStream(stream);
  }
}

void _marker(_Reader r, int compression) {
  for (final v in [..._section, compression]) {
    if (r.byte() != v) throw const FormatException('B3D section');
  }
}

_Reader _container(Uint8List bytes) {
  final r = _Reader(bytes);
  if (ascii.decode(r.block(4), allowInvalid: true) != 'BZ85') {
    throw const FormatException('B3D signature');
  }
  _marker(r, 0);
  return r;
}

Uint8List _inflateSection(_Reader r) {
  final cm = r.byte(), flg = r.byte();
  if (cm != 0x78 ||
      ((cm << 8) + flg) % 31 != 0 ||
      flg & 32 != 0 ||
      r.bytes.length - r.pos < 5) {
    throw const FormatException('B3D compression');
  }
  final output = _LimitedOutput();
  final stream = InputStream(Uint8List.sublistView(r.bytes, r.pos));
  Inflate.stream(stream, output);
  final unpacked = output.getBytes();
  r.take(stream.position);
  if (getAdler32(unpacked) != r.data.getUint32(r.take(4), Endian.big)) {
    throw const FormatException('B3D checksum');
  }
  return unpacked as Uint8List;
}

({BField header, BField document}) readB3d(Uint8List bytes) {
  final r = _container(bytes);
  final header = r.tree();
  _marker(r, 1);
  final doc = _Reader(_inflateSection(r)).tree();
  if (header.name != 'Header' || doc.name != 'Document') {
    throw const FormatException('B3D document');
  }
  return (header: header, document: doc);
}

/// Masks exact dictionary entries. Payloads, thumbnails and trailing data are
/// kept byte-for-byte, except for recompression of a changed section.
({Uint8List bytes, int count}) maskBazisTags(Uint8List source) {
  final r = _container(source);
  final headerStart = r.pos;
  if (r.tree().name != 'Header') throw const FormatException('B3D header');
  final prefix = source.sublist(0, r.pos);
  var count = _maskDictionary(prefix, headerStart);
  final result = BytesBuilder(copy: false)..add(prefix);
  var sections = 0;
  while (r.pos + 4 <= source.length &&
      r.data.getUint32(r.pos, Endian.little) == 0xff000001) {
    final start = r.pos;
    r.take(4);
    final compression = r.byte();
    final body = r.pos;
    final Uint8List decoded;
    switch (compression) {
      case 0:
        final root = r.tree();
        if (sections == 0 && root.name != 'Document') {
          throw const FormatException('B3D document');
        }
        decoded = source.sublist(body, r.pos);
      case 1:
        decoded = _inflateSection(r);
        final reader = _Reader(decoded);
        final root = reader.tree();
        if (sections == 0 && root.name != 'Document') {
          throw const FormatException('B3D document');
        }
      default:
        throw const FormatException('B3D section compression');
    }
    final found = _maskDictionary(decoded, 0);
    count += found;
    if (found == 0) {
      result.add(Uint8List.sublistView(source, start, r.pos));
    } else {
      result.add(Uint8List.sublistView(source, start, body));
      result.add(
        compression == 0 ? decoded : const ZLibEncoder().encode(decoded),
      );
    }
    sections++;
  }
  if (sections == 0) throw const FormatException('B3D document');
  if (count == 0) return (bytes: source, count: 0);
  result.add(Uint8List.sublistView(source, r.pos));
  return (bytes: result.takeBytes(), count: count);
}

int _maskDictionary(Uint8List bytes, int offset) {
  const tags = ['AppVersion', 'HardwareKey', 'DateTimeLastSaved'];
  final r = _Reader(bytes)..pos = offset;
  final names = r.integer();
  if (names <= 0 || names > 65536 || names > (bytes.length - r.pos) ~/ 4) {
    throw const FormatException('B3D dictionary');
  }
  var count = 0;
  for (var i = 0; i < names; i++) {
    final name = r.block(r.integer());
    for (final tag in tags) {
      final wide = name.length == 2 * tag.length;
      if (!wide && name.length != tag.length) continue;
      var matches = true;
      for (var j = 0; j < tag.length; j++) {
        if (name[wide ? j * 2 : j] != tag.codeUnitAt(j) ||
            (wide && name[j * 2 + 1] != 0)) {
          matches = false;
          break;
        }
      }
      if (matches) {
        name.fillRange(0, name.length, 0x20);
        count++;
        break;
      }
    }
  }
  return count;
}

Uint8List writeB3d(BField header, BField document) =>
    (BytesBuilder(copy: false)
          ..add(ascii.encode('BZ85'))
          ..add(_section)
          ..addByte(0)
          ..add(_Writer().tree(header))
          ..add(_section)
          ..addByte(1)
          ..add(const ZLibEncoder().encode(_Writer().tree(document))))
        .takeBytes();
