/// The words and the order of showing somebody how: what to touch, and what
/// it does. Plain Dart, so a drill can say how each of its tasks is done and
/// a test can check that every one of them does.
library;

enum CoachAct {
  /// Touch it.
  tap,

  /// Hold a finger on it, or right-click it.
  press,

  /// Drag it a little to one side.
  drag,

  /// Only look: it is worth reading, or not ours to press.
  look,
}

/// One thing to do or to look at, on something marked with a `CoachTarget`.
class CoachStep {
  const CoachStep(this.target, this.says, {this.act = CoachAct.tap, this.optional = false, this.unless});

  /// The id of the target. An `@` stands for the drill's own prefix, so a
  /// step can be about one report in particular.
  final String target;

  /// What to say while pointing at it.
  final String says;

  final CoachAct act;

  /// Not always there: passed over without a word when it isn't.
  final bool optional;

  /// Passed over while the target with this id can be reached: there is a
  /// shorter way.
  final String? unless;
}

/// How long to leave [says] up, for somebody reading it for the first time
/// and looking at the map as well.
Duration readingTime(String says) => Duration(milliseconds: (1500 + says.length * 48).clamp(2400, 7000));
