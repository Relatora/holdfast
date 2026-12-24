import 'dart:ui';

import '../routing/router.dart';

/// What you can be on the road. By car it is your choice; on foot, by bike
/// and by train it follows from the way you travel.
enum Vehicle {
  car('Car'),
  suv('SUV'),
  pickup('Pickup'),
  van('Van'),
  camper('Camper'),
  motorbike('Motorbike'),
  arrow('Arrow'),
  bike('Bike', drives: false),
  person('Walking', drives: false),
  train('Train', drives: false);

  const Vehicle(this.label, {this.drives = true});

  final String label;

  /// One of the choices for a trip by car.
  final bool drives;

  /// What moves along the road now: a trip by train starts and ends on
  /// foot. [chosen] is your vehicle.
  static Vehicle on(LegKind leg, Vehicle chosen) => switch (leg) {
    LegKind.walk => person,
    LegKind.bike => bike,
    LegKind.car => chosen,
    LegKind.rail => train,
  };
}

/// The paint: also the jacket on foot, the bike's frame, the train's livery.
enum VehicleColor {
  amber('Amber', Color(0xFFFFB627)),
  red('Red', Color(0xFFE5383B)),
  blue('Blue', Color(0xFF2F7DE1)),
  teal('Teal', Color(0xFF16A394)),
  green('Green', Color(0xFF4C9F38)),
  pink('Pink', Color(0xFFEC5F9E)),
  white('White', Color(0xFFF2F4F3)),
  silver('Silver', Color(0xFF9AA5AB)),
  black('Black', Color(0xFF2B3136));

  const VehicleColor(this.label, this.color);

  final String label;
  final Color color;
}
