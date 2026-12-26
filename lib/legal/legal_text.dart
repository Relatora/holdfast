/// The terms of use and the privacy page, as they are in `assets/legal/`.
///
/// The website shows the same files, so there is one text of each. They are
/// written in the little of Markdown that both can show: headings, lists,
/// bold words and links.
library;

import 'package:flutter/services.dart' show rootBundle;

/// The terms people have to have agreed to. One more when they change in a
/// way that matters: the app then asks everybody again. The text says the
/// same number, and a test holds the two together.
const termsVersion = 1;

enum LegalDocument {
  terms('Terms of use', 'assets/legal/terms.md'),
  privacy('What Holdfast knows about you', 'assets/legal/privacy.md');

  const LegalDocument(this.title, this.asset);
  final String title, asset;

  Future<List<LegalBlock>> read() async => parseLegal(await rootBundle.loadString(asset));
}

enum LegalKind { heading, point, paragraph }

class LegalBlock {
  const LegalBlock(this.kind, this.spans);
  final LegalKind kind;
  final List<LegalSpan> spans;

  String get text => spans.map((s) => s.text).join();
}

class LegalSpan {
  const LegalSpan(this.text, {this.bold = false, this.link});
  final String text;
  final bool bold;
  final Uri? link;
}

/// Every block is a line of its own, as the files are written.
List<LegalBlock> parseLegal(String markdown) => [
  for (final line in markdown.split('\n').map((l) => l.trim()))
    if (line.startsWith('## '))
      LegalBlock(LegalKind.heading, _spans(line.substring(3)))
    else if (line.startsWith('- '))
      LegalBlock(LegalKind.point, _spans(line.substring(2)))
    else if (line.isNotEmpty)
      LegalBlock(LegalKind.paragraph, _spans(line)),
];

final _marked = RegExp(r'\*\*(.+?)\*\*|\[(.+?)\]\((.+?)\)');

List<LegalSpan> _spans(String line) {
  final spans = <LegalSpan>[];
  var from = 0;
  for (final m in _marked.allMatches(line)) {
    if (m.start > from) spans.add(LegalSpan(line.substring(from, m.start)));
    spans.add(
      m[1] != null ? LegalSpan(m[1]!, bold: true) : LegalSpan(m[2]!, link: Uri.parse(m[3]!)),
    );
    from = m.end;
  }
  if (from < line.length) spans.add(LegalSpan(line.substring(from)));
  return spans;
}
