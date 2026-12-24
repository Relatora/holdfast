package main

import (
	"context"
	"testing"
	"time"
)

var eruptionDay = time.Date(2026, 12, 24, 12, 0, 0, 0, time.UTC)

func semeru(at time.Time, topFeet float64, moves string) WorldEvent {
	return WorldEvent{
		ID: "ash:semeru:1", Kind: "eruption", Name: "Semeru", Lat: -8.1, Lon: 112.92, Level: 2,
		From: at.Add(-72 * time.Hour), At: at, URL: "https://aviationweather.gov/gfa/#isigmet",
		Facts: map[string]any{"ashTopM": topFeet * 0.3048, "ashMoves": moves},
	}
}

func over(e WorldEvent) WorldEvent {
	till := e.At.Add(ashQuiet)
	e.Till = &till
	return e
}

type eruptionFixture struct {
	store *MemoryStore
	feed  *EruptionFeed
}

func newEruptionFixture() *eruptionFixture {
	store := NewMemoryStore()
	return &eruptionFixture{store, NewEruptionFeed(store)}
}

// publish returns what that added to the log.
func (x *eruptionFixture) publish(t *testing.T, now time.Time, list ...WorldEvent) []Event {
	t.Helper()
	before := len(x.store.events)
	if _, err := x.feed.Publish(context.Background(), list, now); err != nil {
		t.Fatal(err)
	}
	return x.store.events[before:]
}

func kinds(t *testing.T, events []Event) (said string) {
	t.Helper()
	for _, e := range events {
		if e.Kind == "vote" {
			said += payloadOf(t, e)["kind"].(string) + " "
		} else {
			said += e.Kind + " "
		}
	}
	return said
}

func TestEruptionBecomesAnOfficialReport(t *testing.T) {
	x := newEruptionFixture()
	// The warning holds for another four hours: the last word on it is now.
	events := x.publish(t, eruptionDay, semeru(eruptionDay.Add(4*time.Hour), 15000, "NE"))
	if got := kinds(t, events); got != "confirm report " {
		t.Fatalf("events: %s", got)
	}
	e := events[1]
	p := payloadOf(t, e)
	if e.HazardID != "volcano:semeru" || e.DeviceID != "volcano" || p["type"] != "volcanicEruption" || p["official"] != true ||
		p["severity"] != "high" || p["reportedAt"] != "2026-12-24T12:00:00Z" {
		t.Fatalf("event = %+v, payload = %s", e, e.Payload)
	}
	details := p["details"].(map[string]any)
	eruption := details["eruption"].(map[string]any)
	if eruption["name"] != "Semeru" || eruption["ashTopM"] != 4600.0 || eruption["ashMoves"] != "NE" {
		t.Fatalf("eruption = %v", eruption)
	}
	if _, wind := details["wind"]; wind {
		t.Fatal("a wind would have the app say when ash lands in towns that never see any")
	}
	if want := "Semeru volcano, ash up to 4600 m moving NE"; p["description"] != want {
		t.Fatalf("description = %q", p["description"])
	}
}

func TestEruptionIsSentAgainOnlyWhenItMatters(t *testing.T) {
	x := newEruptionFixture()
	x.publish(t, eruptionDay, semeru(eruptionDay, 15000, "NE"))
	next := eruptionDay.Add(6 * time.Hour)
	if events := x.publish(t, next, semeru(next, 15000, "NE")); len(events) != 0 {
		t.Fatalf("nothing changed, and it sent %s", kinds(t, events))
	}
	if got := kinds(t, x.publish(t, next, semeru(next, 15000, "SW"))); got != "report " {
		t.Fatalf("the ash turned: %s", got)
	}
	later := next.Add(eruptionRepeat)
	if got := kinds(t, x.publish(t, later, semeru(later, 15000, "SW"))); got != "report " {
		t.Fatalf("phones would let it expire: %s", got)
	}
}

func TestEruptionEndsAndCanStartAgain(t *testing.T) {
	x := newEruptionFixture()
	e := semeru(eruptionDay, 15000, "NE")
	x.publish(t, eruptionDay, e)
	quiet := eruptionDay.Add(ashQuiet + time.Hour)
	if got := kinds(t, x.publish(t, quiet, over(e))); got != "clear " {
		t.Fatalf("over: %s", got)
	}
	if got := kinds(t, x.publish(t, quiet, over(e))); got != "" {
		t.Fatalf("said twice: %s", got)
	}
	// Both are in the picture then, the new one after the old.
	again := quiet.Add(48 * time.Hour)
	if got := kinds(t, x.publish(t, again, semeru(again, 20000, "N"), over(e))); got != "confirm report " {
		t.Fatalf("again: %s", got)
	}
}

// A run that starts afresh doesn't know what the last one said.
func TestEruptionThatEndedBetweenRunsIsTakenBackOnce(t *testing.T) {
	x := newEruptionFixture()
	ended := over(semeru(eruptionDay, 15000, "NE"))
	now := ended.Till.Add(5 * time.Hour)
	if got := kinds(t, x.publish(t, now, ended)); got != "clear " {
		t.Fatalf("got %s", got)
	}
	x.feed = NewEruptionFeed(x.store)
	if got := kinds(t, x.publish(t, now.Add(time.Hour), ended)); got != "" {
		t.Fatalf("a second time: %s", got)
	}
}

func TestVolcanoAlertStandsUntilItIsLowered(t *testing.T) {
	x := newEruptionFixture()
	alert := WorldEvent{
		ID: "usgs-volcano:311120", Kind: "eruption", Name: "Great Sitkin", Lat: 52.08, Lon: -176.11, Level: 2,
		From: eruptionDay.Add(-30 * 24 * time.Hour), At: eruptionDay.Add(-30 * 24 * time.Hour),
		Facts: map[string]any{"alert": "orange"}, URL: "https://volcanoes.usgs.gov/hans-public/notice/1",
	}
	events := x.publish(t, eruptionDay, alert)
	p := payloadOf(t, events[1])
	// A month old, and still in force.
	if p["reportedAt"] != "2026-12-24T00:00:00Z" || p["details"].(map[string]any)["source"].(map[string]any)["name"] != "U.S. Geological Survey" {
		t.Fatalf("payload = %v", p)
	}
	sent := ""
	for day := 1; day <= 4; day++ {
		sent += kinds(t, x.publish(t, eruptionDay.Add(time.Duration(day)*24*time.Hour), alert))
	}
	if sent != "report report " {
		t.Fatalf("four days later: %s", sent)
	}
	// One empty answer is a fault at the source; three are news.
	after := eruptionDay.Add(97 * time.Hour)
	if got := kinds(t, x.publish(t, after)) + kinds(t, x.publish(t, after)); got != "" {
		t.Fatalf("too soon: %s", got)
	}
	if got := kinds(t, x.publish(t, after)); got != "clear " {
		t.Fatalf("lowered: %s", got)
	}
}

func TestNobodyElseSpeaksForAVolcano(t *testing.T) {
	x := newEruptionFixture()
	report := x.publish(t, eruptionDay, semeru(eruptionDay, 15000, "NE"))[1]
	kept, err := fromPublic([]Event{report, feedVote("somebody", report.HazardID, "clear", eruptionDay)})
	if err != nil || len(kept) != 0 {
		t.Fatalf("kept %v, %v", kept, err)
	}
}
