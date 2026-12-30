package osm

import (
	"slices"
	"testing"
)

// A main street with a sign of every sort along it, and three side streets.
func TestSigns(t *testing.T) {
	d := decode(t, networkOf(readOverpass(t, "testdata/signs.json")).Whole())
	want := map[string][]uint64{
		// To the stop sign at First Street, to the junction itself, and to the
		// one for those who come the other way. Then to the lights at Second
		// Street and on, past a sign that doesn't say which way it faces but
		// stands right before Third Street, where everybody stops.
		"Main Street": {stopAtEnd, 0, 0, stopAtStart | lightAtEnd, lightAtStart | stopAtEnd, stopAtEnd, stopAtStart},
		// Drawn towards Main Street, with a sign just before it.
		"First Street": {stopAtEnd, 0},
		// One-way against the way it is drawn: the lights are for those who
		// come to Main Street, before it and on it.
		"Second Street": {inMiles | carOneway | bikeOneway | lightAtEnd, inMiles | carOneway | bikeOneway | lightAtEnd},
		// Over a railway on its way north.
		"Third Street": {stopAtStart | railAtEnd, railAtStart},
		"":              {0, 0}, // no signs for those who don't drive
	}
	got := map[string][]uint64{}
	for i, name := range d.names {
		got[name] = append(got[name], d.flags[i])
	}
	for name, flags := range want {
		if !slices.Equal(got[name], flags) {
			t.Errorf("%q: %v, not %v", name, got[name], flags)
		}
	}
}

// Lights that the map has only on the crossings for people on foot.
func TestLightsAtACrossing(t *testing.T) {
	d := decode(t, networkOf(readOverpass(t, "testdata/crossings.json")).Whole())
	want := map[string][]uint64{
		// A crossing with lights on either side of Second Street, each for
		// those who come from both sides. Then past one that says it has
		// none and one with only stripes, to one with lights where the
		// direction is that of the people crossing.
		"Main Street":   {lightAtEnd, lightAtStart, lightAtEnd, lightAtStart | lightAtEnd, lightAtStart},
		"Second Street": {0},
		"":              {0}, // people on foot are not told
	}
	got := map[string][]uint64{}
	for i, name := range d.names {
		got[name] = append(got[name], d.flags[i])
	}
	for name, flags := range want {
		if !slices.Equal(got[name], flags) {
			t.Errorf("%q: %v, not %v", name, got[name], flags)
		}
	}
}
