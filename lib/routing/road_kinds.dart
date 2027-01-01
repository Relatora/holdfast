/// Roads somebody may want to keep off: those that cost money, highways, and
/// the ones that are really a boat.
///
/// Kept off is not closed. Where nothing else leads there they are still used,
/// and the panel says so: an island is no less an island for not liking boats.
library;

enum RoadKind {
  toll('Toll roads', one: 'a toll road', the: 'the toll road'),
  highway('Highways', one: 'a highway', the: 'the highway'),
  ferry('Ferries', one: 'a ferry', the: 'the ferry');

  const RoadKind(this.label, {required this.one, required this.the});

  final String label;

  /// In the middle of a sentence: "a toll road", "the toll road".
  final String one, the;

  /// Its bit in a set of them.
  int get bit => 1 << index;

  static int bitsOf(Iterable<RoadKind> kinds) => kinds.fold(0, (bits, kind) => bits | kind.bit);
}
