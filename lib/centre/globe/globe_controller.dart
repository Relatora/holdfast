/// Turns, zooms and unrolls the globe over time. The globe's widget asks it
/// for the next moment on every frame.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import 'globe_view.dart';

/// On the way from one place to another.
class _Flight {
  _Flight(this.from, this.to, this.fromZoom, this.toZoom, this.seconds, this.dip);
  final (double, double) from, to;
  final double fromZoom, toZoom, seconds;

  /// How much further away it is half way, so that a long flight shows
  /// where it is going.
  final double dip;
  double done = 0;
}

class GlobeController extends ChangeNotifier {
  GlobeController([this._lon = 0, this._lat = 15]);

  static const minZoom = 0.7, maxZoom = 8.0;

  double _lon, _lat, _zoom = 1, _flat = 0, _grown = 0;
  bool _toFlat = false;
  double _spinLon = 0, _spinLat = 0;
  _Flight? _flight;
  double _wheel = 1;
  Offset? _wheelAt;

  /// As it was last drawn, to know what is under a point of it.
  Size _size = const Size(800, 600);
  double _covered = 0;

  /// Whether anything may move by itself. Without it every change is there
  /// at once.
  bool moving = true;

  /// The person turned it themself, just now or since the last flight.
  bool held = false;

  double get lon => _lon;
  double get lat => _lat;
  double get zoom => _zoom;
  bool get isFlat => _toFlat;
  bool get isFlying => _flight != null;

  /// Something other than the pictures on it is moving.
  bool get isBusy =>
      _flight != null ||
      _grown < 1 ||
      _flat != (_toFlat ? 1 : 0) ||
      (_wheel - 1).abs() > 0.001 ||
      _spinLon.abs() + _spinLat.abs() > 0.05;

  GlobeView view(Size size, {double covered = 0}) {
    _size = size;
    _covered = covered;
    return GlobeView(
      size: size,
      lon: _lon,
      lat: _lat,
      zoom: _zoom,
      flat: _flat <= 0 || _flat >= 1 ? _flat : Curves.easeInOutCubic.transform(_flat),
      grown: _grown,
      covered: covered,
    );
  }

  GlobeView get _view => view(_size, covered: _covered);

  set isFlat(bool value) {
    if (value == _toFlat) return;
    _toFlat = value;
    if (!moving) _flat = value ? 1 : 0;
    notifyListeners();
  }

  /// Puts it straight where a person would have to wait for it otherwise.
  void settle() {
    final flight = _flight;
    if (flight != null) {
      _lon = flight.to.$1;
      _lat = flight.to.$2;
      _zoom = flight.toZoom;
      _flight = null;
    }
    _grown = 1;
    _flat = _toFlat ? 1 : 0;
    _wheel = 1;
    _spinLon = _spinLat = 0;
    notifyListeners();
  }

  /// Goes to a place, further out on the way the longer the way is.
  void flyTo(double lon, double lat, {double? zoom}) {
    final far = degreesBetween(_lon, _lat, lon, lat) / 180;
    held = false;
    _spinLon = _spinLat = 0;
    _wheel = 1;
    _flight = _Flight(
      (_lon, _lat),
      (lon, lat.clamp(-85.0, 85.0)),
      _zoom,
      (zoom ?? _zoom).clamp(minZoom, maxZoom),
      0.9 + far * 1.5,
      far * 0.35,
    );
    if (!moving) settle();
    notifyListeners();
  }

  /// Is over [at] at once, for someone who was looking at it already.
  void show(LatLng at, double zoom) {
    flyTo(at.longitude, at.latitude, zoom: zoom);
    settle();
    held = true;
  }

  /// Comes in from over [at], and what is going on comes up out of the ground
  /// once more.
  void arrive(LatLng at) {
    show(at, 2.6);
    if (moving) _grown = 0;
    flyTo(at.longitude, at.latitude * 0.6, zoom: 1);
    // It stays here, and does not go on to the largest event by itself.
    held = true;
  }

  /// Under the pointer, [by] pixels.
  void drag(Offset by) {
    _flight = null;
    held = true;
    _spinLon = _spinLat = 0;
    _turn(by);
    notifyListeners();
  }

  void _turn(Offset by) {
    final view = _view, perDegree = view.isFlat ? view.perDegree : view.radius * math.pi / 180;
    // Near a pole the same way round is a shorter way.
    final round = view.isFlat ? 1.0 : math.max(0.35, math.cos(_lat * math.pi / 180));
    _lon = lonFrom(_lon - by.dx / perDegree / round, 0);
    _lat = (_lat + by.dy / perDegree).clamp(-85.0, 85.0);
  }

  /// Lets go at [speed] pixels a second: it turns on, slower and slower.
  void release(Offset speed) {
    if (!moving) return;
    final view = _view, perDegree = view.isFlat ? view.perDegree : view.radius * math.pi / 180;
    _spinLon = (-speed.dx / perDegree).clamp(-240.0, 240.0);
    _spinLat = (speed.dy / perDegree).clamp(-160.0, 160.0);
    notifyListeners();
  }

  /// Turns by [by] pixels, from the keyboard.
  void nudge(Offset by) {
    held = true;
    _flight = null;
    // It slows down on the way, and comes this far.
    moving ? release(by * 2.6) : drag(by);
  }

  void hold() {
    _flight = null;
    _spinLon = _spinLat = 0;
  }

  /// Closer or further by [factor], keeping the place under [at] there.
  void zoomBy(double factor, {Offset? at}) {
    _flight = null;
    held = true;
    _wheel = (_wheel * factor).clamp(minZoom / _zoom, maxZoom / _zoom);
    _wheelAt = at;
    if (!moving) {
      _zoomNow(_wheel);
      _wheel = 1;
    }
    notifyListeners();
  }

  void _zoomNow(double factor) {
    final at = _wheelAt, under = at == null ? null : _view.placeAt(at);
    _zoom = (_zoom * factor).clamp(minZoom, maxZoom);
    if (at == null || under == null) return;
    final (now, front) = _view.project(under.longitude, under.latitude);
    // Out at the edge the ground runs away from under the pointer.
    if (front > 0.2) _turn(at - now);
  }

  /// [seconds] later. Whether anything changed.
  bool advance(double seconds) {
    if (!isBusy) return false;
    final flight = _flight;
    if (flight != null) {
      flight.done = math.min(1, flight.done + seconds / flight.seconds);
      final e = Curves.easeInOutCubic.transform(flight.done);
      _lon = lonFrom(flight.from.$1 + lonFrom(flight.to.$1, flight.from.$1) * e, 0);
      _lat = lerpDouble(flight.from.$2, flight.to.$2, e)!;
      _zoom = lerpDouble(flight.fromZoom, flight.toZoom, e)! * (1 - flight.dip * math.sin(math.pi * e));
      if (flight.done >= 1) _flight = null;
    } else if (_spinLon.abs() + _spinLat.abs() > 0.05) {
      _lon = lonFrom(_lon + _spinLon * seconds, 0);
      _lat = (_lat + _spinLat * seconds).clamp(-85.0, 85.0);
      final slower = math.exp(-seconds * 2.6);
      _spinLon *= slower;
      _spinLat *= slower;
    }
    if ((_wheel - 1).abs() > 0.001) {
      final now = math.pow(_wheel, 1 - math.exp(-seconds * 14)).toDouble();
      _zoomNow(now);
      _wheel /= now;
    } else {
      _wheel = 1;
    }
    if (_grown < 1) _grown = math.min(1, _grown + seconds / 1.7);
    final end = _toFlat ? 1.0 : 0.0;
    if (_flat != end) {
      final step = seconds / 1.3;
      _flat = (end - _flat).abs() <= step ? end : _flat + step * (end - _flat).sign;
    }
    return true;
  }

  /// The middle of what is seen, as a place.
  LatLng get place => LatLng(_lat, _lon);
}
