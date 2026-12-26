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

// solarFile is a file of blocks from midnight on 23 December 2026, one grade
// each: 0 for quiet. What starts after [now] is predicted.
func solarFile(now time.Time, grades ...int) string {
	var rows []string
	at := time.Date(2026, 12, 23, 0, 0, 0, 0, time.UTC)
	for _, g := range grades {
		scale, is := "null", "observed"
		if g > 0 {
			scale = fmt.Sprintf(`"G%d"`, g)
		}
		if at.After(now) {
			is = "predicted"
		}
		rows = append(rows, fmt.Sprintf(`{"time_tag":%q,"kp":3.33,"observed":%q,"noaa_scale":%s}`, at.Format("2006-01-02T15:04:05"), is, scale))
		at = at.Add(solarBlock)
	}
	return "[" + strings.Join(rows, ",") + "]"
}

func readSolar(t *testing.T, body string, now time.Time) ([]WorldEvent, error) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, body) }))
	defer srv.Close()
	return solarStorms(srv.Client(), srv.URL)(context.Background(), now)
}

// The storm of 23 and 24 December 2026, as NOAA graded it: it let up three
// times, once for nine hours, and it was one storm.
func TestASolarStormThatLetsUpIsOneStorm(t *testing.T) {
	now := time.Date(2026, 12, 25, 1, 0, 0, 0, time.UTC)
	events, err := readSolar(t, solarFile(now, 0, 0, 0, 0, 0, 1, 0, 0, 0, 2, 1, 0, 1, 1, 2, 0, 0, 3), now)
	if err != nil {
		t.Fatal(err)
	}
	if len(events) != 1 {
		t.Fatalf("got %d storms, want 1: %+v", len(events), events)
	}
	e := events[0]
	if !e.From.Equal(time.Date(2026, 12, 23, 15, 0, 0, 0, time.UTC)) || e.Facts["g"] != 2 || e.Level != 1 {
		t.Errorf("storm = %+v, want a G2 from 15:00", e)
	}
	if e.Till == nil || !e.Till.Equal(time.Date(2026, 12, 24, 21, 0, 0, 0, time.UTC)) {
		t.Errorf("over at %v, want 21:00 on the 24th", e.Till)
	}
}

func TestASolarStormGoesOnUntilItsLastBlockIsOver(t *testing.T) {
	now := time.Date(2026, 12, 23, 10, 30, 0, 0, time.UTC)
	events, err := readSolar(t, solarFile(now, 0, 0, 0, 4, 5), now)
	if err != nil || len(events) != 1 {
		t.Fatalf("got %+v, %v", events, err)
	}
	if e := events[0]; e.Till != nil || e.Level != 3 || e.Facts["g"] != 4 || !e.At.Equal(now) {
		t.Errorf("storm = %+v, want a G4 going on: the G5 is only predicted", e)
	}
}

func TestSolarStormsADayApartAreTwo(t *testing.T) {
	now := time.Date(2026, 12, 24, 2, 0, 0, 0, time.UTC)
	events, _ := readSolar(t, solarFile(now, 1, 0, 0, 0, 0, 3, 0, 0, 0), now)
	if len(events) != 2 || events[0].ID == events[1].ID || events[1].Level != 2 {
		t.Errorf("got %+v, want two storms", events)
	}
}

func TestSolarFilesThatSayNothingAreNoAnswer(t *testing.T) {
	now := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	for name, body := range map[string]string{
		"old":           solarFile(now, 0, 1),
		"empty":         "[]",
		"unknown grade": strings.Replace(solarFile(now, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1), "G1", "GX", 1),
	} {
		if events, err := readSolar(t, body, now); err == nil {
			t.Errorf("%s: got %+v, want an error", name, events)
		}
	}
}
