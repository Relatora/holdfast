package osm

import (
	"encoding/json"
	"math"
	"os"
	"slices"
	"testing"
)

// The Python tools and this package have to give the same result for the same
// data. The data is what the Overpass servers answer, which the Python tools
// read; here it only serves to compare.

type overpassElement struct {
	Type   string  `json:"type"`
	ID     int64   `json:"id"`
	Lat    float64 `json:"lat"`
	Lon    float64 `json:"lon"`
	Nodes  []int64 `json:"nodes"`
	Tags   Tags    `json:"tags"`
	Center *struct {
		Lat float64 `json:"lat"`
		Lon float64 `json:"lon"`
	} `json:"center"`
}

func readOverpass(t *testing.T, path string) []overpassElement {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var answer struct {
		Elements []overpassElement `json:"elements"`
	}
	if err := json.Unmarshal(raw, &answer); err != nil {
		t.Fatal(err)
	}
	return answer.Elements
}

func fixed(degrees float64) int32 { return int32(math.Round(degrees * 1e7)) }

// networkOf is what Read does, for an answer to build_routing.py's query.
func networkOf(elements []overpassElement) *Network {
	r := reader{workers: 2, network: &Network{}, passenger: map[int64]bool{}}
	n := r.network
	for _, e := range elements {
		if e.Type == "way" && e.Nodes == nil {
			r.passenger[e.ID] = true // the last part of the answer
		}
	}
	for _, e := range elements {
		if e.Type != "way" || e.Nodes == nil {
			continue
		}
		if road, ok := roadOf(e.ID, func(key string) string { return e.Tags[key] }, true); ok {
			n.roads, n.start = append(n.roads, road), append(n.start, uint32(len(r.roadRefs)))
			r.roadRefs = append(r.roadRefs, e.Nodes...)
		}
	}
	r.dropFreight()
	r.collectNodes()
	for _, e := range elements {
		if e.Type != "node" {
			continue
		}
		if i, ok := slices.BinarySearch(n.ids, e.ID); ok {
			n.lat[i], n.lon[i] = fixed(e.Lat), fixed(e.Lon)
			if s := signOf(func(key string) string { return e.Tags[key] }); s != 0 {
				if n.signs == nil {
					n.signs = map[uint32]sign{}
				}
				n.signs[uint32(i)] = s
			}
		}
		if kind := e.Tags["railway"]; (kind == "station" || kind == "halt") && e.Tags["name"] != "" {
			n.stations = append(n.stations, station{fixed(e.Lat), fixed(e.Lon), e.Tags["name"]})
		}
	}
	r.linkRoads()
	return n
}

// placesOf is the same for an answer to import_pois.py's queries.
func placesOf(elements []overpassElement) Places {
	var found Places
	for _, e := range elements {
		role := roleOf(func(key string) string { return e.Tags[key] })
		if role == noRole {
			continue
		}
		lat, lon := e.Lat, e.Lon
		if e.Center != nil {
			lat, lon = e.Center.Lat, e.Center.Lon
		}
		found = append(found, element{e.Type[0], e.ID, role, e.Tags, lat, lon})
	}
	return found
}

// TestCompare writes what this package makes of any answer, for comparing with
// the Python tools on whole cities:
//
//	COMPARE_ELEMENTS=toronto.json COMPARE_OUT=toronto.go.bin go test ./osm -run TestCompare
func TestCompare(t *testing.T) {
	in, out := os.Getenv("COMPARE_ELEMENTS"), os.Getenv("COMPARE_OUT")
	if in == "" || out == "" {
		t.Skip("only with COMPARE_ELEMENTS and COMPARE_OUT")
	}
	if err := os.WriteFile(out, networkOf(readOverpass(t, in)).Whole(), 0o644); err != nil {
		t.Fatal(err)
	}
}

// TestComparePlaces does the same for the places, from an answer to both of
// import_pois.py's queries.
func TestComparePlaces(t *testing.T) {
	in, out := os.Getenv("COMPARE_PLACES"), os.Getenv("COMPARE_OUT")
	if in == "" || out == "" {
		t.Skip("only with COMPARE_PLACES and COMPARE_OUT")
	}
	packs := placesOf(readOverpass(t, in)).Divide([]string{"all"}, "", func(_, _ float64) string { return "all" })
	raw, err := packs["all"].Encode()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(out, raw, 0o644); err != nil {
		t.Fatal(err)
	}
}
