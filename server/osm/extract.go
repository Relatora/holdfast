package osm

import (
	"encoding/json"
	"fmt"
	"math"
	"slices"
	"strings"
)

// Extract is a country or province that Geofabrik offers as a file of its own.
type Extract struct {
	ID  string
	URL string

	rings []ring
	area  float64 // in square degrees, corrected for latitude
}

type ring struct {
	points []point
	box    [4]float64 // west, south, east, north
}

type point struct{ x, y float64 }

// Extracts is Geofabrik's list, without the files that only repeat others.
type Extracts []*Extract

// ParseExtracts reads Geofabrik's index-v1.json.
//
// Kept are the smallest files: Kantō, not Japan. Some of those still only
// gather others ("dach" is Germany, Austria and Switzerland; "us-west" a dozen
// states). They would cost gigabytes for nothing, so a file that smaller ones
// cover for the most part is left out.
func ParseExtracts(raw []byte) (Extracts, error) {
	var index struct {
		Features []struct {
			Properties struct {
				ID     string            `json:"id"`
				Parent string            `json:"parent"`
				URLs   map[string]string `json:"urls"`
			} `json:"properties"`
			Geometry struct {
				Type        string          `json:"type"`
				Coordinates json.RawMessage `json:"coordinates"`
			} `json:"geometry"`
		} `json:"features"`
	}
	if err := json.Unmarshal(raw, &index); err != nil {
		return nil, fmt.Errorf("the list of country files: %w", err)
	}
	parents := map[string]bool{}
	for _, f := range index.Features {
		parents[f.Properties.Parent] = true
	}
	var all Extracts
	for _, f := range index.Features {
		url := f.Properties.URLs["pbf"]
		if parents[f.Properties.ID] || !strings.HasPrefix(url, "https://") {
			continue
		}
		var polygons [][][][2]float64
		var err error
		if f.Geometry.Type == "Polygon" {
			polygons = make([][][][2]float64, 1)
			err = json.Unmarshal(f.Geometry.Coordinates, &polygons[0])
		} else {
			err = json.Unmarshal(f.Geometry.Coordinates, &polygons)
		}
		if err != nil {
			return nil, fmt.Errorf("the outline of %s: %w", f.Properties.ID, err)
		}
		e := &Extract{ID: f.Properties.ID, URL: url}
		for _, polygon := range polygons {
			for i, points := range polygon {
				e.addRing(points, i > 0)
			}
		}
		all = append(all, e)
	}
	slices.SortStableFunc(all, func(a, b *Extract) int {
		switch {
		case a.area < b.area:
			return -1
		case a.area > b.area:
			return 1
		}
		return strings.Compare(a.ID, b.ID)
	})
	var kept Extracts
	for _, e := range all {
		if !kept.mostlyCover(e) {
			kept = append(kept, e)
		}
	}
	return kept, nil
}

func (e *Extract) addRing(points [][2]float64, hole bool) {
	r := ring{box: [4]float64{math.Inf(1), math.Inf(1), math.Inf(-1), math.Inf(-1)}}
	sum, south, north := 0.0, 90.0, -90.0
	for i, p := range points {
		q := points[(i+1)%len(points)]
		sum += p[0]*q[1] - q[0]*p[1]
		south, north = min(south, p[1]), max(north, p[1])
		r.points = append(r.points, point{p[0], p[1]})
		r.box = [4]float64{min(r.box[0], p[0]), min(r.box[1], p[1]), max(r.box[2], p[0]), max(r.box[3], p[1])}
	}
	area := math.Abs(sum) / 2 * math.Cos((south+north)/2*math.Pi/180)
	if hole {
		area = -area
	}
	e.area += area
	e.rings = append(e.rings, r)
}

// covers tells whether a point is in the file. A hole in a country is one more
// ring to cross, so counting crossings takes care of those too.
func (e *Extract) covers(lat, lon float64) bool {
	inside := false
	for _, r := range e.rings {
		if lon < r.box[0] || lon > r.box[2] || lat < r.box[1] || lat > r.box[3] {
			continue
		}
		last := r.points[len(r.points)-1]
		for _, p := range r.points {
			if (p.y > lat) != (last.y > lat) && lon < (last.x-p.x)*(lat-p.y)/(last.y-p.y)+p.x {
				inside = !inside
			}
			last = p
		}
	}
	return inside
}

// mostlyCover tells whether at least three quarters of e is in the others.
func (all Extracts) mostlyCover(e *Extract) bool {
	const steps = 20
	inside, covered := 0, 0
	for _, r := range e.rings {
		for i := range steps * steps {
			lon := r.box[0] + (r.box[2]-r.box[0])*(float64(i%steps)+.5)/steps
			lat := r.box[1] + (r.box[3]-r.box[1])*(float64(i/steps)+.5)/steps
			if !e.covers(lat, lon) {
				continue
			}
			inside++
			if slices.ContainsFunc(all, func(o *Extract) bool { return o.covers(lat, lon) }) {
				covered++
			}
		}
	}
	return inside > 0 && covered*4 >= inside*3
}

// For lists the files that together hold everything in a square, see Within.
func (all Extracts) For(s Square) Extracts {
	west, south, east, north := s.Bounds()
	return all.Within(Box{west, south, east, north})
}

// Within lists the files that together hold everything in an area no larger
// than a few squares, the one that holds most of it first. Nothing for open
// sea.
func (all Extracts) Within(area Box) Extracts {
	const steps = 48 // a point every kilometre or two
	west, south, east, north := area.West, area.South, area.East, area.North
	var near Extracts
	for _, e := range all {
		if slices.ContainsFunc(e.rings, func(r ring) bool {
			return r.box[0] <= east && r.box[2] >= west && r.box[1] <= north && r.box[3] >= south
		}) {
			near = append(near, e)
		}
	}
	// Each point with the files that have it.
	var left []map[*Extract]bool
	for i := range (steps + 1) * (steps + 1) {
		lon := west + (east-west)*float64(i%(steps+1))/steps
		lat := south + (north-south)*float64(i/(steps+1))/steps
		in := map[*Extract]bool{}
		for _, e := range near {
			if e.covers(lat, lon) {
				in[e] = true
			}
		}
		if len(in) > 0 {
			left = append(left, in)
		}
	}
	var chosen Extracts
	for len(left) > 0 {
		var best *Extract
		most := 0
		for _, e := range near { // the smaller one first, when equal
			count := 0
			for _, in := range left {
				if in[e] {
					count++
				}
			}
			if count > most {
				best, most = e, count
			}
		}
		chosen = append(chosen, best)
		left = slices.DeleteFunc(left, func(in map[*Extract]bool) bool { return in[best] })
	}
	return chosen
}
