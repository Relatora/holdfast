package main

// Roadworks and closed roads, from the agencies that put up the barriers.
//
// In the United States they publish them in one format, the Work Zone Data
// Exchange (WZDx); British Columbia has Open511. What is in there is not
// always what it says. Only what a driver would really meet gets through:
//
//   - The feed has to say that lanes are closed. Many list every project they
//     have, with "unknown" for what it means on the road.
//   - A closed ramp is listed under the highway it leaves. The highway is
//     open, so ramps are left out.
//   - It has to be drawn along the road. Of two points it can't be told which
//     road runs between them; Maryland has nothing else.
//
// These are not reports: nobody votes on them, and a phone has no use for the
// thousands that aren't on its way. So they stay out of the log, and are
// asked for by squares of one degree, as the speeds are.
//
// Ontario, Alberta and others with the same software want a key, and Austin
// publishes digging permits, which say nothing about today.

import (
	"context"
	"fmt"
	"log"
	"math"
	"net/http"
	"slices"
	"strings"
	"sync"
	"time"
)

const (
	wzdxLicense = "https://creativecommons.org/publicdomain/zero/1.0"

	// workRefresh is how often a feed is read while somebody asks about the
	// area, and workIdle otherwise. Some are megabytes.
	workRefresh = 30 * time.Minute
	workIdle    = 12 * time.Hour
	// workAsked is how long having been asked counts.
	workAsked = time.Hour

	// workKept is how long the last answer of a feed that has stopped
	// answering is believed.
	workKept = 24 * time.Hour

	// workStep is the least distance in metres between two points of a line.
	workStep = 15
	// workStroke is the longest line of only two points that is taken for a
	// road, and not for a stroke from one end of the works to the other.
	workStroke = 500
)

// RoadWork is a stretch of road that is closed, or has less room than usual.
type RoadWork struct {
	Closed bool `json:"closed,omitempty"`
	// Both ways; otherwise the line runs the way the traffic does.
	Both bool         `json:"both,omitempty"`
	Line [][2]float64 `json:"line"` // latitude, longitude
	By   string       `json:"by"`
	To   *time.Time   `json:"to,omitempty"` // when it ends, if that is known

	from time.Time
}

func (w *RoadWork) now(t time.Time) bool {
	return !t.Before(w.from) && (w.To == nil || t.Before(*w.To))
}

// roadFeed is one agency's list.
type roadFeed struct {
	by   string // who says so, for people
	url  string
	read func(ctx context.Context, client *http.Client, f *roadFeed) ([]RoadWork, error)

	works map[string][]*RoadWork // by square
	at    time.Time              // when that was read
	tried time.Time
	asked time.Time
}

func roadFeeds() []*roadFeed {
	return []*roadFeed{
		{by: "DriveBC", url: "https://api.open511.gov.bc.ca/events?format=json&status=ACTIVE&limit=500", read: readOpen511},
		{by: "Minnesota DOT", url: "https://mn.carsprogram.org/carsapi_v1/api/wzdx", read: readWZDx},
		{by: "Wisconsin DOT", url: "https://511wi.gov/api/wzdx", read: readWZDx},
		{by: "Missouri DOT", url: "https://traveler.modot.org/timconfig/feed/desktop/mo_wzdx.json", read: readWZDx},
		{by: "Kansas DOT", url: "https://ks.carsprogram.org/carsapi_v1/api/wzdx", read: readWZDx},
		{by: "Indiana DOT", url: "https://in.carsprogram.org/carsapi_v1/api/wzdx", read: readWZDx},
		{by: "South Dakota DOT", url: "https://sd.cdn.iteris-atis.com/wzdx/sd_wzdx_v1.geojson", read: readWZDx},
	}
}

// RoadWorks keeps the lists of all agencies, in memory.
type RoadWorks struct {
	client *http.Client
	now    func() time.Time

	mu    sync.Mutex
	feeds []*roadFeed
}

func NewRoadWorks(feeds []*roadFeed) *RoadWorks {
	return &RoadWorks{client: &http.Client{Timeout: 60 * time.Second}, now: time.Now, feeds: feeds}
}

// Run keeps the lists up to date until ctx is cancelled.
func (w *RoadWorks) Run(ctx context.Context) {
	ticker := time.NewTicker(5 * time.Minute)
	defer ticker.Stop()
	for {
		w.Refresh(ctx)
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// Refresh reads the lists whose time has come, one after the other.
func (w *RoadWorks) Refresh(ctx context.Context) {
	for _, f := range w.feeds {
		w.mu.Lock()
		now, wait := w.now(), workIdle
		if now.Sub(f.asked) < workAsked || f.at.IsZero() {
			wait = workRefresh
		}
		due := now.Sub(f.tried) >= wait
		if due {
			f.tried = now
		}
		w.mu.Unlock()
		if !due || ctx.Err() != nil {
			continue
		}
		works, err := f.read(ctx, w.client, f)
		if err != nil {
			log.Printf("roadworks %s: %v", f.by, err)
			continue
		}
		squares := map[string][]*RoadWork{}
		for i := range works {
			in := map[string]bool{}
			for _, p := range works[i].Line {
				in[squareOf(p)] = true
			}
			for square := range in {
				squares[square] = append(squares[square], &works[i])
			}
		}
		w.mu.Lock()
		f.works, f.at = squares, now
		w.mu.Unlock()
		log.Printf("roadworks %s: %d", f.by, len(works))
	}
}

// In is what is going on now in [square].
func (w *RoadWorks) In(square string) []*RoadWork {
	w.mu.Lock()
	defer w.mu.Unlock()
	now := w.now()
	var here []*RoadWork
	for _, f := range w.feeds {
		if f.covers(square) {
			f.asked = now
		}
		if now.Sub(f.at) > workKept {
			continue
		}
		for _, work := range f.works[square] {
			if work.now(now) {
				here = append(here, work)
			}
		}
	}
	return here
}

// covers is whether the agency has works in [square] or right beside it: the
// next ones may be here.
func (f *roadFeed) covers(square string) bool {
	var lat, lon int
	fmt.Sscanf(square, "%d,%d", &lat, &lon)
	for north := -1; north <= 1; north++ {
		for east := -1; east <= 1; east++ {
			if _, ok := f.works[fmt.Sprintf("%d,%d", lat+north, lon+east)]; ok {
				return true
			}
		}
	}
	return false
}

func squareOf(p [2]float64) string {
	return fmt.Sprintf("%d,%d", int(math.Floor(p[0])), int(math.Floor(p[1])))
}

// ---- The formats ---------------------------------------------------------------

func readWZDx(ctx context.Context, client *http.Client, f *roadFeed) ([]RoadWork, error) {
	type info struct {
		License string `json:"license"`
	}
	var feed struct {
		Info    info `json:"feed_info"`
		OldInfo info `json:"road_event_feed_info"`
		// Each by itself: one that is wrong doesn't spoil the rest.
		Features []struct {
			Properties struct {
				Core struct {
					Type        string `json:"event_type"`
					Direction   string `json:"direction"`
					Name        string `json:"name"`
					Description string `json:"description"`
				} `json:"core_details"`
				Impact string `json:"vehicle_impact"`
				Start  string `json:"start_date"`
				End    string `json:"end_date"`
			} `json:"properties"`
			Geometry geometry `json:"geometry"`
		} `json:"features"`
	}
	if err := fetchFeed(ctx, client, f.url, &feed); err != nil {
		return nil, err
	}
	// Free to use is what they say themselves, and only for as long as they do.
	if license := feed.Info.License + feed.OldInfo.License; !strings.HasPrefix(license, wzdxLicense) {
		return nil, fmt.Errorf("the license is now %q", license)
	}
	var works []RoadWork
	for _, e := range feed.Features {
		p := e.Properties
		work := RoadWork{By: f.by, Line: e.Geometry.line()}
		switch p.Impact {
		case "all-lanes-closed":
			work.Closed = true
		case "some-lanes-closed", "alternating-one-way", "flagging", "temporary-traffic-signal":
		default:
			continue
		}
		if p.Core.Type != "work-zone" || work.Line == nil || aboutRamp(p.Core.Name+" "+p.Core.Description) {
			continue
		}
		from, err := time.Parse(time.RFC3339, p.Start)
		if err != nil {
			continue
		}
		work.from = from
		if to, err := time.Parse(time.RFC3339, p.End); err == nil {
			work.To = &to
		}
		work.head(p.Core.Direction, true)
		works = append(works, work)
	}
	return works, nil
}

func readOpen511(ctx context.Context, client *http.Client, f *roadFeed) ([]RoadWork, error) {
	var feed struct {
		Events []struct {
			Description string `json:"description"`
			Geography   geometry
			Roads       []struct {
				State     string `json:"state"`
				Direction string `json:"direction"`
			} `json:"roads"`
			Schedule struct {
				Intervals []string `json:"intervals"`
			} `json:"schedule"`
		} `json:"events"`
	}
	if err := fetchFeed(ctx, client, f.url, &feed); err != nil {
		return nil, err
	}
	var works []RoadWork
	for _, e := range feed.Events {
		if len(e.Roads) == 0 || len(e.Schedule.Intervals) == 0 || aboutRamp(e.Description) {
			continue
		}
		work := RoadWork{By: f.by, Line: e.Geography.line(), Closed: e.Roads[0].State == "CLOSED"}
		// "All lanes open" is also said of a road where one lane has to do for
		// both ways.
		alternating := strings.Contains(strings.ToLower(e.Description), "single lane alternating")
		if work.Line == nil || !work.Closed && !alternating {
			continue
		}
		from, to, _ := strings.Cut(e.Schedule.Intervals[0], "/")
		var err error
		if work.from, err = time.Parse("2006-01-02T15:04", from); err != nil {
			continue
		}
		if t, err := time.Parse("2006-01-02T15:04", to); err == nil {
			work.To = &t
		}
		work.head(map[string]string{
			"N": "northbound", "E": "eastbound", "S": "southbound", "W": "westbound",
		}[e.Roads[0].Direction], false)
		works = append(works, work)
	}
	return works, nil
}

func aboutRamp(words string) bool { return strings.Contains(strings.ToLower(words), "ramp") }

// geometry is GeoJSON, of which only lines are of use here.
type geometry struct {
	Type        string `json:"type"`
	Coordinates any    `json:"coordinates"`
}

// line is the line with a point every so many metres; nil when it isn't one.
func (g geometry) line() [][2]float64 {
	points, ok := g.Coordinates.([]any)
	if g.Type != "LineString" || !ok {
		return nil
	}
	var line [][2]float64
	for i, p := range points {
		at, ok := p.([]any)
		if !ok || len(at) < 2 {
			return nil
		}
		lon, ok1 := at[0].(float64)
		lat, ok2 := at[1].(float64)
		if !ok1 || !ok2 || math.Abs(lat) > 90 || math.Abs(lon) > 180 {
			return nil
		}
		here := [2]float64{math.Round(lat*1e5) / 1e5, math.Round(lon*1e5) / 1e5}
		if n := len(line); n > 0 && metersApart(line[n-1], here) < workStep {
			if i < len(points)-1 || n == 1 {
				continue
			}
			line = line[:n-1] // the end counts
		}
		line = append(line, here)
	}
	if len(line) < 2 || len(line) == 2 && metersApart(line[0], line[1]) > workStroke {
		return nil
	}
	return line
}

// metersApart is good for the few kilometres of one stretch of road.
func metersApart(a, b [2]float64) float64 {
	north, east := northEast(a, b)
	return math.Hypot(north, east)
}

func northEast(a, b [2]float64) (north, east float64) {
	const meters = 111_320
	return (b[0] - a[0]) * meters, (b[1] - a[1]) * meters * math.Cos(a[0]*math.Pi/180)
}

// head sees to it that the line runs the way the traffic goes that this is
// about. A WZDx line is drawn that way already ([drawn]); Open511 draws as it
// likes. Without a word on the direction, or with one that can't be right, it
// is about both.
func (w *RoadWork) head(direction string, drawn bool) {
	north, east := northEast(w.Line[0], w.Line[len(w.Line)-1])
	var along float64
	switch direction {
	case "northbound":
		along = north
	case "southbound":
		along = -north
	case "eastbound":
		along = east
	case "westbound":
		along = -east
	default:
		w.Both = true
		return
	}
	// A road that is called eastbound may well lead north for a while. Then
	// the label doesn't tell which end is the first.
	switch clear := math.Hypot(north, east) / 2; {
	case drawn:
		w.Both = along < -clear
	case along < -clear:
		slices.Reverse(w.Line)
	default:
		w.Both = along < clear
	}
}

// ---- For the phones ------------------------------------------------------------

func (s *Server) getRoadworks(w http.ResponseWriter, r *http.Request) {
	squares, ok := askedSquares(w, r)
	if !ok {
		return
	}
	works := map[string][]*RoadWork{}
	for _, square := range squares {
		if s.roadworks == nil {
			continue
		}
		if here := s.roadworks.In(square); len(here) > 0 {
			works[square] = here
		}
	}
	writePacked(w, r, map[string]any{"works": works})
}
