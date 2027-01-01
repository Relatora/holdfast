package osm

import (
	"fmt"
	"reflect"
	"slices"
	"strings"
	"testing"
)

func tagsReader(tags Tags) tagReader { return func(key string) string { return tags[key] } }

func TestFerries(t *testing.T) {
	for _, c := range []struct {
		tags    Tags
		modes   uint8
		minutes uint16
	}{
		{Tags{"route": "ferry", "motor_vehicle": "yes", "duration": "00:20"}, foot | bike | car, 20},
		{Tags{"route": "ferry", "motorcar": "yes", "foot": "no"}, bike | car, 0},
		// Nobody says that it takes cars.
		{Tags{"route": "ferry", "duration": "PT1H5M"}, foot | bike, 65},
		{Tags{"route": "ferry", "vehicle": "yes", "motor_vehicle": "no", "bicycle": "no"}, foot, 0},
		{Tags{"route": "ferry", "access": "private"}, 0, 0},
	} {
		r, ok := roadOf(1, tagsReader(c.tags), true)
		if ok != (c.modes != 0) || r.modes != c.modes || r.minutes != c.minutes || r.flags != ferry {
			t.Errorf("%v: %v, modes %d, %d minutes, flags %d", c.tags, ok, r.modes, r.minutes, r.flags)
		}
	}
	for text, want := range map[string]uint16{
		"25": 25, "1:05": 65, "00:07:30": 8, "PT45M": 45, "PT1.5H": 90, "PT90S": 2,
		"": 0, "about an hour": 0, "PT": 0, "P1D": 0, "1:2:3:4": 0, "-5": 0, "99999": 0,
	} {
		if got := crossingTime(text); got != want {
			t.Errorf("%q: %d minutes, not %d", text, got, want)
		}
	}
}

func TestTolls(t *testing.T) {
	for _, c := range []struct {
		tags Tags
		want bool
	}{
		{Tags{"toll": "yes"}, true},
		{Tags{"toll": "no"}, false},
		{Tags{}, false},
		{Tags{"toll:hgv": "yes"}, false},
		{Tags{"toll": "yes", "toll:motorcar": "no"}, false},
	} {
		c.tags["highway"] = "motorway"
		if r, _ := roadOf(1, tagsReader(c.tags), true); (r.flags&toll != 0) != c.want {
			t.Errorf("%v: flags %d", c.tags, r.flags)
		}
	}
}

func TestLanes(t *testing.T) {
	const l, s, r = laneLeft, laneThrough, laneRight
	for _, c := range []struct {
		tags Tags
		want string // forward, backward
	}{
		{Tags{"oneway": "yes", "turn:lanes": "left|through|through;right"}, fmt.Sprint(lanes{l, s, s | r}, " ", lanes(nil))},
		{Tags{"turn:lanes:forward": "left|none", "turn:lanes:backward": "|right"}, fmt.Sprint(lanes{l, 0}, " ", lanes{0, r})},
		// On a road both ways "turn:lanes" doesn't say which.
		{Tags{"turn:lanes": "left|through"}, ""},
		{Tags{"oneway": "-1", "turn:lanes:backward": "left|through"}, fmt.Sprint(lanes{l, s}, " ", lanes(nil))},
		{Tags{"oneway": "yes", "turn:lanes": "through|through|right", "bus:lanes": "||designated"}, fmt.Sprint(lanes{s, s, r | laneClosed}, " ", lanes(nil))},
		{Tags{"oneway": "yes", "turn:lanes": "left|through|right", "vehicle:lanes": "yes|no|yes"}, fmt.Sprint(lanes{l, s | laneClosed, r}, " ", lanes(nil))},
		{Tags{"oneway": "yes", "turn:lanes": "none|none"}, ""},     // says nothing
		{Tags{"oneway": "yes", "turn:lanes": "left|sideways"}, ""}, // nonsense
		{Tags{"oneway": "yes", "turn:lanes": "left"}, ""},          // nothing to choose
		{Tags{"oneway": "yes", "turn:lanes": strings.Repeat("left|", 40)}, ""},
	} {
		c.tags["highway"] = "primary"
		road, _ := roadOf(1, tagsReader(c.tags), true)
		got := ""
		if road.lanes != nil {
			got = fmt.Sprint(road.lanes.forward, " ", road.lanes.backward)
		}
		if got != c.want {
			t.Errorf("%v: %q, not %q", c.tags, got, c.want)
		}
	}
}

// An island: a road down to the landing, the boat, and a street on the far side.
func TestFerriesAndLanesInThePack(t *testing.T) {
	nodes := []testNode{
		{1, 44.23, -76.5, nil}, {2, 44.225, -76.49, nil}, {3, 44.21, -76.45, nil}, {4, 44.2, -76.43, nil}, {5, 44.1, -76.43, nil},
		{6, 44.228, -76.45, nil},
	}
	ways := []testWay{
		{10, []int64{1, 2}, Tags{"highway": "service"}},
		{20, []int64{2, 3, 4}, Tags{"route": "ferry", "motor_vehicle": "yes", "duration": "00:20", "name": "Island Ferry"}},
		{30, []int64{4, 5}, Tags{"highway": "residential", "turn:lanes:forward": "left|right"}},
		{40, []int64{5, 6}, Tags{"highway": "primary", "oneway": "yes", "turn:lanes": "left|through"}},
	}
	data, err := Read([]string{writeCountry(t, "a.osm.pbf", nodes, ways, nil)}, 2)
	if err != nil {
		t.Fatal(err)
	}
	squares := []Square{SquareAt(44.227, -76.495), SquareAt(44.21, -76.45), SquareAt(44.15, -76.43)}
	slices.SortFunc(squares, func(a, b Square) int { return strings.Compare(a.ID(), b.ID()) })
	packs := [][]byte{data.Network.Whole()}
	for _, pack := range data.Network.Routes(slices.Compact(squares)) {
		packs = append(packs, pack)
	}
	type street struct {
		flags uint64
		lanes roadLanes
	}
	var got []map[string]street
	boats := 0
	for i, pack := range packs {
		d := decode(t, pack)
		all := map[string]street{}
		for e, name := range d.names {
			if d.flags[e]&ferry != 0 {
				boats++
				// 5.6 km in half an hour, waiting included: 11 km/h.
				if name != "Island Ferry" || d.speeds[e] < 100 || d.speeds[e] > 103 {
					t.Errorf("%q at %d km/h", name, d.speeds[e])
				}
			}
			all[fmt.Sprint(d.lengths[e])] = street{d.flags[e] &^ carOneway &^ bikeOneway, d.lanes[uint64(e)]}
		}
		if i == 0 || len(got) == 1 {
			got = append(got, all)
			continue
		}
		for k, v := range all {
			got[1][k] = v
		}
	}
	if boats != 2 || !reflect.DeepEqual(got[0], got[1]) {
		t.Errorf("%d boats; %v is not %v", boats, got[0], got[1])
	}
	var near, laned int
	for _, s := range got[0] {
		if s.flags&byFerry != 0 {
			near++
		}
		if s.lanes.forward != nil {
			laned++
		}
	}
	if near != 3 || laned != 2 {
		t.Errorf("%d streets by the ferry, not 3; %d with lanes, not 2", near, laned)
	}
}

func TestFerryPace(t *testing.T) {
	for kmh, want := range map[float64]uint8{0.01: 1, 1.7: 17, 9.94: 99, 9.99: 100, 10: 100, 11.2: 101, 48: 138, 400: 255} {
		if got := ferryPace(kmh); got != want {
			t.Errorf("%v km/h: %d, not %d", kmh, got, want)
		}
	}
}

func TestRoundaboutsHaveNoLanes(t *testing.T) {
	nodes := []testNode{
		{1, 44.23, -76.5, nil}, {2, 44.23, -76.49, nil}, {3, 44.2305, -76.4895, nil}, {4, 44.2295, -76.4895, nil}, {5, 44.23, -76.48, nil},
	}
	ways := []testWay{
		{10, []int64{1, 2}, Tags{"highway": "primary", "turn:lanes:forward": "left|right", "turn:lanes:backward": "left|through"}},
		{20, []int64{2, 4, 3, 2}, Tags{"highway": "primary", "junction": "roundabout", "turn:lanes": "through|right"}},
		{30, []int64{4, 5}, Tags{"highway": "primary"}},
	}
	data, err := Read([]string{writeCountry(t, "a.osm.pbf", nodes, ways, nil)}, 2)
	if err != nil {
		t.Fatal(err)
	}
	var into, away, around int
	for _, l := range decode(t, data.Network.Whole()).lanes {
		switch {
		case l.forward != nil && l.backward != nil && len(l.forward)+len(l.backward) == 0:
			around++
		case l.forward != nil && len(l.forward) == 0 && len(l.backward) == 2:
			into++
		case l.forward == nil && l.backward != nil && len(l.backward) == 0:
			away++ // the street without any: from its far end it leads into the roundabout too
		default:
			t.Errorf("lanes %v", l)
		}
	}
	if into != 1 || away != 1 || around != 2 {
		t.Errorf("%d into it, %d away from it, %d around", into, away, around)
	}
}
