package osm

import (
	"encoding/binary"
	"math"
	"slices"
)

// Network is every street, path and passenger line of what was read, before it
// is divided into squares.
type Network struct {
	roads []road
	// Road i runs through the nodes refs[start[i]:start[i+1]], which are
	// indexes into the slices below.
	start []uint32
	refs  []uint32

	ids      []int64 // OpenStreetMap's own, in rising order
	lat, lon []int32 // ten-millionths of a degree; missing when unknown

	stations []station

	// signs are the stop signs, traffic lights and railway crossings, by the
	// node they are at.
	signs map[uint32]sign
	arms  []uint8 // see countArms

	rules []turnRule // see turn.go
}

// missing is the latitude of a node that a way names but the file doesn't have.
const missing = math.MinInt32

type station struct {
	lat, lon int32
	name     string
}

func degrees(v int32) float64 { return float64(v) / 1e7 }

// micro is a position as the packs store it, in millionths of a degree.
// Halves go to the even neighbour, as in Python, so that both tools agree.
func micro(v int32) int64 { return int64(math.RoundToEven(degrees(v) * 1e6)) }

func (n *Network) metres(a, b uint32) float64 {
	return metres(degrees(n.lat[a]), degrees(n.lon[a]), degrees(n.lat[b]), degrees(n.lon[b]))
}

// nodesOf are a road's nodes in its direction of travel, without missing ones.
// The slice is only good until the next call with the same buffer.
func (n *Network) nodesOf(i int, buffer []uint32) []uint32 {
	buffer = buffer[:0]
	for _, node := range n.refs[n.start[i]:n.start[i+1]] {
		if n.lat[node] != missing {
			buffer = append(buffer, node)
		}
	}
	if n.roads[i].reversed {
		slices.Reverse(buffer)
	}
	return buffer
}

// junctions counts how often each node is used, up to 2. From 2 on it is a
// vertex: the end of a road, a node that roads share, a sign (see sign.go), or where
// a train stops.
// Between two of them a road is one edge however often it bends, which keeps
// the search fast and the file small.
func (n *Network) junctions() []uint8 {
	n.timeFerries()
	n.arms = n.countArms()
	usage := make([]uint8, len(n.lat))
	use := func(node uint32) { usage[node] = min(2, usage[node]+1) }
	var buffer []uint32
	for i := range n.roads {
		buffer = n.nodesOf(i, buffer)
		if len(buffer) < 2 {
			continue
		}
		signs := len(n.signs) > 0 && n.roads[i].modes&car != 0
		for _, node := range buffer {
			use(node)
			// A sign is a place to stop at, so it has to be a place.
			if signs && n.signs[node] != 0 {
				usage[node] = 2
			}
		}
		usage[buffer[0]], usage[buffer[len(buffer)-1]] = 2, 2
	}
	n.pinStations(usage)
	return usage
}

// stationReach is how far a track may be from a station whose trains it carries.
const stationReach = 400.0

// pinStations makes the nearest node of every track that passes a station a
// vertex. Tracks run for kilometres between junctions, so a station is rarely
// near one, and two lines can share a station without sharing track (Ottawa's
// Bayview). Stations without a track nearby, closed or for buses, are dropped.
func (n *Network) pinStations(usage []uint8) {
	// Track nodes by cell, so that a station only looks at those around it.
	const cell = 100_000 // ten-millionths of a degree, about a kilometre
	type spot struct{ road, node uint32 }
	type key struct{ lat, lon int32 }
	keyOf := func(lat, lon int32) key {
		return key{int32(math.Floor(float64(lat) / cell)), int32(math.Floor(float64(lon) / cell))}
	}
	spots := map[key][]spot{}
	var buffer []uint32
	for i, r := range n.roads {
		if r.modes != rail {
			continue
		}
		if buffer = n.nodesOf(i, buffer); len(buffer) < 2 {
			continue
		}
		for _, node := range buffer {
			k := keyOf(n.lat[node], n.lon[node])
			spots[k] = append(spots[k], spot{uint32(i), node})
		}
	}
	kept := n.stations[:0]
	for _, s := range n.stations {
		type nearest struct {
			node   uint32
			metres float64
		}
		best := map[uint32]nearest{}
		at := keyOf(s.lat, s.lon)
		// A degree of longitude shrinks towards the poles.
		wide := int32(math.Ceil(stationReach / (111_000 * max(0.05, math.Cos(degrees(s.lat)*math.Pi/180))) * 1e7 / cell))
		for y := at.lat - 1; y <= at.lat+1; y++ {
			for x := at.lon - wide; x <= at.lon+wide; x++ {
				for _, p := range spots[key{y, x}] {
					m := metres(degrees(s.lat), degrees(s.lon), degrees(n.lat[p.node]), degrees(n.lon[p.node]))
					if b, ok := best[p.road]; m < stationReach && (!ok || m < b.metres) {
						best[p.road] = nearest{p.node, m}
					}
				}
			}
		}
		for _, b := range best {
			usage[b.node] = 2
		}
		if len(best) > 0 {
			kept = append(kept, s)
		}
	}
	n.stations = kept
}

// edge is a stretch of road between two vertices.
type edge struct {
	road  int
	nodes []uint32 // from vertex to vertex; only good during the call
	// length in metres.
	length float64
	flags  uint16
	lanes  *roadLanes // nil when they aren't known
}

// edges calls visit for every stretch of road, always in the same order.
func (n *Network) edges(usage []uint8, visit func(edge)) {
	var buffer []uint32
	landings, roundabouts := n.landings(), n.roundabouts()
	for i := range n.roads {
		buffer = n.nodesOf(i, buffer)
		if len(buffer) < 2 {
			continue
		}
		start, length := 0, 0.0
		for j := 1; j < len(buffer); j++ {
			length += n.metres(buffer[j-1], buffer[j])
			if j < len(buffer)-1 && usage[buffer[j]] < 2 {
				continue
			}
			if length > 0 {
				e := edge{road: i, nodes: buffer[start : j+1], length: length, flags: n.roads[i].flags | n.signFlags(i, buffer, start, j)}
				if n.atLanding(e, landings) {
					e.flags |= byFerry
				}
				e.lanes = n.lanesAt(e, roundabouts)
				visit(e)
			}
			start, length = j, 0
		}
	}
}

// squareOf is the square an edge belongs to: the one its middle lies in.
func (n *Network) squareOf(e edge) Square {
	left := e.length / 2
	for i := 1; i < len(e.nodes); i++ {
		a, b := e.nodes[i-1], e.nodes[i]
		if m := n.metres(a, b); m < left {
			left -= m
		} else {
			part := 0.0
			if m > 0 {
				part = left / m
			}
			lat, lon := degrees(n.lat[a]), degrees(n.lon[a])
			return SquareAt(lat+(degrees(n.lat[b])-lat)*part, lon+(degrees(n.lon[b])-lon)*part)
		}
	}
	last := e.nodes[len(e.nodes)-1]
	return SquareAt(degrees(n.lat[last]), degrees(n.lon[last]))
}

// Routes divides the network into packs, one for each wanted square, also for
// those without a single street.
//
// Where a street crosses from one square into the next, both packs have the
// junction the crossing stretch ends at, marked with its OpenStreetMap number.
// That is how the app joins squares, also when they were built weeks apart.
func (n *Network) Routes(wanted []Square) map[Square][]byte {
	usage := n.junctions()

	turns, _ := n.turns(usage)

	// Which square each edge is in, and which vertices have edges in several.
	const nowhere = math.MaxUint32
	number := func(s Square) uint32 { return uint32(s.X)<<16 | uint32(s.Y) }
	var squareOf []uint32
	first := make([]uint32, len(n.lat))
	for i := range first {
		first[i] = nowhere
	}
	shared := make([]bool, len(n.lat))
	n.edges(usage, func(e edge) {
		s := number(n.squareOf(e))
		squareOf = append(squareOf, s)
		for _, node := range []uint32{e.nodes[0], e.nodes[len(e.nodes)-1]} {
			if first[node] == nowhere {
				first[node] = s
			} else if first[node] != s {
				shared[node] = true
			}
		}
	})

	packs := map[uint32]*pack{}
	for _, s := range wanted {
		packs[number(s)] = newPack()
	}
	next := 0
	n.edges(usage, func(e edge) {
		if p := packs[squareOf[next]]; p != nil {
			p.add(n, e, turns[next])
		}
		next++
	})
	for _, s := range n.stations {
		if p := packs[number(SquareAt(degrees(s.lat), degrees(s.lon)))]; p != nil {
			p.stations = append(p.stations, s)
		}
	}
	out := make(map[Square][]byte, len(wanted))
	for _, s := range wanted {
		out[s] = packs[number(s)].encode(n, shared)
	}
	return out
}

// Box is an area on the map, in degrees.
type Box struct{ West, South, East, North float64 }

func (b Box) holds(lat, lon int32) bool { return b.Holds(degrees(lat), degrees(lon)) }

// Holds tells whether a place is in the area.
func (b Box) Holds(lat, lon float64) bool {
	return lat >= b.South && lat <= b.North && lon >= b.West && lon <= b.East
}

// Whole is the network as a single pack, what tool/build_routing.py writes.
func (n *Network) Whole() []byte { return n.Within(Box{-180, -90, 180, 90}) }

// Within is every street that comes into an area, from one end to the other, as a
// single pack: a city map's.
func (n *Network) Within(area Box) []byte {
	usage := n.junctions()
	turns, _ := n.turns(usage)
	inside := make([]bool, len(n.roads))
	for i := range n.roads {
		inside[i] = slices.ContainsFunc(n.refs[n.start[i]:n.start[i+1]], func(node uint32) bool {
			return n.lat[node] != missing && area.holds(n.lat[node], n.lon[node])
		})
	}
	p := newPack()
	next := 0
	n.edges(usage, func(e edge) {
		if inside[e.road] {
			p.add(n, e, turns[next])
		}
		next++
	})
	for _, s := range n.stations {
		if area.holds(s.lat, s.lon) {
			p.stations = append(p.stations, s)
		}
	}
	return p.encode(n, nil)
}

// ---- the pack ----------------------------------------------------------------

// pack collects one file's streets. lib/routing/routing_graph.dart reads it;
// the format is described in tool/build_routing.py. Version 2 adds, at the
// end, the vertices shared with other squares:
//
//	count, then (vertex index, zigzag node number)...   # both as the difference
//	                                                    # from the one before
//
// Both can go on with more parts, each its number, its length in bytes and its
// content: the forbidden turns (see turn.go), the lanes (see lane.go) and, always
// last, the English names (see english.go).
type pack struct {
	names    []string
	nameOf   map[string]uint64
	english  map[uint64][]string
	vertices []uint32
	vertexOf map[uint32]uint64
	count    uint64 // of edges
	edges    writer
	stations []station
	turns    []turn
	lanes    []laneRow
	shape    []int
}

func newPack() *pack {
	return &pack{nameOf: map[string]uint64{}, english: map[uint64][]string{}, vertexOf: map[uint32]uint64{}}
}

func (p *pack) vertex(node uint32) uint64 {
	v, ok := p.vertexOf[node]
	if !ok {
		v = uint64(len(p.vertices))
		p.vertexOf[node] = v
		p.vertices = append(p.vertices, node)
	}
	return v
}

// add puts in an edge, and the forbidden turns that begin on it.
func (p *pack) add(n *Network, e edge, turns []turn) {
	p.turns = append(p.turns, turns...)
	r := n.roads[e.road]
	name := uint64(0) // none
	if r.name != "" {
		var ok bool
		if name, ok = p.nameOf[r.name]; !ok {
			p.names = append(p.names, r.name)
			name = uint64(len(p.names))
			p.nameOf[r.name] = name
		}
		p.called(name, r.english)
	}
	from, to := e.nodes[0], e.nodes[len(e.nodes)-1]
	p.shape = n.simplify(e.nodes, p.shape[:0])
	if e.lanes != nil {
		p.lanes = append(p.lanes, laneRow{p.count, e.lanes})
	}
	p.count++
	for _, value := range []uint64{
		p.vertex(from), p.vertex(to), uint64(math.RoundToEven(e.length * 10)),
		uint64(r.modes), uint64(e.flags), uint64(r.class), uint64(r.speed), name, uint64(len(p.shape)),
	} {
		p.edges.uint(value)
	}
	lat, lon := micro(n.lat[from]), micro(n.lon[from])
	for _, i := range p.shape {
		node := e.nodes[i]
		y, x := micro(n.lat[node]), micro(n.lon[node])
		p.edges.sint(y - lat)
		p.edges.sint(x - lon)
		lat, lon = y, x
	}
}

func (p *pack) encode(n *Network, shared []bool) []byte {
	w := writer("HFRT")
	if shared == nil {
		w.uint(1)
	} else {
		w.uint(2)
	}
	w.uint(uint64(len(p.names)))
	for _, name := range p.names {
		w.text(name)
	}
	w.uint(uint64(len(p.vertices)))
	var lat, lon int64
	for _, node := range p.vertices {
		y, x := micro(n.lat[node]), micro(n.lon[node])
		w.sint(y - lat)
		w.sint(x - lon)
		lat, lon = y, x
	}
	w.uint(p.count)
	w = append(w, p.edges...)
	w.uint(uint64(len(p.stations)))
	for _, s := range p.stations {
		w.sint(micro(s.lat))
		w.sint(micro(s.lon))
		w.text(s.name)
	}
	if shared != nil {
		p.joins(n, shared, &w)
	}
	if part := p.turnsPart(n); part != nil {
		w.uint(partTurns)
		w.uint(uint64(len(part)))
		w = append(w, part...)
	}
	if part := p.lanesPart(); part != nil {
		w.uint(partLanes)
		w.uint(uint64(len(part)))
		w = append(w, part...)
	}
	if part := p.englishPart(); part != nil {
		w.uint(partEnglish)
		w.uint(uint64(len(part)))
		w = append(w, part...)
	}
	return w
}

// joins writes the vertices shared with other squares.
func (p *pack) joins(n *Network, shared []bool, w *writer) {
	var joins []int
	for i, node := range p.vertices {
		if shared[node] {
			joins = append(joins, i)
		}
	}
	w.uint(uint64(len(joins)))
	last, id := 0, int64(0)
	for _, i := range joins {
		w.uint(uint64(i - last))
		w.sint(n.ids[p.vertices[i]] - id)
		last, id = i, n.ids[p.vertices[i]]
	}
}

// writer builds a row of variable-length numbers.
type writer []byte

func (w *writer) uint(v uint64) { *w = binary.AppendUvarint(*w, v) }

func (w *writer) sint(v int64) { w.uint(uint64(v<<1) ^ uint64(v>>63)) }

func (w *writer) text(s string) {
	w.uint(uint64(len(s)))
	*w = append(*w, s...)
}

// tolerance: bends closer than this to the straight line between their
// neighbours are left out. It can't be seen at street level and halves the file.
const tolerance = 2.5

// simplify appends the places in nodes of the bends worth keeping, without the
// two ends (Douglas and Peucker's method, on a plane laid at the first node).
func (n *Network) simplify(nodes []uint32, keep []int) []int {
	if len(nodes) < 3 {
		return keep
	}
	across := 111320 * math.Cos(degrees(n.lat[nodes[0]])*math.Pi/180)
	at := func(i int) (x, y float64) {
		return degrees(n.lon[nodes[i]]) * across, degrees(n.lat[nodes[i]]) * 110540
	}
	var split func(first, last int)
	split = func(first, last int) {
		ax, ay := at(first)
		bx, by := at(last)
		dx, dy := bx-ax, by-ay
		length := math.Hypot(dx, dy)
		if length == 0 {
			length = 1e-9
		}
		worst, which := 0.0, -1
		for i := first + 1; i < last; i++ {
			px, py := at(i)
			if d := math.Abs(dy*px-dx*py+bx*ay-by*ax) / length; d > worst {
				worst, which = d, i
			}
		}
		if worst > tolerance {
			split(first, which)
			keep = append(keep, which)
			split(which, last)
		}
	}
	split(0, len(nodes)-1)
	return keep
}
