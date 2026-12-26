import 'dart:convert';
import 'dart:typed_data';

/// Reads the small files the map server makes for searching: numbers of a
/// variable length, and texts with their length in front (`writer` in
/// server/osm/network.go). Throws a [FormatException] when a file ends early.
class PackReader {
  PackReader(this.bytes);
  final Uint8List bytes;
  int at = 0;

  int byte() => at < bytes.length ? bytes[at++] : throw const FormatException('Ends too early');

  /// The first letters of a file say what it is, and the number after them
  /// which kind of it.
  void expect(String mark, int version) {
    for (final unit in mark.codeUnits) {
      if (byte() != unit) throw FormatException('Not a file of the kind $mark');
    }
    if (byte() != version) throw FormatException('A newer kind of $mark');
  }

  int uint() {
    var value = 0, scale = 1;
    // Multiplied, not shifted: on the web a shift ends at 32 bits.
    for (var i = 0; i < 8; i++) {
      final b = byte();
      value += (b & 0x7f) * scale;
      if (b < 0x80) return value;
      scale *= 128;
    }
    throw const FormatException('A number too long');
  }

  static int unzigzag(int v) => v.isEven ? v ~/ 2 : -(v ~/ 2) - 1;
  int sint() => unzigzag(uint());

  String text() => textOf(uint());

  String textOf(int length) {
    if (at + length > bytes.length) throw const FormatException('Ends too early');
    final text = utf8.decode(Uint8List.sublistView(bytes, at, at + length));
    at += length;
    return text;
  }
}
