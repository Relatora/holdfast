/// What people type or paste as an address, taken apart just enough to look
/// it up.
///
/// An address copied from a contact comes with everything on the envelope: a
/// unit, a town, a postcode, on two or three lines. The map only knows street
/// names, and the online search gives up over one word it can't place. So the
/// extras are left out one at a time until something is found.
library;

/// [text] on one line, with single spaces. Pasted addresses hold line breaks
/// that a one-line box doesn't show, or that it has thrown away: then the
/// town is stuck to the street, as in "111 Wellington StOttawa".
String oneLine(String text) {
  final line = text.replaceAll(RegExp(r'[\s\u0085\u200B]+'), ' ').trim();
  return RegExp(r'^\d').hasMatch(line) ? line.replaceAllMapped(_stuck, (m) => '${m[1]} ') : line;
}

final _stuck = RegExp(
  r'\b(Street|St|Road|Rd|Avenue|Ave|Drive|Dr|Boulevard|Blvd|Lane|Ln|Court|Ct|Crescent|Cres|Highway|Hwy|Parkway|Pkwy|'
  r'Place|Pl|Square|Sq|Terrace|Circle|Way|Trail)(?=\p{Lu}\p{Ll})',
  unicode: true,
);

/// A Japanese address with its numbers in one form: "西新宿二丁目８番１号" and
/// "西新宿2-8-1" are the same place.
String plainChome(String text) => text
    .replaceAllMapped(RegExp('[！-～]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFEE0))
    .replaceAll(RegExp('[−‐–]'), '-')
    .replaceAllMapped(RegExp('([一二三四五六七八九十]+)丁目'), (m) => '${_kanjiNumber(m[1]!)}丁目')
    .replaceAllMapped(RegExp(r'(\d+)(?:丁目|番地の|番地|番)(?=\d)'), (m) => '${m[1]}-')
    .replaceAllMapped(RegExp(r'(\d+)(?:丁目|番地|番)'), (m) => m[1]!);

int _kanjiNumber(String text) {
  const digits = '〇一二三四五六七八九';
  final ten = text.indexOf('十');
  if (ten < 0) return digits.indexOf(text[text.length - 1]);
  return (ten == 0 ? 1 : digits.indexOf(text[ten - 1])) * 10 + (ten == text.length - 1 ? 0 : digits.indexOf(text[text.length - 1]));
}

class TypedAddress {
  TypedAddress(String text) : text = oneLine(text);

  /// All of it, as it was typed.
  final String text;

  static final _unit = RegExp(
    r'(?:^|[\s,])(?:(?:unit|apt|apartment|suite|flat)\b\.?|#)\s*#?\s*(?:\d+[a-z]?|[a-z])(?=[\s,]|$)',
    caseSensitive: false,
  );

  /// Canada's and Britain's: both mix letters and digits, unlike any street.
  static final _letteredPostcode = RegExp(
    r',?\s*\b(?:[a-z]\d[a-z][ -]?\d[a-z]\d|[a-z]{1,2}\d[a-z\d]? ?\d[a-z]{2})\b',
    caseSensitive: false,
  );

  /// Most other countries': four to six digits, last or in front of the town.
  /// Only after a house number, so "10557 Main Street" keeps its own.
  static final _digitPostcode = RegExp(r'(?<=\d.*[\s,])\d{4,6}(?:-\d{3,4})?(?=[\s,]|$)');

  static String _tidy(String text) =>
      oneLine(text).replaceAll(RegExp(r'\s+,'), ',').replaceAll(RegExp(r'^[\s,]+|[\s,]+$'), '');

  /// Canada writes the unit in front as well: "3-111 Wellington Street".
  static final _unitInFront = RegExp(r'^\d+[a-z]?-(?=\d)', caseSensitive: false);

  /// Where two lines may have been stuck together, in any language.
  static final _seam = RegExp(
    r'(?<=\p{Ll})(?=\p{Lu})|(?<=\p{Lu})(?=\p{Lu}\p{Ll})|(?<=\d)(?=\p{Lu}\p{Ll})',
    unicode: true,
  );

  /// The same with those words apart, if there are any. It is only a second
  /// guess: a McDonald Street looks no different.
  late final TypedAddress? apart = switch (text.replaceAll(_seam, ' ')) {
    final split when number != null && split != text => TypedAddress(split),
    _ => null,
  };

  /// Without the unit and the postcode.
  late final String plain = _tidy(
    text.replaceFirst(_unitInFront, '').replaceAll(_unit, ' ').replaceAll(_letteredPostcode, ' ').replaceAll(_digitPostcode, ' '),
  );

  /// Whether a town, or something else that says where, follows the street.
  late final bool saysWhere = RegExp(r'\p{L}.*,\s*\p{L}{2}', unicode: true).hasMatch(plain);

  /// In front of the street, as in "12 Main Street".
  static final _numberFirst = RegExp(r'^(\d+(?:[-/]\d+)?[a-z]?)[\s,]+(?=.*\p{L}{2})', caseSensitive: false, unicode: true);

  /// After it, as in "Hauptstraße 5, Berlin".
  static final _numberAfter = RegExp(
    r'^(.*\p{L}{2,}\.?)[\s,]+(\d+(?:[-/]\d+)?\s?[a-z]?)(?=[\s,]|$)',
    caseSensitive: false,
    unicode: true,
  );

  /// The house number, if there is one.
  late final String? number = (_numberFirst.firstMatch(plain)?[1] ?? _numberAfter.firstMatch(plain)?[2])?.toLowerCase();

  /// Written as in Japan and China, where the number follows without a space:
  /// "西新宿2-8-1" is block 8, house 1 of the second part of Nishi-Shinjuku.
  /// Which numbers belong to the name depends on the place, so every way to
  /// read it is here, the likeliest first.
  late final List<({String area, String number})> blocks = () {
    final match = _blocks.firstMatch(plainChome(plain).replaceAll(RegExp(r'\s'), ''));
    if (match == null) return const <({String area, String number})>[];
    final name = match[1]!, numbers = match[2]!.split('-');
    return [
      if (numbers.length > 1) (area: '$name${numbers.first}', number: numbers.skip(1).join('-')),
      (area: name, number: numbers.join('-')),
    ];
  }();

  static final _blocks = RegExp(
    r'^(.*[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}ー々])(\d+(?:-\d+){0,3})[号號]?(?:$|\D)',
    unicode: true,
  );

  /// The street and what follows it, without the house number.
  late final String street = _numberFirst.hasMatch(plain)
      ? plain.replaceFirst(_numberFirst, '')
      : _tidy(plain.replaceFirstMapped(_numberAfter, (m) => '${m[1]}'));

  /// The street alone, where the way of writing says where it ends: at the
  /// house number after it, or at a comma.
  late final String? _streetAlone = _numberFirst.hasMatch(plain)
      ? (street.contains(',') ? street.split(',').first : null)
      : _numberAfter.firstMatch(plain)?[1];

  /// What to look for among the street names of a map, the likeliest first:
  /// all of the words, then fewer from the end, where the town is.
  ///
  /// [exact] ones have to be the whole name of a street: a single word that
  /// is left over would be the start of too many.
  late final List<({String words, bool exact})> streetNames = () {
    final names = <({String words, bool exact})>[(words: _withoutNumber(text), exact: false)];
    void add(String words, {bool exact = false}) {
      if (words.isNotEmpty && !names.any((n) => n.words == words)) names.add((words: words, exact: exact));
    }

    if (_streetAlone case final alone?) add(_tidy(alone));
    final words = street.replaceAll(',', ' ').split(' ').where((w) => w.isNotEmpty).toList();
    for (var keep = words.length; keep >= 2; keep--) {
      add(words.take(keep).join(' '));
    }
    if (number != null && words.isNotEmpty) add(words.first, exact: true);
    for (final name in apart?.streetNames ?? const <({String words, bool exact})>[]) {
      add(name.words, exact: name.exact);
    }
    return names;
  }();

  static String _withoutNumber(String text) =>
      text.replaceFirst(RegExp(r'^\s*\d+[a-z]?\s+', caseSensitive: false), '');

  /// What to ask an online search, the most exact first.
  List<String> get questions => {text, plain, ?apart?.plain}.where((q) => q.isNotEmpty).toList();
}
