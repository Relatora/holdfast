import 'dart:convert';
import 'dart:typed_data';

import '../areas/square.dart';
import '../regions/region_files.dart' show partOf, readSource;

/// Where the streets of each square are in the file [source] of a country, for
/// `AreaStreets`. Only the list at its beginning is read. Empty when it is gone
/// or can't be read.
///
/// The server writes it in server/osm/streets_file.go.
Map<String, String> squaresIn(String source) {
  const mark = 'HFSQ\x01', zoom = 9, row = 20;
  const head = mark.length + 4;
  final start = readSource(partOf(source, 0, head));
  if (start == null || latin1.decode(start.sublist(0, mark.length)) != mark) return const {};
  final count = ByteData.sublistView(start).getUint32(mark.length, Endian.little);
  if (count > (1 << zoom) * (1 << zoom)) return const {};
  final list = readSource(partOf(source, head, count * row));
  if (list == null) return const {};
  final numbers = ByteData.sublistView(list);
  int number(int i, int field) => numbers.getUint32(i * row + field * 4, Endian.little);
  return {
    for (var i = 0; i < count; i++) Square(zoom, number(i, 0), number(i, 1)).id: partOf(source, number(i, 3) * 0x100000000 + number(i, 2), number(i, 4)),
  };
}
