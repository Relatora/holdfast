package main

import (
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"
)

var worldNow = time.Date(2026, 12, 24, 9, 0, 0, 0, time.UTC)

func gdacsJSON(kind string, id int, name, country, alert, current, to string, severity float64) string {
	return fmt.Sprintf(`{"geometry":{"coordinates":[10,20]},"properties":{"eventtype":%q,"eventid":%d,"name":%q,"alertlevel":%q,
		"iscurrent":%q,"country":%q,"fromdate":"2026-12-10T00:00:00","todate":%q,"severitydata":{"severity":%v},"url":{"report":"https://gdacs"}}}`,
		kind, id, name, alert, current, country, to, severity)
}

func TestGdacsReadsEveryDayToItsLastPage(t *testing.T) {
	asked := map[string]int{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		page, _ := strconv.Atoi(q.Get("pagenumber"))
		asked[q.Get("fromdate")]++
		// The oldest day has a full page and then some; each day repeats the
		// same storm, as the real one does.
		var features []string
		if q.Get("fromdate") == "2026-12-17" {
			for i := range 130 {
				if i/100 == page-1 {
					features = append(features, gdacsJSON("WF", 1000+i, "Fires", "Chad", "Green", "true", "2026-12-23T00:00:00", 6000))
				}
			}
		} else if page == 1 {
			features = append(features, gdacsJSON("TC", 1, "Tropical Cyclone ZITA-26", "French Polynesia", "Green", "true", "2026-12-23T18:00:00", 120))
		}
		if len(features) == 0 {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		fmt.Fprintf(w, `{"features":[%s]}`, strings.Join(features, ","))
	}))
	defer srv.Close()

	events, err := gdacsEvents(srv.Client(), srv.URL)(context.Background(), worldNow)
	if err != nil {
		t.Fatal(err)
	}
	if len(events) != 131 {
		t.Errorf("got %d events, want 130 fires and a storm", len(events))
	}
	if len(asked) != 8 || asked["2026-12-17"] != 2 {
		t.Errorf("asked for %v, want eight days and two pages of the oldest", asked)
	}
	for _, e := range events {
		if e.Kind == "storm" && (e.Name != "Zita" || e.Level != 2 || e.Facts["near"] != "French Polynesia" || e.Till != nil) {
			t.Errorf("storm = %+v", e)
		}
	}
}

func TestGdacsWithAFailedPageIsNoAnswer(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("fromdate") == "2026-12-20" {
			http.Error(w, "busy", http.StatusBadGateway)
			return
		}
		fmt.Fprintf(w, `{"features":[%s]}`, gdacsJSON("FL", 7, "Flood in Peru", "Peru", "Green", "true", "2026-12-23T00:00:00", 0))
	}))
	defer srv.Close()
	if _, err := gdacsEvents(srv.Client(), srv.URL)(context.Background(), worldNow); err == nil {
		t.Error("a sweep with a hole in it must fail as a whole")
	}
}

func TestGdacsKnowsWhatIsOver(t *testing.T) {
	read := func(kind, current, to string) (WorldEvent, bool) {
		var f gdacsFeature
		if err := json.Unmarshal([]byte(gdacsJSON(kind, 1, "x", "Colombia, , Ecuador, Trinidad  and  Tobago", "Orange", current, to, 0)), &f); err != nil {
			t.Fatal(err)
		}
		return f.event(worldNow)
	}
	if e, _ := read("FL", "false", "2026-12-20T00:00:00"); e.Till == nil || !e.Till.Equal(time.Date(2026, 12, 23, 0, 0, 0, 0, time.UTC)) {
		t.Errorf("a flood last heard of four days ago should be over: %v", e.Till)
	}
	// The list calls every drought past, because it is only looked at now and then.
	if e, _ := read("DR", "false", "2026-12-12T00:00:00"); e.Till != nil || e.Name != "Colombia, Ecuador, Trinidad and Tobago" || e.Level != 2 {
		t.Errorf("drought = %+v", e)
	}
	if _, ok := read("EQ", "true", "2026-12-23T00:00:00"); ok {
		t.Error("earthquakes come from the USGS")
	}
}

func TestVolcanoNamesAndPlaces(t *testing.T) {
	for qualifier, want := range map[string]string{
		"ERUPTION MT SANGAY": "Sangay", "CLD MT VOLCAN PURACE": "Purace", "SANTA MARIA": "Santa Maria", "VA CLD": "", "": "",
	} {
		if got := volcanoName(qualifier); got != want {
			t.Errorf("volcanoName(%q) = %q, want %q", qualifier, got, want)
		}
	}
	lat, lon, ok := ashOrigin("MT SANGAY PSN S0200 W07820\nVA CLD OBS")
	if !ok || lat != -2 || lon < -78.34 || lon > -78.33 {
		t.Errorf("Sangay at %v, %v (%v)", lat, lon, ok)
	}
	if _, _, ok := ashOrigin("VA CLD OBS AT 0210Z WI S0200 W07820"); ok {
		t.Error("the cloud's outline is not the volcano")
	}
}

func ashAt(hour int, top int) sigmet {
	from := worldNow.Add(time.Duration(hour) * time.Hour)
	return sigmet{Hazard: "VA", Qualifier: "ERUPTION MT IBU", Raw: "MT IBU PSN N0129 E12738 VA CLD",
		From: from.Unix(), To: from.Add(ashStep).Unix(), Top: &top, Moves: "W"}
}

func TestWarningsMakeEruptions(t *testing.T) {
	a := newAshSource(nil)
	// Out of order, as the past fills in after the present.
	a.add([]sigmet{ashAt(-2, 7000)})
	a.add([]sigmet{ashAt(-20, 31000), ashAt(-14, 9000), ashAt(-100, 5000)})
	list := a.eruptions["Ibu"]
	if len(list) != 2 {
		t.Fatalf("%d eruptions, want an old one and this one", len(list))
	}
	now := list[1]
	if !now.From.Equal(worldNow.Add(-20*time.Hour)) || !now.At.Equal(worldNow.Add(4*time.Hour)) {
		t.Errorf("from %v to %v", now.From, now.At)
	}
	if now.Level != 3 || now.Facts["ashTopM"].(float64) > 2200 {
		t.Errorf("level %d, %v: the worst of it, and the latest height", now.Level, now.Facts)
	}
}

func TestVolcanoAlertsJoinTheAsh(t *testing.T) {
	ash := []WorldEvent{{ID: "ash", Name: "Great Sitkin", Level: 1, Facts: map[string]any{}}}
	got := withAlerts(ash, []WorldEvent{
		{ID: "a", Name: "Great Sitkin", Level: 2, Facts: map[string]any{"alert": "orange"}},
		{ID: "b", Name: "Kilauea", Level: 3, Facts: map[string]any{"alert": "red"}},
	})
	if len(got) != 2 || got[0].ID != "ash" || got[0].Level != 2 || got[0].Facts["alert"] != "orange" || got[1].Name != "Kilauea" {
		t.Errorf("got %+v", got)
	}
}

func TestWorldKeepsTheLastWholeAnswer(t *testing.T) {
	fail := false
	source := &worldSource{ID: "x", Name: "X", Kinds: []string{"flood"}, read: func(context.Context, time.Time) ([]WorldEvent, error) {
		if fail {
			return nil, errors.New("down")
		}
		long, over := worldNow.Add(-8*24*time.Hour), worldNow.Add(-time.Hour)
		return []WorldEvent{
			{ID: "on", Kind: "flood", From: long}, {ID: "just over", Kind: "flood", From: long, Till: &over},
			{ID: "long over", Kind: "flood", From: long, Till: &long}, {ID: "old quake", Kind: "quake", From: long},
		}, nil
	}}
	world := &World{sources: []*worldSource{source}}
	if v := world.view(worldNow); v.Sources[0].OK != nil || len(v.Events) != 0 {
		t.Errorf("before anything was read: %+v", v)
	}
	if err := world.refresh(context.Background(), source, worldNow); err != nil {
		t.Fatal(err)
	}
	fail = true
	if err := world.refresh(context.Background(), source, worldNow.Add(time.Hour)); err == nil {
		t.Error("the failure should be told")
	}
	v := world.view(worldNow)
	if len(v.Events) != 2 || !v.Sources[0].OK.Equal(worldNow) {
		t.Errorf("got %+v", v)
	}
}

func TestWorldEndpoint(t *testing.T) {
	world := &World{sources: []*worldSource{{ID: "x", Kinds: []string{"flood"}, events: []WorldEvent{{ID: "a", Kind: "flood", From: time.Now()}}}}}
	get := func(s *Server, encoding string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(http.MethodGet, "/v1/world", nil)
		r.Header.Set("Accept-Encoding", encoding)
		w := httptest.NewRecorder()
		s.Routes().ServeHTTP(w, r)
		return w
	}
	packed := get(&Server{world: world}, "gzip")
	zip, err := gzip.NewReader(packed.Body)
	if err != nil {
		t.Fatal(err)
	}
	var v worldView
	if err := json.NewDecoder(zip).Decode(&v); err != nil || len(v.Events) != 1 {
		t.Errorf("packed: %v, %+v", err, v)
	}
	if err := json.NewDecoder(get(&Server{world: world}, "").Body).Decode(&v); err != nil {
		t.Errorf("plain: %v", err)
	}
	if code := get(&Server{}, "").Code; code != http.StatusNotFound {
		t.Errorf("switched off: %d, want 404", code)
	}
}
