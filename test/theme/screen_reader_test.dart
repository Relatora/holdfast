import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Everything from the bracket at [from] to the one that closes it.
String _call(String source, int from) {
  var depth = 0;
  for (var i = from; i < source.length; i++) {
    if ('([{'.contains(source[i])) depth++;
    if (')]}'.contains(source[i]) && --depth == 0) return source.substring(from, i + 1);
  }
  return source.substring(from);
}

/// Only the arguments of the call itself, without what is inside them.
String _own(String call) {
  final own = StringBuffer();
  var depth = 0;
  for (final c in call.split('')) {
    if ('([{'.contains(c)) depth++;
    if (depth == 1) own.write(c);
    if (')]}'.contains(c)) depth--;
  }
  return own.toString();
}

void main() {
  // `excludeSemantics` hides what is inside from a screen reader, the press
  // of a button too. The label is still read out, so it seems to work until
  // somebody who needs it presses it.
  test('a control with words of its own can be pressed by a screen reader', () {
    final deaf = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final found in RegExp(r'(?<![A-Za-z])Semantics\(').allMatches(source)) {
        final call = _call(source, found.end - 1), own = _own(call);
        if (!own.contains('excludeSemantics: true')) continue;
        final pressed = RegExp(r'\b(onTap|onPressed|onChanged)\s*:').hasMatch(call);
        if (pressed && !RegExp(r'\bonTap\s*:').hasMatch(own)) {
          deaf.add('${file.path}:${'\n'.allMatches(source.substring(0, found.start)).length + 1}');
        }
      }
    }
    expect(deaf, isEmpty, reason: 'give these Semantics an onTap');
  });
}
