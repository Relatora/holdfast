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

var fireNow = time.Date(2026, 7, 25, 18, 0, 0, 0, time.UTC)

// canadian is one fire in the shape Natural Resources Canada sends.
func canadian(id, stage string, hectares float64, age time.Duration) string {
	at := fireNow.Add(-age).Format("2006-01-02T15:04:05")
	return fmt.Sprintf(`{"national_fire_id":"2026_SK_%s","agency_fire_id":%q,"agency_code":"SK","status_date":%q,
	  "record_start":%q,"stage_of_control":%q,"fire_size":%f,"fire_was_prescribed":0,
	  "latitude":55.1,"longitude":-103.9}`, id, id, at, at, stage, hectares)
}

// american is one fire in the shape the National Interagency Fire Center
// sends. extra replaces or adds attributes: the last of two wins.
func american(id string, acres float64, age time.Duration, extra string) string {
	at := fireNow.Add(-age).UnixMilli()
	return fmt.Sprintf(`{"attributes":{"UniqueFireIdentifier":%q,"IncidentName":"GREENE MOUNTAIN","IncidentSize":%f,
	  "DiscoveryAcres":1,"PercentContained":null,"IsCpxChild":0,"FireDiscoveryDateTime":%d,"ICS209ReportDateTime":null,
	  "ModifiedOnDateTime_dt":%d,"ContainmentDateTime":null,"ControlDateTime":null,"FireOutDateTime":null,
	  "POOCounty":"Greene","POOState":"US-TN"%s},"geometry":{"x":-82.8,"y":36.1}}`, id, acres, at, at, extra)
}

// fireFixture is a list whose content the test changes as it goes.
type fireFixture struct {
	feed  *FireFeed
	store *MemoryStore
	body  string
	now   time.Time
}

func newFireFixture(t *testing.T, feed func(string, Store) *FireFeed) *fireFixture {
	t.Helper()
	x := &fireFixture{store: NewMemoryStore(), now: fireNow}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { fmt.Fprint(w, x.body) }))
	t.Cleanup(ts.Close)
	x.feed = feed(ts.URL, x.store)
	return x
}

func canada(fires ...string) string { return "[" + strings.Join(fires, ",") + "]" }
func states(fires ...string) string { return `{"features":[` + strings.Join(fires, ",") + `]}` }

// refresh reads the list as it is now and returns the events that added.
func (x *fireFixture) refresh(t *testing.T, body string) []Event {
	t.Helper()
	x.body = body
	before := len(x.store.events)
	if _, err := x.feed.Refresh(context.Background(), x.now); err != nil {
		t.Fatal(err)
	}
	return x.store.events[before:]
}

func TestFireBecomesAnOfficialReport(t *testing.T) {
	x := newFireFixture(t, NewAmericanFireFeed)
	events := x.refresh(t, states(american("2026-TNGRC-1", 1000, 3*time.Hour, `,"PercentContained":20`)))
	if len(events) != 1 {
		t.Fatalf("got %d events", len(events))
	}
	e := events[0]
	p := payloadOf(t, e)
	if e.HazardID != "nifc:2026-TNGRC-1" || e.DeviceID != "nifc" || p["type"] != "fire" || p["official"] != true ||
		p["severity"] != "high" || p["reportedAt"] != "2026-07-25T15:00:00Z" {
		t.Fatalf("event = %+v, payload = %s", e, e.Payload)
	}
	fire := p["details"].(map[string]any)["fire"].(map[string]any)
	// 1000 acres is 404.7 ha: rounded, and in hectares.
	if fire["hectares"] != 400.0 || fire["contained"] != 20.0 || fire["name"] != "Greene Mountain" || fire["place"] != "Greene, TN" {
		t.Fatalf("fire = %v", fire)
	}
	if want := "Greene Mountain, about 400 ha, 20% contained: Greene, TN"; p["description"] != want {
		t.Fatalf("description = %q", p["description"])
	}

	x = newFireFixture(t, NewCanadianFireFeed)
	p = payloadOf(t, x.refresh(t, canada(canadian("26LA", "being_held", 50, time.Hour)))[0])
	fire = p["details"].(map[string]any)["fire"].(map[string]any)
	if p["id"] != "nrcan:2026_SK_26LA" || p["severity"] != "low" || fire["held"] != true || fire["place"] != "Saskatchewan" {
		t.Fatalf("payload = %v", p)
	}
}

// What both lists are full of, and what nobody should be warned about.
func TestFiresThatAreLeftOut(t *testing.T) {
	day := 24 * time.Hour
	x := newFireFixture(t, NewCanadianFireFeed)
	if got := x.refresh(t, canada(
		canadian("STALE", "out_of_control", 5000, 150*day),
		canadian("HELD", "under_control", 500, day),
		canadian("SMALL", "out_of_control", 0.3, day),
		strings.Replace(canadian("PLANNED", "out_of_control", 50, day), `"fire_was_prescribed":0`, `"fire_was_prescribed":1`, 1),
	)); len(got) != 0 {
		t.Fatalf("Canada: %d events, first %s", len(got), got[0].Payload)
	}
	x = newFireFixture(t, NewAmericanFireFeed)
	touched := fmt.Sprintf(`,"ModifiedOnDateTime_dt":%d`, fireNow.UnixMilli())
	if got := x.refresh(t, states(
		american("STALE", 740, 150*day, touched),
		american("CONTAINED", 900, day, `,"PercentContained":96`),
		american("OUT", 900, day, `,"FireOutDateTime":1784900000000`),
		american("CHILD", 900, day, `,"IsCpxChild":1`),
		american("SMALL", 2, day, ""),
	)); len(got) != 0 {
		t.Fatalf("United States: %d events, first %s", len(got), got[0].Payload)
	}
	// An old fire somebody still files reports on is a live one.
	reported := fmt.Sprintf(`,"ICS209ReportDateTime":%d`, fireNow.Add(-2*day).UnixMilli())
	if got := x.refresh(t, states(american("OLD", 900, 40*day, reported))); len(got) != 1 {
		t.Fatalf("%d events for a fire reported on two days ago", len(got))
	}
}

func TestFireIsSentAgainOnlyWhenItMatters(t *testing.T) {
	x := newFireFixture(t, NewCanadianFireFeed)
	x.refresh(t, canada(canadian("A", "out_of_control", 1234, 10*time.Hour)))
	if got := x.refresh(t, canada(canadian("A", "out_of_control", 1236, time.Hour))); len(got) != 0 {
		t.Fatal("two hectares more is not news")
	}
	if got := x.refresh(t, canada(canadian("A", "out_of_control", 1900, time.Hour))); len(got) != 1 {
		t.Fatalf("grew by half: %d events", len(got))
	}
	// Three days on, the same size: word that it still burns keeps it on the map.
	x.now = fireNow.Add(72 * time.Hour)
	if got := x.refresh(t, canada(canadian("A", "out_of_control", 1900, -70*time.Hour))); len(got) != 1 {
		t.Fatalf("still burning after three days: %d events", len(got))
	}
}

// A change under an unchanged date still has to replace what phones have.
func TestFireRevisionsAlwaysGrow(t *testing.T) {
	x := newFireFixture(t, NewCanadianFireFeed)
	first := x.refresh(t, canada(canadian("A", "out_of_control", 100, time.Hour)))
	second := x.refresh(t, canada(canadian("A", "being_held", 100, time.Hour)))
	revision := func(e Event) float64 { return payloadOf(t, e)["details"].(map[string]any)["revision"].(float64) }
	if len(second) != 1 || revision(second[0]) <= revision(first[0]) || second[0].ID == first[0].ID {
		t.Fatalf("first %v, second %v", first, second)
	}
}

func TestFireUnderControlIsTakenBackAndCanReturn(t *testing.T) {
	x := newFireFixture(t, NewCanadianFireFeed)
	x.refresh(t, canada(canadian("A", "out_of_control", 100, time.Hour)))
	under := canada(canadian("A", "under_control", 100, time.Hour))
	got := x.refresh(t, under)
	if len(got) != 1 || got[0].Kind != "vote" || got[0].DeviceID != "nrcan" || payloadOf(t, got[0])["kind"] != "clear" {
		t.Fatalf("got %+v", got)
	}
	if again := x.refresh(t, under); len(again) != 0 {
		t.Fatal("taken back twice")
	}
	x.now = x.now.Add(time.Hour)
	got = x.refresh(t, canada(canadian("A", "out_of_control", 140, 0)))
	if len(got) != 2 || payloadOf(t, got[0])["kind"] != "confirm" || got[1].Kind != "report" {
		t.Fatalf("got %+v", got)
	}
}

func TestFireMissingFromTheListGoesAfterAWhile(t *testing.T) {
	x := newFireFixture(t, NewCanadianFireFeed)
	x.refresh(t, canada(canadian("A", "out_of_control", 100, time.Hour), canadian("B", "out_of_control", 100, time.Hour)))
	only := canada(canadian("B", "out_of_control", 100, time.Hour))
	for i := range fireMissesToRetract - 1 {
		if got := x.refresh(t, only); len(got) != 0 {
			t.Fatalf("gone after %d misses", i+1)
		}
	}
	if got := x.refresh(t, only); len(got) != 1 || got[0].HazardID != "nrcan:2026_SK_A" {
		t.Fatalf("got %+v", got)
	}
}

func TestAFaultyFireListChangesNothing(t *testing.T) {
	x := newFireFixture(t, NewAmericanFireFeed)
	x.refresh(t, states(american("A", 900, time.Hour, "")))
	// ArcGIS says "HTTP 200" to its own errors.
	for _, body := range []string{`{"error":{"code":500}}`, `{"features":[]}`, `<html>`} {
		x.body = body
		if _, err := x.feed.Refresh(context.Background(), x.now); err == nil {
			t.Errorf("%s: no error", body)
		}
	}
	// Half a list proves nothing about the fires that aren't on it.
	half := strings.Replace(states(american("B", 900, time.Hour, "")), `{"features"`, `{"exceededTransferLimit":true,"features"`, 1)
	for range 5 {
		x.refresh(t, half)
	}
	for _, e := range x.store.events {
		if e.Kind == "vote" {
			t.Fatalf("took back %s", e.HazardID)
		}
	}
}

func TestRoughly(t *testing.T) {
	for hectares, want := range map[float64]float64{1.2: 1, 34.4: 34, 404.7: 400, 1234: 1200, 41280: 41000, 313930: 310000} {
		if got := roughly(hectares); got != want {
			t.Errorf("%v ha: %v, want %v", hectares, got, want)
		}
	}
}

func TestFireNumber(t *testing.T) {
	for id, want := range map[string]string{"THU_FIRE_036": "THU 036", "26LA-BOURNE": "26LA-BOURNE"} {
		if got := fireNumber(id); got != want {
			t.Errorf("fireNumber(%q) = %q, want %q", id, got, want)
		}
	}
}
