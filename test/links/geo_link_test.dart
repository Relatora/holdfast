import 'package:flutter_test/flutter_test.dart';
import 'package:holdfast/links/geo_link.dart';
import 'package:holdfast/routing/router.dart' show TravelMode;
import 'package:latlong2/latlong.dart';

void main() {
  test('reads places the way other apps and the assistant write them', () {
    void reads(String link, {LatLng? at, LatLng? near, String words = '', GeoWish wish = GeoWish.go, String avoid = ''}) {
      final read = GeoLink.parse(link);
      expect(read, isNotNull, reason: link);
      expect((read!.at, read.near, read.words, read.wish, read.avoid), (at, near, words, wish, avoid), reason: link);
    }

    // The examples on Google's page.
    reads('geo:0,0?q=1600+Amphitheatre+parkway&mode=b&intent=add_a_stop', words: '1600 Amphitheatre parkway', wish: GeoWish.addStop);
    reads('geo:0,0?q=googleplex&avoid=tf', words: 'googleplex', avoid: 'tf');
    reads('geo:1.1,2.2?q=Starbucks+on+Main+Street&mode=w&intent=navigation', near: const LatLng(1.1, 2.2), words: 'Starbucks on Main Street');
    reads('geo:47.61594547836694,-122.20373173098756?entry=assistant', at: const LatLng(47.61594547836694, -122.20373173098756));
    reads('geo.offline:0,0?q=home&intent=directions', words: 'home', wish: GeoWish.look);
    // What phones' own apps send.
    reads('geo:42.97,-82.39;u=35', at: const LatLng(42.97, -82.39));
    reads('geo:0,0?q=42.97,-82.39(Cabin%20by%20the%20lake)', at: const LatLng(42.97, -82.39), words: 'Cabin by the lake');
    reads('geo:0,0?q=42.97,-82.39', at: const LatLng(42.97, -82.39));
    reads('geo:0,0?q=Caf%C3%A9%20%26%20Bar', words: 'Café & Bar');
    // An address is no position, however many numbers it has.
    reads('geo:0,0?q=12%2C%20Main%20Street', words: '12, Main Street');
  });

  test('a search is only looked at, unless it says otherwise', () {
    expect(GeoLink.parse('geo:0,0?q=restaurants+nearby', search: true)!.wish, GeoWish.look);
    expect(GeoLink.parse('geo:1.1,2.2', search: true)!.wish, GeoWish.look);
    expect(GeoLink.parse('geo:0,0?q=home&intent=navigation', search: true)!.wish, GeoWish.go);
  });

  test('a link can say how to get there', () {
    expect(GeoLink.parse('geo:0,0?q=42.97,-82.39(Dentist)&mode=d')!.by, TravelMode.car);
    expect(GeoLink.parse('geo:0,0?q=42.97,-82.39(Dentist)&mode=w')!.by, TravelMode.walk);
    expect(GeoLink.parse('geo:42.97,-82.39')!.by, isNull, reason: 'as you went the last time');
  });

  test('anything else is no place', () {
    for (final link in ['', 'geo:', 'geo:0,0', 'geo:0,0?q=', 'geo:95,200', 'geo:NaN,1', 'geo:0,0?q=%E0%A4%A', 'https://example.com/?q=home', 'geo.action:?act=eta']) {
      expect(GeoLink.parse(link), isNull, reason: link);
    }
  });

  test('an action has a name, and what goes with it', () {
    final crash = GeoLink.action('geo.action:?act=report_crash&accident_type=major')!;
    expect(crash.act, 'report_crash');
    expect(crash.fields['accident_type'], 'major');
    expect(GeoLink.action('geo.action.offline:?act=mute')!.act, 'mute');
    expect(GeoLink.action('geo.action:'), isNull);
    expect(GeoLink.action('geo:0,0?act=mute'), isNull);
  });
}
