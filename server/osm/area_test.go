package osm

import (
	"math"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"
)

// TestArea makes the streets and places of a real area, to measure it:
//
//	AREA=35.68,139.76,100 AREA_FILES=kanto.osm.pbf,chubu.osm.pbf AREA_OUT=out \
//	    GOMAXPROCS=2 go test ./osm -run TestArea -v
func TestArea(t *testing.T) {
	where, files, out := os.Getenv("AREA"), os.Getenv("AREA_FILES"), os.Getenv("AREA_OUT")
	if where == "" || files == "" || out == "" {
		t.Skip("only with AREA, AREA_FILES and AREA_OUT")
	}
	var circle [3]float64
	for i, part := range strings.SplitN(where, ",", 3) {
		circle[i], _ = strconv.ParseFloat(part, 64)
	}
	squares := SquaresAround(circle[0], circle[1], circle[2])
	started := time.Now()
	data, err := Read(strings.Split(files, ","), runtime.GOMAXPROCS(0))
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("read in %s: %d roads, %d nodes, %d places", time.Since(started).Round(time.Second),
		len(data.Network.roads), len(data.Network.ids), len(data.Places))
	started = time.Now()
	var ids []string
	for _, s := range squares {
		ids = append(ids, s.ID())
	}
	places := data.Places.Divide(ids, "", func(lat, lon float64) string { return SquareAt(lat, lon).ID() })
	t.Logf("places divided in %s", time.Since(started).Round(time.Second))
	started = time.Now()
	routes := data.Network.Routes(squares)
	t.Logf("streets divided in %s", time.Since(started).Round(time.Second))
	streetBytes, placeBytes := 0, 0
	for _, s := range squares {
		pack := places[s.ID()]
		raw, err := pack.Encode()
		if err != nil {
			t.Fatal(err)
		}
		streetBytes, placeBytes = streetBytes+len(routes[s]), placeBytes+len(raw)
		t.Logf("%s: streets %.1f MB, places %.1f MB (%d, and %d to park)", s.ID(),
			float64(len(routes[s]))/1e6, float64(len(raw))/1e6, len(pack.Pois), len(pack.Parking))
		for name, content := range map[string][]byte{".routing.bin": routes[s], ".pois.json": raw} {
			if err := os.WriteFile(filepath.Join(out, s.ID()+name), content, 0o644); err != nil {
				t.Fatal(err)
			}
		}
	}
	t.Logf("together: streets %.1f MB, places %.1f MB", float64(streetBytes)/1e6, float64(placeBytes)/1e6)
}

// graph is a network to search, however it was put together.
type graph struct {
	nodes map[int64]int32 // OpenStreetMap or made-up number to index
	next  [][]arc
}

type arc struct {
	to         int32
	decimetres int32
}

func (g *graph) node(id int64) int32 {
	i, ok := g.nodes[id]
	if !ok {
		i = int32(len(g.next))
		g.nodes[id] = i
		g.next = append(g.next, nil)
	}
	return i
}

func (g *graph) link(a, b int64, decimetres uint64) {
	i, j := g.node(a), g.node(b)
	g.next[i] = append(g.next[i], arc{j, int32(decimetres)})
	g.next[j] = append(g.next[j], arc{i, int32(decimetres)})
}

// distance is the shortest way in decimetres, or -1.
func (g *graph) distance(from, to int64) int64 {
	a, okA := g.nodes[from]
	b, okB := g.nodes[to]
	if !okA || !okB {
		return -1
	}
	type stop struct {
		at   int32
		cost int64
	}
	best := make([]int64, len(g.next))
	for i := range best {
		best[i] = -1
	}
	queue := []stop{{a, 0}}
	for len(queue) > 0 {
		s := queue[0]
		last := len(queue) - 1
		queue[0], queue = queue[last], queue[:last]
		for i := 0; ; {
			child := 2*i + 1
			if child >= len(queue) {
				break
			}
			if child+1 < len(queue) && queue[child+1].cost < queue[child].cost {
				child++
			}
			if queue[i].cost <= queue[child].cost {
				break
			}
			queue[i], queue[child] = queue[child], queue[i]
			i = child
		}
		if best[s.at] >= 0 {
			continue
		}
		best[s.at] = s.cost
		if s.at == b {
			return s.cost
		}
		for _, n := range g.next[s.at] {
			if best[n.to] >= 0 {
				continue
			}
			queue = append(queue, stop{n.to, s.cost + int64(n.decimetres)})
			for i := len(queue) - 1; i > 0 && queue[(i-1)/2].cost > queue[i].cost; i = (i - 1) / 2 {
				queue[i], queue[(i-1)/2] = queue[(i-1)/2], queue[i]
			}
		}
	}
	return -1
}

// TestAreaRoutes measures 20 ways across the squares TestArea wrote, joined as
// the app joins them, against the same streets before they were divided. It
// takes the same settings.
func TestAreaRoutes(t *testing.T) {
	where, files, out := os.Getenv("AREA"), os.Getenv("AREA_FILES"), os.Getenv("AREA_OUT")
	if where == "" || files == "" || out == "" {
		t.Skip("only with AREA, AREA_FILES and AREA_OUT")
	}
	var circle [3]float64
	for i, part := range strings.SplitN(where, ",", 3) {
		circle[i], _ = strconv.ParseFloat(part, 64)
	}
	squares := SquaresAround(circle[0], circle[1], circle[2])
	data, err := Read(strings.Split(files, ","), runtime.GOMAXPROCS(0))
	if err != nil {
		t.Fatal(err)
	}
	n := data.Network
	whole := &graph{nodes: map[int64]int32{}}
	usage := n.junctions()
	wanted := map[Square]bool{}
	for _, s := range squares {
		wanted[s] = true
	}
	unknown, edges := 0, 0
	for _, lat := range n.lat {
		if lat == missing {
			unknown++
		}
	}
	// The ends of the ways to try: far apart, in different squares.
	ends := map[Square][]int64{}
	n.edges(usage, func(e edge) {
		if n.roads[e.road].modes&car == 0 {
			return
		}
		if s := n.squareOf(e); wanted[s] {
			edges++
			a, b := n.ids[e.nodes[0]], n.ids[e.nodes[len(e.nodes)-1]]
			whole.link(a, b, uint64(math.RoundToEven(e.length*10)))
			if n.roads[e.road].class < 5 && edges%997 == 0 {
				ends[s] = append(ends[s], a)
			}
		}
	})
	position := map[int64][2]int64{}
	for _, list := range ends {
		for _, id := range list {
			i, _ := slices.BinarySearch(n.ids, id)
			position[id] = [2]int64{micro(n.lat[i]), micro(n.lon[i])}
		}
	}
	data, n, usage = nil, nil, nil
	runtime.GC()

	joined := &graph{nodes: map[int64]int32{}}
	byPlace := map[[2]int64]int64{} // to find the ends again
	made := int64(-1)
	joins := 0
	for _, s := range squares {
		raw, err := os.ReadFile(filepath.Join(out, s.ID()+".routing.bin"))
		if err != nil {
			t.Fatal(err)
		}
		d := decode(t, raw)
		joins += len(d.joins)
		// A junction that only this square has gets a number of its own.
		numbers := make([]int64, len(d.vertices))
		for i, at := range d.vertices {
			if id, ok := d.joinAt[i]; ok {
				numbers[i] = id
			} else {
				numbers[i] = made
				made--
			}
			byPlace[at] = numbers[i]
		}
		for i, e := range d.edges {
			if d.modes[i]&car != 0 {
				joined.link(numbers[e[0]], numbers[e[1]], d.lengths[i])
			}
		}
	}
	t.Logf("%d stretches for cars, %d junctions whole and %d joined, %d shared; %d nodes missing from the files",
		edges, len(whole.next), len(joined.next), joins, unknown)
	if len(whole.next) != len(joined.next) {
		t.Errorf("the squares don't join up")
	}
	tried, crossed := 0, 0
	for i := 0; tried < 20 && i < 400; i++ {
		s1, s2 := squares[i%len(squares)], squares[(i*5+3)%len(squares)]
		if s1 == s2 || len(ends[s1]) == 0 || len(ends[s2]) == 0 {
			continue
		}
		a, b := ends[s1][i%len(ends[s1])], ends[s2][(i*7)%len(ends[s2])]
		want := whole.distance(a, b)
		got := joined.distance(byPlace[position[a]], byPlace[position[b]])
		tried++
		if want >= 0 {
			crossed++
		}
		if got != want {
			t.Errorf("%s to %s: %d dm joined, %d whole", s1.ID(), s2.ID(), got, want)
		} else if tried%4 == 0 {
			t.Logf("%s to %s: %.1f km both ways", s1.ID(), s2.ID(), float64(want)/1e4)
		}
	}
	t.Logf("%d ways tried, %d connected", tried, crossed)
}
