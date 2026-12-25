package osm

import (
	"math"
	"slices"
	"sync"
)

// Data is what one reading of a country's files gives.
type Data struct {
	Network *Network
	Places  Places
}

// Read goes through country files and keeps the streets and the places.
// workers is how many processor cores it may use.
//
// Several files are read as if they were one, for areas on a border: a road
// that crosses is in both, and counts once.
//
// Each file is read from the back: relations, then ways, then nodes. That way
// only the positions that turn out to be needed are ever in memory, a fraction
// of the hundred million a country file can hold.
func Read(paths []string, workers int) (*Data, error) {
	r := reader{workers: workers, network: &Network{}, passenger: map[int64]bool{}, wanted: map[int64]bool{}}
	for _, path := range paths {
		f, err := Open(path)
		if err != nil {
			return nil, err
		}
		defer f.Close()
		r.files = append(r.files, f)
	}
	for _, step := range []func(*File) error{r.readRelations, r.readWays} {
		for _, f := range r.files {
			if err := step(f); err != nil {
				return nil, err
			}
		}
	}
	r.dropFreight()
	r.collectNodes()
	for _, f := range r.files {
		if err := r.readNodes(f); err != nil {
			return nil, err
		}
	}
	r.linkRoads()
	return &Data{Network: r.network, Places: r.places()}, nil
}

type reader struct {
	files   []*File
	workers int
	network *Network

	// passenger is the track that a train, light rail or subway line runs on.
	passenger map[int64]bool
	// wanted are the ways that relations on the places list are made of.
	wanted map[int64]bool

	roadRefs []int64 // node numbers, until linkRoads turns them into indexes
	outlines []outline
	found    []element // nodes on the places list
}

// outline is a way or a relation that is, or is part of, a place: a shop's
// walls, a hospital's grounds. The place is put in the middle of it.
type outline struct {
	element
	nodes []int64
	ways  []int64 // of a relation
}

func text(tags tagSource) tagReader {
	return func(key string) string { return string(tags.get(key)) }
}

// ---- relations ---------------------------------------------------------------

var trainRoutes = setOf("train", "light_rail", "subway")

func (r *reader) readRelations(f *File) error {
	type part struct {
		track  []int64
		places []outline
		rules  []turnRule
	}
	known := r.knownOutlines('r')
	ruled := map[int64]bool{}
	for _, rule := range r.network.rules {
		ruled[rule.id] = true
	}
	return each(f, kindRelations, r.workers, func(b *block) (part, error) {
		var p part
		err := b.relations(func(id int64, tags tagSource, members func() ([]member, error)) error {
			tag := text(tags)
			if rules := rulesOf(id, tag); len(rules) > 0 {
				all, err := members()
				if err != nil {
					return err
				}
				for _, rule := range rules {
					if rule, ok := rule.withMembers(all); ok {
						p.rules = append(p.rules, rule)
					}
				}
				return nil
			}
			train, role := trainRoutes[tag("route")], roleOf(tag)
			if !train && role == noRole {
				return nil
			}
			all, err := members()
			if err != nil {
				return err
			}
			var ways, nodes []int64
			for _, m := range all {
				switch m.kind {
				case memberWay:
					ways = append(ways, m.id)
				case memberNode:
					nodes = append(nodes, m.id)
				}
			}
			if train {
				p.track = append(p.track, ways...)
			}
			if role != noRole {
				p.places = append(p.places, outline{element{kind: 'r', id: id, role: role, tags: tags.all()}, nodes, ways})
			}
			return nil
		})
		return p, err
	}, func(p part) {
		for _, rule := range p.rules {
			if !ruled[rule.id] {
				r.network.rules = append(r.network.rules, rule)
			}
		}
		for _, way := range p.track {
			r.passenger[way] = true
		}
		for _, o := range p.places {
			if known[o.id] {
				continue
			}
			r.outlines = append(r.outlines, o)
			for _, way := range o.ways {
				r.wanted[way] = true
			}
		}
	})
}

// knownOutlines are those an earlier file already gave.
func (r *reader) knownOutlines(kind byte) map[int64]bool {
	known := map[int64]bool{}
	for _, o := range r.outlines {
		if o.kind == kind {
			known[o.id] = true
		}
	}
	return known
}

// ---- ways --------------------------------------------------------------------

func (r *reader) readWays(f *File) error {
	type part struct {
		roads  []road
		refs   [][]int64
		places []outline
	}
	n := r.network
	known := r.knownOutlines('w')
	// Ways come in rising order, so an earlier file's roads can be searched.
	ends := r.endsOfFiles()
	inEarlier := func(id int64) bool {
		start := 0
		for _, end := range ends {
			if _, ok := slices.BinarySearchFunc(n.roads[start:end], id, func(r road, id int64) int {
				return int(max(-1, min(1, r.id-id)))
			}); ok {
				return true
			}
			start = end
		}
		return false
	}
	names := map[string]string{}
	return each(f, kindWays, r.workers, func(b *block) (part, error) {
		var p part
		err := b.ways(func(id int64, tags tagSource, refs func() ([]int64, error)) error {
			tag := text(tags)
			// Whether track carries passengers is decided in dropFreight:
			// the last file may be the one that tells.
			road, isRoad := roadOf(id, tag, true)
			role := roleOf(tag)
			if !isRoad && role == noRole && !r.wanted[id] {
				return nil
			}
			nodes, err := refs()
			if err != nil {
				return err
			}
			if isRoad {
				p.roads, p.refs = append(p.roads, road), append(p.refs, nodes)
			}
			if role != noRole || r.wanted[id] {
				o := outline{element: element{kind: 'w', id: id, role: role}, nodes: nodes}
				if role != noRole {
					o.tags = tags.all()
				}
				p.places = append(p.places, o)
			}
			return nil
		})
		return p, err
	}, func(p part) {
		for i, road := range p.roads {
			if inEarlier(road.id) {
				continue
			}
			// The same few thousand street names come back a million times.
			if name, ok := names[road.name]; ok {
				road.name = name
			} else {
				names[road.name] = road.name
			}
			n.roads = append(n.roads, road)
			n.start = append(n.start, uint32(len(r.roadRefs)))
			r.roadRefs = append(r.roadRefs, p.refs[i]...)
		}
		for _, o := range p.places {
			if !known[o.id] {
				r.outlines = append(r.outlines, o)
			}
		}
	})
}

// endsOfFiles tells where the roads of each file read so far end in the network.
func (r *reader) endsOfFiles() []int {
	roads := r.network.roads
	var ends []int
	for i := range roads {
		if i == len(roads)-1 || roads[i+1].id < roads[i].id {
			ends = append(ends, i+1)
		}
	}
	return ends
}

// dropFreight takes out the track no passenger line runs on. Where lines
// aren't mapped at all, every track stays.
func (r *reader) dropFreight() {
	n := r.network
	n.start = append(n.start, uint32(len(r.roadRefs)))
	served := false
	for _, road := range n.roads {
		if road.modes == rail && r.passenger[road.id] {
			served = true
			break
		}
	}
	if !served {
		return
	}
	roads, refs := 0, uint32(0)
	for i, road := range n.roads {
		if road.modes == rail && !r.passenger[road.id] {
			continue
		}
		from, to := n.start[i], n.start[i+1]
		n.roads[roads], n.start[roads] = road, refs
		copy(r.roadRefs[refs:], r.roadRefs[from:to])
		roads, refs = roads+1, refs+to-from
	}
	n.roads, r.roadRefs = n.roads[:roads], r.roadRefs[:refs]
	n.start = append(n.start[:roads], refs)
}

// ---- nodes -------------------------------------------------------------------

// collectNodes lists every node whose position is needed, in rising order.
func (r *reader) collectNodes() {
	n := r.network
	extra := 0
	for _, o := range r.outlines {
		extra += len(o.nodes)
	}
	ids := make([]int64, 0, len(r.roadRefs)+extra)
	ids = append(ids, r.roadRefs...)
	for _, o := range r.outlines {
		ids = append(ids, o.nodes...)
	}
	slices.Sort(ids)
	// A copy of the right size: most nodes were in there more than once.
	n.ids = slices.Clone(slices.Compact(ids))
	n.lat, n.lon = make([]int32, len(n.ids)), make([]int32, len(n.ids))
	for i := range n.lat {
		n.lat[i] = missing
	}
}

func (r *reader) readNodes(f *File) error {
	n := r.network
	type signAt struct {
		node uint32
		sign sign
	}
	type part struct {
		stations []station
		places   []element
		signs    []signAt
	}
	if n.signs == nil {
		n.signs = map[uint32]sign{}
	}
	known := map[int64]bool{}
	for _, e := range r.found {
		known[e.id] = true
	}
	seen := map[station]bool{}
	for _, s := range n.stations {
		seen[s] = true
	}
	return each(f, kindNodes, r.workers, func(b *block) (part, error) {
		var p part
		next, started := 0, false
		err := b.nodes(func(id int64, lat, lon int32, tags tagSource) {
			// Both lists rise, so they are walked side by side. Blocks hold
			// different nodes, so no two workers write to the same place.
			if !started {
				next, _ = slices.BinarySearch(n.ids, id)
				started = true
			}
			for next < len(n.ids) && n.ids[next] < id {
				next++
			}
			needed := next < len(n.ids) && n.ids[next] == id
			if needed {
				n.lat[next], n.lon[next] = lat, lon
			}
			if len(tags.keys) == 0 {
				return
			}
			tag := text(tags)
			if s := signOf(tag); s != 0 && needed {
				p.signs = append(p.signs, signAt{uint32(next), s})
			}
			if kind := tag("railway"); kind == "station" || kind == "halt" {
				if name := tag("name"); name != "" {
					p.stations = append(p.stations, station{lat, lon, name})
				}
			}
			if role := roleOf(tag); role != noRole {
				p.places = append(p.places, element{'n', id, role, tags.all(), degrees(lat), degrees(lon)})
			}
		})
		return p, err
	}, func(p part) {
		for _, s := range p.stations {
			if !seen[s] {
				n.stations = append(n.stations, s)
			}
		}
		for _, s := range p.signs {
			n.signs[s.node] = s.sign
		}
		for _, e := range p.places {
			if !known[e.id] {
				r.found = append(r.found, e)
			}
		}
	})
}

// linkRoads replaces the node numbers in roads by indexes, half the size and
// without a search each time.
func (r *reader) linkRoads() {
	n := r.network
	n.refs = make([]uint32, len(r.roadRefs))
	var running sync.WaitGroup
	size := len(n.refs)/r.workers + 1
	for from := 0; from < len(n.refs); from += size {
		to := min(from+size, len(n.refs))
		running.Go(func() {
			for i := from; i < to; i++ {
				index, _ := slices.BinarySearch(n.ids, r.roadRefs[i])
				n.refs[i] = uint32(index)
			}
		})
	}
	running.Wait()
	r.roadRefs = nil
}

// ---- places ------------------------------------------------------------------

// box is the smallest rectangle around some nodes.
type box struct{ south, west, north, east int32 }

func emptyBox() box { return box{math.MaxInt32, math.MaxInt32, math.MinInt32, math.MinInt32} }

func (b *box) join(o box) {
	b.south, b.west = min(b.south, o.south), min(b.west, o.west)
	b.north, b.east = max(b.north, o.north), max(b.east, o.east)
}

func (r *reader) boxOf(nodes []int64) box {
	n := r.network
	b := emptyBox()
	for _, id := range nodes {
		if i, ok := slices.BinarySearch(n.ids, id); ok && n.lat[i] != missing {
			b.join(box{n.lat[i], n.lon[i], n.lat[i], n.lon[i]})
		}
	}
	return b
}

// places puts every outline on the list in the middle of its rectangle, as
// Overpass does ("out center").
func (r *reader) places() Places {
	found := Places(r.found)
	boxes := map[int64]box{}
	// Relations are first in the list but need their ways' rectangles.
	for _, o := range r.outlines {
		if o.kind == 'w' && r.wanted[o.id] {
			boxes[o.id] = r.boxOf(o.nodes)
		}
	}
	for _, o := range r.outlines {
		if o.role == noRole {
			continue
		}
		b := r.boxOf(o.nodes)
		for _, way := range o.ways {
			if part, ok := boxes[way]; ok {
				b.join(part)
			}
		}
		if b.north < b.south {
			continue // nothing of it is in the file
		}
		o.lat, o.lon = (degrees(b.south)+degrees(b.north))/2, (degrees(b.west)+degrees(b.east))/2
		found = append(found, o.element)
	}
	return found
}
