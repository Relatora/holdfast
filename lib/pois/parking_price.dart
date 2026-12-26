/// What a parking lot costs, out of the words people put on the map: "4
/// CAD/hour", "$2/hr;$5 max", "昼 200円/30分". Only what is written is shown.
/// Working out a total from it would be guessing.
class ParkingPrice {
  ParkingPrice(String text) : text = _tidy(text);

  /// All of it.
  final String text;

  /// Few enough words for a card or a sign, with "…" when there is more to it.
  /// Null when the start says too little by itself: "First 15 min free, 5.50
  /// CAD/30 min" isn't free.
  late final String? short = () {
    final first = text.split(RegExp(r'\s*(?:[;(]|,(?!\d))\s*')).first;
    if (!_plain.hasMatch(first)) return null;
    return first == text ? text : '$first…';
  }();

  static const _money = r'(?:[$€£¥]\d+(?:[.,]\d+)?|\d+(?:[.,]\d+)?(?: (?:[A-Z]{3}|yen)| ?[€£¥円]))';
  static const _time = r'(?:\d+(?:\.\d+)? ?)?(?:min|hours?|days?|nights?|weeks?|months?|時間|分|日)';

  /// "4 CAD", "4 CAD/hour", "200円/30分".
  static final _plain = RegExp('^$_money(?:/$_time)?\$');

  static String _tidy(String text) => text
      .trim()
      // "$4CAD" and "4 Cad" are "4 CAD".
      .replaceAllMapped(
        RegExp(r'\$?(\d+(?:\.\d+)?) ?(CAD|USD|AUD|NZD|JPY|EUR|GBP)\b', caseSensitive: false),
        (m) => '${m[1]} ${m[2]!.toUpperCase()}',
      )
      .replaceAllMapped(RegExp(r'(\d) ?yen\b', caseSensitive: false), (m) => '${m[1]} yen')
      .replaceAll(RegExp(r'\s*/\s*|\s+(?:per|an?)\s+(?=(?:\d+ ?)?(?:h(?:ou)?rs?|min|day))', caseSensitive: false), '/')
      .replaceAllMapped(RegExp(r'(\d) ?min(?:ute)?s?\b', caseSensitive: false), (m) => '${m[1]} min')
      .replaceAll(RegExp(r'(?<=/(?:1 ?)?)(?:hours?|hrs?|h)\b', caseSensitive: false), 'hour')
      .replaceAll(RegExp(r'/1 ?(?=hour|day)', caseSensitive: false), '/')
      .replaceAll(RegExp(r'(?<=/)days?\b', caseSensitive: false), 'day')
      .replaceAll(RegExp(r'\s*;\s*'), '; ');

  @override
  String toString() => text;
}

extension InSentence on String {
  /// "Paid: 4 CAD/hour" further on in a line: only the first letter gets small.
  String get inSentence => isEmpty ? this : this[0].toLowerCase() + substring(1);
}
