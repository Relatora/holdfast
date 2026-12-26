package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

const wzdxFeed = `{"feed_info": {"license": "https://creativecommons.org/publicdomain/zero/1.0/"}, "features": [
 {"properties": {"core_details": {"event_type": "work-zone", "direction": "westbound", "description": "Bridge"},
   "vehicle_impact": "all-lanes-closed", "start_date": "2026-12-01T00:00:00Z", "end_date": "2027-02-01T00:00:00Z"},
  "geometry": {"type": "LineString", "coordinates": [[-89.99, 44.5], [-90.01, 44.5], [-90.0101, 44.5], [-90.02, 44.5]]}},
 {"properties": {"core_details": {"event_type": "work-zone", "direction": "undefined"},
   "vehicle_impact": "flagging", "start_date": "2026-12-01T00:00:00Z"},
  "geometry": {"type": "LineString", "coordinates": [[-90.5, 44.1], [-90.5, 44.15], [-90.5, 44.2]]}},
 {"properties": {"core_details": {"event_type": "work-zone", "direction": "eastbound", "description": "Ramp Full Closure on I-94 EB"},
   "vehicle_impact": "all-lanes-closed", "start_date": "2026-12-01T00:00:00Z"},
  "geometry": {"type": "LineString", "coordinates": [[-90.5, 44.1], [-90.5, 44.15], [-90.5, 44.2]]}},
 {"properties": {"core_details": {"event_type": "work-zone"}, "vehicle_impact": "unknown", "start_date": "2026-12-01T00:00:00Z"},
  "geometry": {"type": "LineString", "coordinates": [[-90.5, 44.1], [-90.5, 44.15], [-90.5, 44.2]]}},
 {"properties": {"core_details": {"event_type": "work-zone"}, "vehicle_impact": "all-lanes-closed", "start_date": "2026-12-01T00:00:00Z"},
  "geometry": {"type": "MultiPoint", "coordinates": [[-90.5, 44.1], [-90.5, 44.15], [-90.5, 44.2]]}},
 {"properties": {"core_details": {"event_type": "work-zone"}, "vehicle_impact": "all-lanes-closed", "start_date": "2027-01-05T00:00:00Z"},
  "geometry": {"type": "LineString", "coordinates": [[-90.5, 44.1], [-90.5, 44.15], [-90.5, 44.2]]}}
]}`

const open511Feed = `{"events": [
 {"description": "Washout. Closed.", "geography": {"type": "LineString", "coordinates": [[-123.5, 49.5], [-123.5, 49.55], [-123.5, 49.6]]},
  "roads": [{"state": "CLOSED", "direction": "BOTH"}], "schedule": {"intervals": ["2026-12-01T22:40/"]}},
 {"description": "Bridge works. Single lane alternating traffic.", "geography": {"type": "LineString", "coordinates": [[-123.5, 49.5], [-123.5, 49.55], [-123.5, 49.6]]},
  "roads": [{"state": "ALL_LANES_OPEN", "direction": "S"}], "schedule": {"intervals": ["2026-12-01T22:40/2026-12-31T08:00"]}},
 {"description": "Watch for ice.", "geography": {"type": "LineString", "coordinates": [[-123.5, 49.5], [-123.5, 49.55], [-123.5, 49.6]]},
  "roads": [{"state": "ALL_LANES_OPEN", "direction": "BOTH"}], "schedule": {"intervals": ["2026-12-01T22:40/"]}},
 {"description": "Closed.", "geography": {"type": "Point", "coordinates": [-123.5, 49.5]},
  "roads": [{"state": "CLOSED", "direction": "BOTH"}], "schedule": {"intervals": ["2026-12-01T22:40/"]}}
]}`

// workServer reads [body] as [read] does, at a time the test sets.
func workServer(t *testing.T, body *string, read func(context.Context, *http.Client, *roadFeed) ([]RoadWork, error)) (*RoadWorks, *time.Time) {
	t.Helper()
	feed := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		if *body == "" {
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		w.Write([]byte(*body))
	}))
	t.Cleanup(feed.Close)
	now := time.Date(2026, 12, 26, 12, 0, 0, 0, time.UTC)
	works := NewRoadWorks([]*roadFeed{{by: "Test DOT", url: feed.URL, read: read}})
	works.now = func() time.Time { return now }
	works.Refresh(t.Context())
	return works, &now
}

func TestRoadworksAreWhatADriverMeets(t *testing.T) {
	body := wzdxFeed
	works, now := workServer(t, &body, readWZDx)
	here := works.In("44,-91")
	if len(here) != 2 {
		t.Fatalf("%d of them, want the bridge and the flagging", len(here))
	}
	bridge, flags := here[0], here[1]
	if !bridge.Closed || bridge.Both || bridge.By != "Test DOT" {
		t.Fatalf("bridge = %+v", bridge)
	}
	// Drawn the way it is driven, without the point that adds nothing.
	if len(bridge.Line) != 3 || bridge.Line[0] != [2]float64{44.5, -89.99} {
		t.Fatalf("line = %v", bridge.Line)
	}
	if flags.Closed || !flags.Both {
		t.Fatalf("flagging = %+v", flags)
	}
	if len(works.In("44,-90")) != 1 {
		t.Fatal("the bridge is in both squares it touches")
	}
	*now = time.Date(2027, 1, 6, 0, 0, 0, 0, time.UTC)
	body = strings.ReplaceAll(body, "Bridge", "Bridge ")
	works.Refresh(t.Context())
	if len(works.In("44,-91")) != 3 {
		t.Fatal("one has begun")
	}
}

func TestRoadworksAreOnTheirSideOfTheRoad(t *testing.T) {
	line := func() [][2]float64 { return [][2]float64{{44, -90}, {44.1, -90}} } // northwards
	for _, c := range []struct {
		direction     string
		drawn         bool
		both, flipped bool
	}{
		{"northbound", true, false, false},
		{"eastbound", true, false, false}, // winding, and drawn as it is driven
		{"southbound", true, true, false}, // one of the two is wrong
		{"unknown", true, true, false},
		{"northbound", false, false, false},
		{"southbound", false, false, true},
		{"eastbound", false, true, false},
	} {
		w := RoadWork{Line: line()}
		w.head(c.direction, c.drawn)
		if w.Both != c.both || (w.Line[0][0] != 44) != c.flipped {
			t.Errorf("%s, drawn %v: both %v, line %v", c.direction, c.drawn, w.Both, w.Line)
		}
	}
	stroke := geometry{Type: "LineString", Coordinates: []any{[]any{-90.0, 44.0}, []any{-90.0, 44.1}}}
	if stroke.line() != nil {
		t.Error("a stroke across the land is no road")
	}
}

func TestRoadworksOfBritishColumbia(t *testing.T) {
	body := open511Feed
	works, _ := workServer(t, &body, readOpen511)
	here := works.In("49,-124")
	if len(here) != 2 || !here[0].Closed || !here[0].Both || here[1].Closed || here[1].Both {
		t.Fatalf("here = %+v", here)
	}
	if south := here[1].Line; south[0][0] != 49.6 {
		t.Fatalf("southbound = %v", south)
	}
}

func TestRoadworksOfAFeedThatFails(t *testing.T) {
	body := wzdxFeed
	works, now := workServer(t, &body, readWZDx)
	body = ""
	*now = now.Add(workIdle)
	works.Refresh(t.Context())
	if len(works.In("44,-91")) != 2 {
		t.Fatal("the last answer counts for a while")
	}
	*now = now.Add(workKept)
	if len(works.In("44,-91")) != 0 {
		t.Fatal("and not for ever")
	}
	// No longer free to use: not used.
	body = strings.ReplaceAll(wzdxFeed, "publicdomain/zero", "licenses/by-nc")
	works, _ = workServer(t, &body, readWZDx)
	if len(works.In("44,-91")) != 0 {
		t.Fatal("taken without leave")
	}
}

func TestRoadworksAreReadMoreOftenWhereSomebodyAsks(t *testing.T) {
	body := wzdxFeed
	works, now := workServer(t, &body, readWZDx)
	later := func(square string) bool {
		*now = now.Add(workRefresh)
		if square != "" {
			works.In(square)
		}
		works.Refresh(t.Context())
		return works.feeds[0].at.Equal(*now)
	}
	if later("") || later("10,10") {
		t.Fatal("read for nobody")
	}
	if !later("45,-91") {
		t.Fatal("not read for somebody next door")
	}
}

func TestRoadworksOverHTTP(t *testing.T) {
	body := wzdxFeed
	works, _ := workServer(t, &body, readWZDx)
	routes := (&Server{store: NewMemoryStore(), roadworks: works}).Routes()
	w := httptest.NewRecorder()
	routes.ServeHTTP(w, httptest.NewRequest("GET", "/v1/roadworks?in=44,-90_10,10", nil))
	want := `{"works":{"44,-90":[{"closed":true,"line":[[44.5,-89.99],[44.5,-90.01],[44.5,-90.02]],"by":"Test DOT","to":"2027-02-01T00:00:00Z"}]}}`
	if got := strings.TrimSpace(w.Body.String()); w.Code != 200 || got != want {
		t.Fatalf("%d %s", w.Code, got)
	}
}
