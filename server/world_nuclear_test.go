package main

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func nuclearAlert(id, event, status, kind, sent, zone string) string {
	return fmt.Sprintf(`{"geometry":null,"properties":{"id":%q,"event":%q,"status":%q,"messageType":%q,"response":"Shelter","areaDesc":"Ottawa, OH",
		"sent":%q,"expires":"2026-12-26T12:00:00Z","ends":null,"affectedZones":["https://api.weather.gov/zones/%s"],"geocode":{"UGC":["OHC123"]}}}`,
		id, event, status, kind, sent, zone)
}

func nuclearFrom(t *testing.T, alerts *[]string) *nuclearSource {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/alerts":
			fmt.Fprintf(w, `{"features":[%s]}`, strings.Join(*alerts, ","))
		case "/zones/county/OHC123":
			fmt.Fprint(w, `{"geometry":{"type":"Polygon","coordinates":[[[-83.5,41.4],[-82.9,41.4],[-83.2,41.7]]]}}`)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	s := newNuclearSource(srv.Client())
	s.url, s.weather.zones = srv.URL+"/alerts", srv.URL+"/zones/"
	return s
}

func TestANuclearPlantWarningIsAnEventOfItsOwnKind(t *testing.T) {
	alerts := []string{nuclearAlert("a", "Nuclear Power Plant Warning", "Actual", "Alert", "2026-12-26T01:00:00Z", "county/OHC123")}
	s := nuclearFrom(t, &alerts)
	first, err := s.read(context.Background(), weatherNow)
	if err != nil || len(first) != 1 {
		t.Fatalf("%v, %v", first, err)
	}
	e := first[0]
	if e.Kind != "nuclear" || e.Level != 3 || e.Name != "Ohio" || e.Facts["what"] != "Nuclear power plant warning" || e.Facts["area"] != "Ottawa, OH" {
		t.Errorf("%+v", e)
	}
	if e.Lat < 41.4 || e.Lat > 41.7 || e.Lon < -83.5 || e.Lon > -82.9 {
		t.Errorf("at %v, %v", e.Lat, e.Lon)
	}
	// An update is the same one, and it goes on since the first.
	alerts = []string{nuclearAlert("b", "Nuclear Power Plant Warning", "Actual", "Update", "2026-12-26T02:30:00Z", "county/OHC123")}
	again, err := s.read(context.Background(), weatherNow)
	if err != nil || len(again) != 1 || again[0].ID != e.ID || !again[0].From.Equal(e.From) {
		t.Errorf("%+v, %v", again, err)
	}
	// Lifted: gone, and that is an answer too.
	alerts = nil
	if none, err := s.read(context.Background(), weatherNow); err != nil || none == nil || len(none) != 0 {
		t.Errorf("%v, %v", none, err)
	}
}

func TestDrillsAndOldNuclearWarningsAreLeftOut(t *testing.T) {
	actual := func(event, kind string) string {
		return nuclearAlert("x", event, "Actual", kind, "2026-12-26T01:00:00Z", "county/OHC123")
	}
	alerts := []string{
		nuclearAlert("d", "Nuclear Power Plant Warning", "Exercise", "Alert", "2026-12-26T01:00:00Z", "county/OHC123"),
		nuclearAlert("t", "Nuclear Power Plant Warning", "Test", "Alert", "2026-12-26T01:00:00Z", "county/OHC123"),
		actual("Nuclear Power Plant Warning", "Cancel"),
		actual("Tornado Warning", "Alert"),
	}
	s := nuclearFrom(t, &alerts)
	if events, err := s.read(context.Background(), weatherNow); err != nil || len(events) != 0 {
		t.Errorf("%v, %v", events, err)
	}
	alerts = []string{actual("Radiological Hazard Warning", "Alert")}
	if events, err := s.read(context.Background(), weatherNow.Add(24*time.Hour)); err != nil || len(events) != 0 {
		t.Errorf("a day later: %v, %v", events, err)
	}
}

// Without a place it can't be on the globe. That is no answer, never "none".
func TestANuclearWarningNobodyCanPlaceIsNoAnswer(t *testing.T) {
	alerts := []string{nuclearAlert("a", "Nuclear Power Plant Warning", "Actual", "Alert", "2026-12-26T01:00:00Z", "county/OHC999")}
	if events, err := nuclearFrom(t, &alerts).read(context.Background(), weatherNow); err == nil {
		t.Errorf("%v", events)
	}
}
