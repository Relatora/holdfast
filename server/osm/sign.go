package osm

// Stop signs, traffic lights and railway crossings. OpenStreetMap has them as
// places on the road: some before the junction, for those who come that way,
// others on the junction itself, for everybody. A crossing is where the road
// meets the track, and for everybody too. In the packs each is at the end of the
// stretch that leads up to it, for those who drive it in that direction.
//
// Many a junction has its lights only on the crossings for people on foot
// around it, and a crossing between two junctions can have lights of its own.
// Those are lights for drivers as well. Where the junction has them too, or
// there is a crossing on either side of it, the app makes one of them.

// sign is what stands at a node, and for whom.
type sign uint8

const (
	stopSign sign = 1 << iota
	trafficLight
	railCrossing
	facesForward  // it is for those who travel as the road is drawn
	facesBackward // for those who come the other way
	everyWay      // a stop from all sides
)

// signOf reads a node's tags; 0 when it is none of them.
func signOf(tag tagReader) sign {
	if tag("railway") == "level_crossing" {
		return railCrossing
	}
	direction := tag("direction")
	var s sign
	switch tag("highway") {
	case "stop":
		s = stopSign
		if tag("stop") == "all" {
			s |= everyWay
		}
	case "traffic_signals":
		s = trafficLight
		if own := tag("traffic_signals:direction"); own != "" {
			direction = own
		}
	case "crossing":
		if !crossingHasLights(tag) {
			return 0
		}
		// Whoever drives there stops, from either side. A direction, if there
		// is one, is that of the people crossing.
		s, direction = trafficLight, ""
	default:
		return 0
	}
	switch direction {
	case "forward":
		s |= facesForward
	case "backward":
		s |= facesBackward
	case "both", "all":
		s |= facesForward | facesBackward
	}
	return s
}

// crossingHasLights is whether a crossing for people on foot has lights. There
// is an older way to say so and a newer one, which wins.
func crossingHasLights(tag tagReader) bool {
	switch tag("crossing:signals") {
	case "":
		return tag("crossing") == "traffic_signals"
	case "no":
		return false
	}
	return true
}

// countArms counts how many ways a car can leave each node by, up to 3: from there
// on it is a junction. Only needed where there are signs.
func (n *Network) countArms() []uint8 {
	if len(n.signs) == 0 {
		return nil
	}
	arms := make([]uint8, len(n.lat))
	var buffer []uint32
	for i, r := range n.roads {
		if r.modes&car == 0 {
			continue
		}
		buffer = n.nodesOf(i, buffer)
		if len(buffer) < 2 {
			continue
		}
		for j, node := range buffer {
			more := uint8(2)
			if j == 0 || j == len(buffer)-1 {
				more = 1
			}
			arms[node] = min(3, arms[node]+more)
		}
	}
	return arms
}

// faces tells for whom the sign at nodes[at] is, of those who drive along
// road i one way (ahead) and the other (back).
func (n *Network) faces(i int, nodes []uint32, at int) (s sign, ahead, back bool) {
	s = n.signs[nodes[at]]
	r := n.roads[i]
	if s == 0 || r.modes&car == 0 {
		return 0, false, false
	}
	ahead, back = s&facesForward != 0, s&facesBackward != 0
	if r.reversed {
		ahead, back = back, ahead
	}
	switch {
	case n.arms[nodes[at]] >= 3:
		// On the junction: which of the roads a direction is about, nobody
		// can tell. Lights are for all of them, and so is a railway; a stop
		// only if it says so.
		all := s&(trafficLight|railCrossing) != 0 || s&everyWay != 0 || ahead && back
		ahead, back = all, all
	case ahead || back:
	case s&(trafficLight|railCrossing) != 0:
		ahead, back = true, true
	case r.flags&carOneway != 0:
		ahead = true
	default:
		// A stop sign stands right before the junction it is for.
		toNext, toLast := n.toJunction(nodes, at, 1), n.toJunction(nodes, at, -1)
		ahead, back = toNext < toLast, toLast < toNext
	}
	if r.flags&carOneway != 0 {
		back = false
	}
	return s, ahead, back
}

// noJunction is further than any road is long.
const noJunction = 1e9

// toJunction is how far it is from nodes[at] to the first junction that way.
func (n *Network) toJunction(nodes []uint32, at, step int) float64 {
	metres := 0.0
	for j := at + step; j >= 0 && j < len(nodes); j += step {
		metres += n.metres(nodes[j-step], nodes[j])
		if n.arms[nodes[j]] >= 3 {
			return metres
		}
	}
	return noJunction
}

// signFlags are an edge's flags for the signs at both of its ends: nodes[from]
// and nodes[to] of road i.
func (n *Network) signFlags(i int, nodes []uint32, from, to int) (flags uint16) {
	if len(n.signs) == 0 {
		return 0
	}
	if s, ahead, _ := n.faces(i, nodes, to); ahead {
		flags |= s.either(stopAtEnd, lightAtEnd, railAtEnd)
	}
	if s, _, back := n.faces(i, nodes, from); back {
		flags |= s.either(stopAtStart, lightAtStart, railAtStart)
	}
	return flags
}

// either picks the flag for this kind of sign.
func (s sign) either(stop, light, rail uint16) uint16 {
	switch {
	case s&railCrossing != 0:
		return rail
	case s&trafficLight != 0:
		return light
	}
	return stop
}
