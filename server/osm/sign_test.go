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
