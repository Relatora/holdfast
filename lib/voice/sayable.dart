/// What the voice can pronounce. It speaks English, and goes silent at a name
/// in another alphabet, in the middle of a sentence.
library;

final _foreign = RegExp(r'(?!\p{Script=Latin})\p{L}[\p{L}\p{M}]*', unicode: true);
final _latin = RegExp(r'\p{Script=Latin}', unicode: true);
final _space = RegExp(r'\s+');

/// [name] as the voice can say it, or null when it can't. Of one in two
/// alphabets ("Cairo Tower برج القاهرة") it is the half in ours.
String? sayable(String name) {
  if (!_foreign.hasMatch(name)) return name.trim().isEmpty ? null : name;
  final rest = name.replaceAll(_foreign, ' ').replaceAll(_space, ' ').trim();
  // A number that is left over, or an "A", is not the name.
  if (_latin.allMatches(rest).length < 3) return null;
  final said = rest.replaceAll(_edges, '');
  return said.contains('(') ? said : said.replaceAll(')', '');
}

/// What stood between the two halves, or around the one that is gone.
final _edges = RegExp(r'^[\s\-–—/|,;:()]+|[\s\-–—/|,;:(]+$|\s*\(\s*\)');
