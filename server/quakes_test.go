package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

var quakeNow = time.Date(2026, 12, 23, 13, 0, 0, 0, time.UTC)

// quake is one feature in the shape the USGS sends, trimmed to what is read.
func quake(id, mag string, updated int, extra string) string {
	at := quakeNow.Add(-40 * time.Minute).UnixMilli()
	return fmt.Sprintf(`{"type":"Feature","id":%q,"properties":{"mag":%s,"place":"29 km SW of Ferndale, CA",
	  "time":%d,"updated":%d,"url":"https://earthquake.usgs.gov/earthquakes/eventpage/%s","alert":null,
	  "tsunami":0,"type":"earthquake","ids":",%s,"%s},
	  "geometry":{"type":"Point","coordinates":[-124.4,40.4,10.2]}}`, id, mag, at, updated, id, id, extra)
}

// quakeFixture is a feed whose content the test changes as it goes.
type quakeFixture struct {
	feed   *QuakeFeed
	store  *MemoryStore
	quakes []string
	status int
}

func newQuakeFixture(t *testing.T) *quakeFixture {
	t.Helper()
	x := &quakeFixture{store: NewMemoryStore(), status: http.StatusOK}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(x.status)
		fmt.Fprintf(w, `{"type":"FeatureCollection","features":[%s]}`, strings.Join(x.quakes, ","))
	}))
	t.Cleanup(ts.Close)
	x.feed = NewQuakeFeed(ts.URL, x.store)
	return x
}

// refresh reads the feed as it is now and returns the events that added.
func (x *quakeFixture) refresh(t *testing.T, quakes ...string) []Event {
	t.Helper()
	x.quakes = quakes
	before := len(x.store.events)
	if _, err := x.feed.Refresh(context.Background(), quakeNow); err != nil {
		t.Fatal(err)
	}
	return x.store.events[before:]
}

func payloadOf(t *testing.T, e Event) map[string]any {
	t.Helper()
	var p map[string]any
	if err := json.Unmarshal(e.Payload, &p); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestQuakeBecomesAnOfficialReport(t *testing.T) {
	x := newQuakeFixture(t)
	got := x.refresh(t, quake("us1", "6.1", 100, ""))
	if len(got) != 1 {
		t.Fatalf("got %d events, want 1", len(got))
	}
	e, p := got[0], payloadOf(t, got[0])
	if e.HazardID != "usgs:us1" || e.DeviceID != "usgs" || e.Lat == nil || *e.Lat != 40.4 || *e.Lon != -124.4 {
		t.Fatalf("event = %+v", e)
	}
	if !e.At.Equal(quakeNow.Add(-40 * time.Minute)) {
		t.Fatalf("at = %v: it must be the earthquake's time, not the clock's", e.At)
	}
	details := p["details"].(map[string]any)
	q := details["quake"].(map[string]any)
	if p["type"] != "earthquake" || p["official"] != true || p["severity"] != "high" ||
		q["mag"] != 6.1 || q["depthKm"] != 10.2 || details["revision"] != 100.0 {
		t.Fatalf("payload = %s", e.Payload)
	}
	if p["description"] != "Magnitude 6.1 earthquake, 10 km deep: 29 km SW of Ferndale, CA" {
		t.Fatalf("description = %q", p["description"])
	}
}

func TestQuakeOnlyChangesAreSent(t *testing.T) {
	x := newQuakeFixture(t)
	x.refresh(t, quake("us1", "6.4", 100, ""))
	if got := x.refresh(t, quake("us1", "6.4", 200, "")); len(got) != 0 {
		t.Fatalf("an update that changes nothing sent %d events", len(got))
	}
	got := x.refresh(t, quake("us1", "6.1", 300, ""))
	if len(got) != 1 || got[0].HazardID != "usgs:us1" || got[0].ID != "usgs:us1:300" {
		t.Fatalf("revision sent %+v", got)
	}
	// Back to the first number: still a change, and still the latest.
	if got := x.refresh(t, quake("us1", "6.4", 400, "")); len(got) != 1 || got[0].ID != "usgs:us1:400" {
		t.Fatalf("second revision sent %+v", got)
	}
}

func TestQuakeKeepsItsIdWhenAnotherNetworkTakesOver(t *testing.T) {
	x := newQuakeFixture(t)
	x.refresh(t, quake("us1", "6.1", 100, ""))
	taken := strings.Replace(quake("ci9", "6.2", 200, ""), `",ci9,"`, `",us1,ci9,"`, 1)
	got := x.refresh(t, taken)
	if len(got) != 1 || got[0].HazardID != "usgs:us1" {
		t.Fatalf("got %+v, want a revision of usgs:us1", got)
	}
	// And after the first network's id is gone altogether.
	if got := x.refresh(t, quake("ci9", "6.3", 300, "")); len(got) != 1 || got[0].HazardID != "usgs:us1" {
		t.Fatalf("got %+v, want a revision of usgs:us1", got)
	}
}

func TestARestartedServerMakesTheSameReports(t *testing.T) {
	a, b := newQuakeFixture(t), newQuakeFixture(t)
	first := a.refresh(t, quake("us1", "6.1", 100, ""))
	again := b.refresh(t, quake("us1", "6.1", 100, ""))
	if first[0].ID != again[0].ID || string(first[0].Payload) != string(again[0].Payload) {
		t.Fatalf("%s\n%s", first[0].Payload, again[0].Payload)
	}
	// A store that kept the first copy takes no second.
	if added, _ := a.store.Append(context.Background(), again); added != 0 {
		t.Fatalf("added %d", added)
	}
}

func TestADeletedQuakeIsTakenBackAndCanReturn(t *testing.T) {
	x := newQuakeFixture(t)
	other := quake("us2", "5.0", 100, "")
	x.refresh(t, quake("us1", "6.1", 100, ""), other)
	for i := 1; i < quakeMissesToRetract; i++ {
		if got := x.refresh(t, other); len(got) != 0 {
			t.Fatalf("taken back after %d misses", i)
		}
	}
	got := x.refresh(t, other)
	if len(got) != 1 || got[0].Kind != "vote" || got[0].HazardID != "usgs:us1" || payloadOf(t, got[0])["kind"] != "clear" {
		t.Fatalf("got %+v, want the feed's own clear", got)
	}
	if got := x.refresh(t, other); len(got) != 0 {
		t.Fatalf("taken back twice: %+v", got)
	}
	got = x.refresh(t, quake("us1", "6.1", 100, ""), other)
	if len(got) != 1 || payloadOf(t, got[0])["kind"] != "confirm" {
		t.Fatalf("got %+v, want it back", got)
	}
}

func TestAFaultAtTheSourceChangesNothing(t *testing.T) {
	x := newQuakeFixture(t)
	x.refresh(t, quake("us1", "6.1", 100, ""))
	for range quakeMissesToRetract + 1 {
		x.quakes = nil
		if _, err := x.feed.Refresh(context.Background(), quakeNow); err == nil {
			t.Fatal("an empty feed was believed")
		}
		x.status = http.StatusServiceUnavailable
		if _, err := x.feed.Refresh(context.Background(), quakeNow); err == nil {
			t.Fatal("HTTP 503 was believed")
		}
		x.status = http.StatusOK
	}
	if len(x.store.events) != 1 {
		t.Fatalf("%d events, want 1", len(x.store.events))
	}
}

func TestQuakesThatAreSkipped(t *testing.T) {
	x := newQuakeFixture(t)
	blast := strings.Replace(quake("us3", "4.6", 1, ""), `"type":"earthquake"`, `"type":"quarry blast"`, 1)
	old := strings.Replace(quake("us4", "7.0", 1, ""), fmt.Sprint(quakeNow.Add(-40*time.Minute).UnixMilli()),
		fmt.Sprint(quakeNow.Add(-80*time.Hour).UnixMilli()), 1)
	nowhere := strings.Replace(quake("us5", "5.0", 1, ""), `[-124.4,40.4,10.2]`, `[null,null,null]`, 1)
	offMap := strings.Replace(quake("us6", "5.0", 1, ""), `[-124.4,40.4,10.2]`, `[-124.4,140.4,10.2]`, 1)
	if got := x.refresh(t, blast, old, nowhere, offMap, quake("us7", "null", 1, "")); len(got) != 0 {
		t.Fatalf("got %+v", got)
	}
	// No depth is not no earthquake.
	flat := strings.Replace(quake("us8", "5.0", 1, ""), `[-124.4,40.4,10.2]`, `[-124.4,40.4,null]`, 1)
	if got := x.refresh(t, flat); len(got) != 1 {
		t.Fatalf("got %d events, want 1", len(got))
	}
}

func TestQuakeSeverity(t *testing.T) {
	for _, c := range []struct {
		mag, depth float64
		alert      string
		want       string
	}{
		{4.6, 10, "", "low"}, {5.5, 10, "", "moderate"}, {6.1, 10, "", "high"}, {7.4, 10, "", "extreme"},
		{6.1, 500, "", "moderate"}, {4.6, 500, "", "low"}, {5.5, 10, "red", "extreme"}, {7.4, 10, "green", "extreme"},
	} {
		var q quakeFeature
		q.Properties.Mag = &c.mag
		if c.alert != "" {
			q.Properties.Alert = &c.alert
		}
		q.Geometry.Coordinates = []*float64{&c.mag, &c.mag, &c.depth}
		if got := q.severity(); got != c.want {
			t.Errorf("M%.1f at %.0f km, alert %q: %s, want %s", c.mag, c.depth, c.alert, got, c.want)
		}
	}
}

func TestNobodyElseCanPublishAsOfficial(t *testing.T) {
	ts, _ := newTestServer(t)
	at := `"at":"2026-12-23T12:00:00Z"`
	place := `"lat":45.42,"lon":-75.69`
	good := `{"id":"ok","kind":"vote","hazardId":"h1","deviceId":"b",` + at + `,"payload":{"kind":"confirm"}}`
	resp := post(t, ts.URL, `{"events":[
	  {"id":"claim","kind":"report","hazardId":"h1","deviceId":"a",`+at+`,`+place+`,"payload":{"id":"h1","type":"fire","official":true}},
	  {"id":"e1","kind":"report","hazardId":"usgs:us1","deviceId":"a",`+at+`,`+place+`,"payload":{"id":"h2","type":"fire"}},
	  {"id":"e2","kind":"report","hazardId":"h2","deviceId":"a",`+at+`,`+place+`,"payload":{"id":"usgs:us1","type":"fire"}},
	  {"id":"e3","kind":"report","hazardId":"h3","deviceId":"a",`+at+`,`+place+`,"payload":{"id":"h3","reportedBy":"usgs","type":"fire"}},
	  {"id":"e4","kind":"vote","hazardId":"usgs:us1","deviceId":"a",`+at+`,"payload":{"kind":"clear"}},
	  {"id":"e5","kind":"vote","hazardId":"h1","deviceId":"usgs",`+at+`,"payload":{"kind":"clear"}},
	  {"id":"f1","kind":"report","hazardId":"nrcan:2026_ON_1","deviceId":"a",`+at+`,`+place+`,"payload":{"id":"h4","type":"fire"}},
	  {"id":"f2","kind":"vote","hazardId":"h1","deviceId":"nifc",`+at+`,"payload":{"kind":"clear"}},
	  {"id":"usgs:us1:300","kind":"vote","hazardId":"h1","deviceId":"a",`+at+`,"payload":{"kind":"clear"}},
	  `+good+`]}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("HTTP %d: refusing would block a phone's whole queue", resp.StatusCode)
	}
	if got := decode[map[string]int](t, resp); got["received"] != 10 || got["added"] != 2 {
		t.Fatalf("got %v, want 10 received and 2 added", got)
	}
	resp, _ = http.Get(ts.URL + "/v1/events?since=0")
	for _, e := range decode[page](t, resp).Events {
		if e.ID == "claim" && payloadOf(t, e)["official"] != false {
			t.Fatalf("payload = %s", e.Payload)
		}
	}
}
