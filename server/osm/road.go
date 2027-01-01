package osm

import (
	"math"
	"strconv"
	"strings"
)

// Which ways are streets, and who may use them. The same rules as in
// tool/build_routing.py; the numbers must match lib/routing/routing_graph.dart.

// Modes of travel on an edge.
const (
	foot = 1 << iota
	bike
	car
	rail
)

// Flags of an edge. Versions of the app that don't know the later ones pass
// over them, so new packs still open there.
const (
	// That mode may only travel in the edge's own direction.
	carOneway = 1 << iota
	bikeOneway
	// The limit is posted in miles an hour.
	inMiles
	// What a car comes to at the edge's end, and at its start when it is
	// driven backwards (see sign.go).
	stopAtEnd
	stopAtStart
	lightAtEnd
	lightAtStart
	railAtEnd
	railAtStart
	// Cars pay to drive here.
	toll
	// It is a boat (see ferry.go).
	ferry
	// It is one of the streets around where a ferry with cars puts in.
	byFerry
)

// classes are the kinds of road, in the order the app numbers them.
var classes = []string{
	"motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
	"residential", "motorway_link", "trunk_link", "primary_link",
	"secondary_link", "tertiary_link", "living_street", "service",
	"pedestrian", "track", "footway", "path", "cycleway", "steps",
	"bridleway", "road", "rail",
}

const (
	classRoad = 21
	classRail = 22
)

// roadClass is what a value of "highway" stands for.
type roadClass struct {
	index uint8
	modes uint8
}

var highways = func() map[string]roadClass {
	cars := setOf("motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
		"residential", "motorway_link", "trunk_link", "primary_link",
		"secondary_link", "tertiary_link", "living_street", "service", "road")
	bikesToo := setOf("cycleway", "path", "track")
	motorway := setOf("motorway", "motorway_link")
	out := map[string]roadClass{}
	for i, name := range classes[:classRail] {
		c := roadClass{index: uint8(i)}
		if cars[name] {
			c.modes |= car
		}
		if (cars[name] || bikesToo[name]) && !motorway[name] {
			c.modes |= bike
		}
		if !motorway[name] {
			c.modes |= foot
		}
		out[name] = c
	}
	return out
}()

var (
	railTypes = setOf("rail", "light_rail", "subway", "narrow_gauge")
	yes       = setOf("yes", "designated", "permissive", "destination")
	no        = setOf("no", "private", "use_sidepath")
)

func setOf(values ...string) map[string]bool {
	set := make(map[string]bool, len(values))
	for _, v := range values {
		set[v] = true
	}
	return set
}

// road is a street, path or track as it goes into the network.
type road struct {
	id    int64
	name  string
	// english is its name in English, when that is another one.
	english string
	modes uint8
	flags uint16
	class uint8
	speed uint8
	// reversed: drawn against its direction of travel.
	reversed bool
	// minutes a ferry takes; 0 when nobody has written it down.
	minutes uint16
	lanes   *roadLanes // nil when they aren't known
	// roundabout: it is one, or a piece of it.
	roundabout bool
}

// tagReader is how the rules ask for a tag: "" when there is none.
type tagReader func(key string) string

// roadOf reads a way's tags. passenger is false for track that no passenger
// line runs on (freight spurs, yards, the link between a light-rail line and
// the main line). Track is not service: riding it would plan a "train" from
// Ottawa's VIA station to a light-rail stop no train ever serves.
func roadOf(id int64, tag tagReader, passenger bool) (road, bool) {
	r := road{id: id}
	if railTypes[tag("railway")] {
		if !passenger {
			return r, false
		}
		r.modes, r.class = rail, classRail
	} else if tag("route") == "ferry" && tag("highway") == "" {
		return ferryOf(id, tag)
	} else {
		class, ok := highways[tag("highway")]
		if !ok {
			return r, false
		}
		r.class, r.modes = class.index, modesFor(class.modes, tag)
		if r.modes == 0 {
			return r, false
		}
	}
	r.flags, r.reversed = onewayOf(tag)
	speed, miles := speedOf(tag("maxspeed"))
	if r.speed = speed; miles {
		r.flags |= inMiles
	}
	if r.modes&car != 0 {
		if tollOf(tag) {
			r.flags |= toll
		}
		r.lanes = lanesOf(tag, r.flags, r.reversed)
		r.roundabout = isRoundabout(tag)
	}
	if r.name = tag("name"); r.name == "" {
		r.name = tag("ref")
	} else {
		r.english = englishName(tag, r.name)
	}
	return r, true
}

func modesFor(modes uint8, tag tagReader) uint8 {
	byClass := modes
	// General access first, then what overrides it for one kind of travel.
	if no[tag("access")] {
		modes = 0
	}
	for _, key := range []string{"motor_vehicle", "motorcar"} {
		if value := tag(key); no[value] {
			modes &^= car
		} else if yes[value] {
			modes |= byClass & car
		}
	}
	for key, mode := range map[string]uint8{"bicycle": bike, "foot": foot} {
		if value := tag(key); no[value] {
			modes &^= mode
		} else if yes[value] {
			modes |= mode
		}
	}
	if tag("highway") == "steps" {
		modes &= foot // nobody drives or rides up stairs
	}
	return modes
}

// tollOf tells whether a car pays. Some roads are only for lorries to pay on.
func tollOf(tag tagReader) bool {
	for _, key := range []string{"toll:motorcar", "toll:motor_vehicle", "toll"} {
		if value := tag(key); value != "" {
			return value == "yes"
		}
	}
	return false
}

func onewayOf(tag tagReader) (flags uint16, reversed bool) {
	oneway := tag("oneway")
	switch oneway {
	case "yes", "true", "1", "-1":
	case "no":
		return 0, false
	default:
		highway, junction := tag("highway"), tag("junction")
		if highway != "motorway" && highway != "motorway_link" && junction != "roundabout" && junction != "circular" {
			return 0, false
		}
	}
	flags = carOneway
	// Cycling against the traffic is common in cities, and tagged.
	switch tag("cycleway") {
	case "opposite", "opposite_lane", "opposite_track":
	default:
		if tag("oneway:bicycle") != "no" {
			flags |= bikeOneway
		}
	}
	return flags, oneway == "-1"
}

// speedOf reads a posted limit in km/h; 0 when there is none, or none that is
// a number ("signals", "RU:urban"). miles: the sign itself is in miles an hour.
func speedOf(raw string) (kmh uint8, miles bool) {
	raw = strings.ToLower(strings.TrimSpace(raw))
	number, miles := strings.CutSuffix(raw, "mph")
	value, err := strconv.ParseFloat(strings.TrimSpace(number), 64)
	if err != nil || math.IsNaN(value) || value < 0 {
		return 0, false
	}
	if miles {
		value = math.RoundToEven(value * 1.609)
	}
	kmh = uint8(min(255, value))
	return kmh, miles && kmh > 0
}
