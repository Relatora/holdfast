package osm

import (
	"slices"
	"strings"
)

// The lanes of a road and the arrows painted on them, where people have mapped
// them: "left|through|through;right". The app shows them before a turn.

// lanes is a road's lanes, from the left to the right of who drives there. Each
// is the arrows on it as bits; a lane without any is 0.
type lanes []uint16

// Arrows on a lane. Must match lib/routing/lanes.dart.
const (
	laneSharpLeft uint16 = 1 << iota
	laneLeft
	laneSlightLeft
	laneThrough
	laneSlightRight
	laneRight
	laneSharpRight
	laneReverse
	// laneClosed: not for cars, but for buses or bicycles.
	laneClosed
)

var arrows = map[string]uint16{
	"sharp_left": laneSharpLeft, "left": laneLeft, "slight_left": laneSlightLeft, "through": laneThrough,
	"slight_right": laneSlightRight, "right": laneRight, "sharp_right": laneSharpRight, "reverse": laneReverse,
	// A lane that ends still goes the way the others do.
	"merge_to_left": laneThrough, "merge_to_right": laneThrough,
	"none": 0, "": 0,
}

// mostLanes: nobody has painted more, and it would not fit a screen.
const mostLanes = 12

// roadLanes are a road's lanes for those who travel it as it is drawn, and for
// those who come the other way. Nil when they aren't known.
type roadLanes struct{ forward, backward lanes }

// noArrows are the lanes of a road into a roundabout, and of one itself: the
// arrows there are about the exits, and not about the turn into it that the
// directions tell of. It is not the same as not knowing them, for then the app
// looks at the road before.
var noArrows = lanes{}

func isRoundabout(tag tagReader) bool {
	kind := tag("junction")
	return kind == "roundabout" || kind == "circular"
}

// roundabouts are the junctions on one.
func (n *Network) roundabouts() map[uint32]bool {
	found := map[uint32]bool{}
	var buffer []uint32
	for i, r := range n.roads {
		if r.roundabout {
			buffer = n.nodesOf(i, buffer)
			for _, node := range buffer {
				found[node] = true
			}
		}
	}
	return found
}

// lanesAt are the lanes of one stretch of a road, nil when they aren't known.
func (n *Network) lanesAt(e edge, roundabouts map[uint32]bool) *roadLanes {
	r := n.roads[e.road]
	if r.modes&car == 0 {
		return nil
	}
	if r.roundabout {
		return &roadLanes{noArrows, noArrows}
	}
	var found roadLanes
	if r.lanes != nil {
		found = *r.lanes
	}
	if roundabouts[e.nodes[len(e.nodes)-1]] {
		found.forward = noArrows
	}
	if roundabouts[e.nodes[0]] && r.flags&carOneway == 0 {
		found.backward = noArrows
	}
	if found.forward == nil && found.backward == nil {
		return nil
	}
	return &found
}

func lanesOf(tag tagReader, flags uint16, reversed bool) *roadLanes {
	var found roadLanes
	if flags&carOneway != 0 {
		text, suffix := tag("turn:lanes"), ""
		if text == "" {
			suffix = ":forward"
			if reversed {
				suffix = ":backward"
			}
			text = tag("turn:lanes" + suffix)
		}
		// The network has a road drawn against its traffic turned round, so
		// that it is always the first.
		found.forward = readLanes(text, tag, suffix)
	} else {
		found.forward = readLanes(tag("turn:lanes:forward"), tag, ":forward")
		found.backward = readLanes(tag("turn:lanes:backward"), tag, ":backward")
	}
	if found.forward == nil && found.backward == nil {
		return nil
	}
	return &found
}

func readLanes(text string, tag tagReader, suffix string) lanes {
	if text == "" {
		return nil
	}
	parts := strings.Split(text, "|")
	if len(parts) < 2 || len(parts) > mostLanes {
		return nil
	}
	out, any := make(lanes, len(parts)), false
	for i, part := range parts {
		for _, word := range strings.Split(part, ";") {
			arrow, known := arrows[strings.TrimSpace(word)]
			if !known {
				return nil // not something to guess at
			}
			out[i] |= arrow
			any = any || arrow != 0
		}
	}
	if !any {
		return nil
	}
	closed := func(key string, shut map[string]bool) {
		values := strings.Split(tag(key+":lanes"+suffix), "|")
		if len(values) != len(out) {
			return
		}
		for i, value := range values {
			if shut[strings.TrimSpace(value)] {
				out[i] |= laneClosed
			}
		}
	}
	for _, key := range []string{"access", "vehicle", "motor_vehicle"} {
		closed(key, no)
	}
	for _, key := range []string{"bus", "psv", "bicycle"} {
		closed(key, setOf("designated"))
	}
	return out
}

// partLanes is the pack's part with the lanes, see partTurns in turn.go.
const partLanes = 2

type laneRow struct {
	edge  uint64
	lanes *roadLanes
}

// lanesPart writes them:
//
//	kinds: count, then for each: how many lanes, and the arrows on each
//	rows:  count, then for each: the edge's number (as the difference from the
//	       one before), and which kind it has in its own direction and in the
//	       other (index + 1, 0 = not known)
func (p *pack) lanesPart() []byte {
	if len(p.lanes) == 0 {
		return nil
	}
	var kinds []lanes
	var rows writer
	index := map[string]uint64{}
	kindOf := func(l lanes) uint64 {
		if l == nil {
			return 0
		}
		key := make([]byte, 0, 2*len(l))
		for _, lane := range l {
			key = append(key, byte(lane), byte(lane>>8))
		}
		if i, ok := index[string(key)]; ok {
			return i
		}
		kinds = append(kinds, slices.Clone(l))
		index[string(key)] = uint64(len(kinds))
		return uint64(len(kinds))
	}
	rows.uint(uint64(len(p.lanes)))
	last := uint64(0)
	for _, r := range p.lanes {
		rows.uint(r.edge - last)
		last = r.edge
		rows.uint(kindOf(r.lanes.forward))
		rows.uint(kindOf(r.lanes.backward))
	}
	var part writer
	part.uint(uint64(len(kinds)))
	for _, kind := range kinds {
		part.uint(uint64(len(kind)))
		for _, lane := range kind {
			part.uint(uint64(lane))
		}
	}
	return append(part, rows...)
}
