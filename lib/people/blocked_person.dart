/// Somebody whose reports this device doesn't show any more.
library;

class BlockedPerson {
  const BlockedPerson({required this.id, required this.since, required this.about});

  /// The name they speak under, as in `Hazard.reportedBy`.
  final String id;
  final DateTime since;

  /// What they were blocked over, such as "Flood": people have no names here,
  /// and a list of numbers would tell nobody whom to let back in.
  final String about;

  Map<String, Object?> toJson() => {'id': id, 'since': since.toUtc().toIso8601String(), 'about': about};

  /// Null for something this version can't read.
  static BlockedPerson? fromJson(Object? json) => switch (json) {
    {'id': final String id, 'since': final String since, 'about': final String about} => switch (DateTime.tryParse(
      since,
    )) {
      final at? => BlockedPerson(id: id, since: at, about: about),
      null => null,
    },
    _ => null,
  };
}
