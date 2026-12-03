import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Minimal ZIP reader and writer for .nip projects. Only stored (0) and deflate (8)
/// entries are written or read; zip64, encryption and multi-disk archives are refused.
/// Reading is defensive: every size comes from the file and is checked against the
/// caps, inflate stops at the declared size, and entry names are validated by the caller.

const int _sigLocal = 0x04034b50;
const int _sigCentral = 0x02014b50;
const int _sigEnd = 0x06054b50;

/// Why a project could not be read or written. The UI maps each code to a text.
enum NipError { tooLarge, notZip, corrupt, unsafePath, unsupported, notProject, version, manifest, io }

class NipException implements Exception {
  NipException(this.code, [this.detail]);
  final NipError code;
  final String? detail;
  @override
  String toString() => 'NipException(${code.name}${detail == null ? '' : ': $detail'})';
}

/// CRC-32 (IEEE) as used by ZIP.
final List<int> _crcTable = () {
  final t = List<int>.filled(256, 0);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
    t[n] = c;
  }
  return t;
}();

int crc32Of(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
  }
  return c ^ 0xFFFFFFFF;
}

/// Builds a ZIP archive from [files] (name to bytes, names must already be safe).
Uint8List zipFiles(Map<String, List<int>> files) {
  final out = BytesBuilder(copy: false);
  final central = BytesBuilder(copy: false);
  var count = 0;
  final now = DateTime.now();
  final dosTime = (now.hour << 11) | (now.minute << 5) | (now.second ~/ 2);
  final dosDate = ((now.year - 1980) << 9) | (now.month << 5) | now.day;
  for (final e in files.entries) {
    final name = utf8.encode(e.key);
    final data = e.value;
    final packed = ZLibCodec(raw: true).encode(data);
    final crc = crc32Of(data);
    final local = ByteData(30)
      ..setUint32(0, _sigLocal, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0x0800, Endian.little) // names are UTF-8
      ..setUint16(8, 8, Endian.little)
      ..setUint16(10, dosTime, Endian.little)
      ..setUint16(12, dosDate, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, packed.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, name.length, Endian.little);
    final offset = out.length;
    out.add(local.buffer.asUint8List());
    out.add(name);
    out.add(packed);
    final dir = ByteData(46)
      ..setUint32(0, _sigCentral, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0x0800, Endian.little)
      ..setUint16(10, 8, Endian.little)
      ..setUint16(12, dosTime, Endian.little)
      ..setUint16(14, dosDate, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, packed.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint32(42, offset, Endian.little);
    central.add(dir.buffer.asUint8List());
    central.add(name);
    count++;
  }
  final cdOffset = out.length;
  final cd = central.takeBytes();
  out.add(cd);
  final end = ByteData(22)
    ..setUint32(0, _sigEnd, Endian.little)
    ..setUint16(8, count, Endian.little)
    ..setUint16(10, count, Endian.little)
    ..setUint32(12, cd.length, Endian.little)
    ..setUint32(16, cdOffset, Endian.little);
  out.add(end.buffer.asUint8List());
  return out.takeBytes();
}

/// Reads every entry of [zip]. Throws [NipException]; the caps are checked before
/// any entry is inflated, and inflate stops as soon as an entry exceeds its size.
Map<String, Uint8List> unzipFiles(
  Uint8List zip, {
  required int maxExpanded,
  required int maxEntries,
  required bool Function(String name) acceptName,
}) {
  final eocd = _findEnd(zip);
  final view = ByteData.sublistView(zip);
  final count = view.getUint16(eocd + 10, Endian.little);
  final cdSize = view.getUint32(eocd + 12, Endian.little);
  final cdOffset = view.getUint32(eocd + 16, Endian.little);
  if (count == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) {
    throw NipException(NipError.unsupported, 'zip64');
  }
  if (count > maxEntries) throw NipException(NipError.tooLarge, 'entries');
  if (cdOffset + cdSize > zip.length) throw NipException(NipError.corrupt, 'central directory');

  final out = <String, Uint8List>{};
  var pos = cdOffset;
  var expanded = 0;
  for (var i = 0; i < count; i++) {
    if (pos + 46 > zip.length || view.getUint32(pos, Endian.little) != _sigCentral) {
      throw NipException(NipError.corrupt, 'central header');
    }
    final flags = view.getUint16(pos + 8, Endian.little);
    final method = view.getUint16(pos + 10, Endian.little);
    final crc = view.getUint32(pos + 16, Endian.little);
    final csize = view.getUint32(pos + 20, Endian.little);
    final usize = view.getUint32(pos + 24, Endian.little);
    final nameLen = view.getUint16(pos + 28, Endian.little);
    final extraLen = view.getUint16(pos + 30, Endian.little);
    final commentLen = view.getUint16(pos + 32, Endian.little);
    final localOffset = view.getUint32(pos + 42, Endian.little);
    final nameStart = pos + 46;
    if (nameStart + nameLen > zip.length) throw NipException(NipError.corrupt, 'name');
    final name = utf8.decode(zip.sublist(nameStart, nameStart + nameLen), allowMalformed: false);
    pos = nameStart + nameLen + extraLen + commentLen;

    if ((flags & 0x0001) != 0) throw NipException(NipError.unsupported, 'encrypted');
    if (method != 0 && method != 8) throw NipException(NipError.unsupported, 'method $method');
    if (!acceptName(name)) throw NipException(NipError.unsafePath, name);
    if (out.containsKey(name)) throw NipException(NipError.unsafePath, 'duplicate $name');
    if (usize > maxExpanded || (expanded += usize) > maxExpanded) {
      throw NipException(NipError.tooLarge, 'expanded');
    }

    if (localOffset + 30 > zip.length || view.getUint32(localOffset, Endian.little) != _sigLocal) {
      throw NipException(NipError.corrupt, 'local header');
    }
    final dataStart = localOffset + 30 + view.getUint16(localOffset + 26, Endian.little) + view.getUint16(localOffset + 28, Endian.little);
    if (dataStart + csize > zip.length) throw NipException(NipError.corrupt, 'data');
    final packed = Uint8List.sublistView(zip, dataStart, dataStart + csize);
    final data = method == 0 ? Uint8List.fromList(packed) : _inflateBounded(packed, usize);
    if (data.length != usize || crc32Of(data) != crc) throw NipException(NipError.corrupt, 'crc $name');
    out[name] = data;
  }
  return out;
}

int _findEnd(Uint8List zip) {
  if (zip.length < 22) throw NipException(NipError.notZip);
  final view = ByteData.sublistView(zip);
  final lowest = zip.length - 22 - 0xFFFF < 0 ? 0 : zip.length - 22 - 0xFFFF;
  for (var p = zip.length - 22; p >= lowest; p--) {
    if (view.getUint32(p, Endian.little) == _sigEnd) return p;
  }
  throw NipException(NipError.notZip);
}

/// Inflates raw deflate data, failing as soon as the output passes [limit] bytes.
Uint8List _inflateBounded(Uint8List packed, int limit) {
  final filter = RawZLibFilter.inflateFilter(raw: true);
  final out = BytesBuilder(copy: false);
  try {
    filter.process(packed, 0, packed.length);
    while (true) {
      final chunk = filter.processed();
      if (chunk == null) break;
      out.add(chunk);
      if (out.length > limit) throw NipException(NipError.tooLarge, 'inflate');
    }
  } on NipException {
    rethrow;
  } catch (_) {
    throw NipException(NipError.corrupt, 'deflate');
  }
  return out.takeBytes();
}
