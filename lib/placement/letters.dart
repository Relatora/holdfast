/// Writing that can be spelled in more than one way, as one way to compare.
library;

/// [word], in lower case, as somebody types it on a plain keyboard: without the
/// accents, and with [plainArabic].
String withoutAccents(String word) {
  const from = 'àáâãäåāăąçćčďèéêëēėęěğìíîïīįıłñńňòóôõöøōőŕřśšşșťțùúûüūůűųýÿźžż';
  const to = 'aaaaaaaaacccdeeeeeeeegiiiiiiilnnnoooooooorrssssttuuuuuuuuyyzzz';
  final plain = StringBuffer();
  for (final letter in plainArabic(word).split('')) {
    final at = from.indexOf(letter);
    plain.write(at >= 0 ? to[at] : letter);
  }
  return '$plain';
}

final _arabic = RegExp('[\u0600-\u06ff]');

/// Vowel signs, and the line that only stretches a word.
final _arabicMarks = RegExp('[\u064b-\u065f\u0670\u0640]');

/// "The", before a word of at least two more letters. Not before another one
/// that looks like it, so that doing this twice changes nothing.
final _arabicThe = RegExp(r'(?<![\p{L}\p{N}])ال(?!ال)(?=\p{L}{2})', unicode: true);

/// [text] in one spelling. In Egypt "القصر العينى" is on the sign and "القصر
/// العيني" is typed; the hamza is often left out, and so is "the".
String plainArabic(String text) {
  if (!_arabic.hasMatch(text)) return text;
  const from = 'أإآٱىیئؤةکگ٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', to = 'اااايييوهكك01234567890123456789';
  final plain = StringBuffer();
  for (final letter in text.replaceAll(_arabicMarks, '').split('')) {
    final at = from.indexOf(letter);
    plain.write(at >= 0 ? to[at] : letter);
  }
  return '$plain'.replaceAll(_arabicThe, '');
}

final _noLetter = RegExp(r'[^\p{L}\p{N}\s]', unicode: true), _space = RegExp(r'\s+');

/// The words of [text], without what is between them.
///
/// A city has a hundred thousand street names to go through at every letter, so
/// those in plain letters or Arabic are taken apart by hand: that is several
/// times as fast as asking of each letter what Unicode says of it.
List<String> wordsOf(String text) {
  final words = <String>[];
  var start = -1;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    final isLetter = c >= 0x61 && c <= 0x7a || c >= 0x30 && c <= 0x39 || c >= 0x41 && c <= 0x5a || c >= 0x621 && c <= 0x64a && c != 0x640;
    if (!isLetter && c > 0x7f) {
      return [for (final word in text.replaceAll(_noLetter, ' ').split(_space)) if (word.isNotEmpty) word];
    }
    if (isLetter) {
      if (start < 0) start = i;
    } else if (start >= 0) {
      words.add(text.substring(start, i));
      start = -1;
    }
  }
  if (start >= 0) words.add(text.substring(start));
  return words;
}

/// "El", before another word.
final _el = RegExp(r'(?<![a-z0-9])el(?=[ -]\S)');

/// Letters that [searchable] may have to change.
final beyondAscii = RegExp(r'[^\x00-\x7f]');

/// What to look for in [searchable] text when somebody typed [query]. An "el"
/// at its end can be the start of "Elm" and all of the one in "El Camino".
List<String> needlesOf(String query) {
  final needle = searchable(query.trim());
  return [needle, if (_lastEl.hasMatch(needle)) '${needle.substring(0, needle.length - 2)}al '];
}

final _lastEl = RegExp(r'(?<![a-z0-9])el$');

/// [text] for finding a part of it: lower case, in plain letters. "El Ainy" is
/// "al ainy", as it is written just as often.
String searchable(String text) {
  final lower = text.toLowerCase().replaceAll(_el, 'al');
  return beyondAscii.hasMatch(lower) ? withoutAccents(lower) : lower;
}
