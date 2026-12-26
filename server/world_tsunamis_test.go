package main

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"
)

// tsunamiServer answers as tsunami.gov did in November and December 2026,
// with what it had by the time clock says. The messages in testdata are the
// real ones, without their signatures. The first two of November had dropped
// off the real list by the time it was saved, and are put back.
func tsunamiServer(t *testing.T, clock *time.Time) *tsunamiSource {
	t.Helper()
	page, err := os.ReadFile("testdata/tsunami/list.html")
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/php/esri.php" {
			for i, row := range strings.Split(string(page), "<tr") {
				if i > 0 {
					if at := tsunamiCell.FindStringSubmatch(row); at != nil {
						text := strings.Join(strings.Fields(htmlTag.ReplaceAllString(at[1], " ")), " ")
						if sent, err := time.Parse("01-02-2006 15:04:05", text); err == nil && sent.After(*clock) {
							continue
						}
					}
					fmt.Fprint(w, "<tr")
				}
				fmt.Fprint(w, row)
			}
			return
		}
		serveTsunami(w, r)
	}))
	t.Cleanup(srv.Close)
	return newTsunamiSource(srv.Client(), srv.URL)
}

func serveTsunami(w http.ResponseWriter, r *http.Request) {
	p := strings.Split(r.URL.Path, "/")
	http.ServeFile(w, r, "testdata/tsunami/"+p[len(p)-4]+"-"+p[len(p)-3]+".xml")
}

// The Kuril Islands, 18 December 2026: a threat for Japan, then three
// statements for other coasts that had nothing to fear, then the end of it.
func TestAStatementForAnotherCoastDoesNotEndATsunamiThreat(t *testing.T) {
	var now time.Time
	source := tsunamiServer(t, &now)
	for _, step := range []struct {
		at     string
		events int
		state  any
		ended  any
	}{
		{"12:58", 0, nil, nil},
		{"13:05", 1, "threat", nil},
		{"13:10", 1, "threat", nil}, // Hawaii, Samoa, Guam and Alaska have had theirs
		{"13:34", 1, "threat", nil}, // and Hawaii a second one
		{"13:38", 1, "threat", "passed"},
	} {
		now, _ = time.Parse("2006-01-02 15:04", "2026-12-18 "+step.at)
		events, err := source.read(context.Background(), now)
		if err != nil {
			t.Fatalf("%s: %v", step.at, err)
		}
		if len(events) != step.events {
			t.Fatalf("%s: got %d events, want %d: %+v", step.at, len(events), step.events, events)
		}
		if step.events == 0 {
			continue
		}
		e := events[0]
		if e.Facts["state"] != step.state || e.Facts["ended"] != step.ended || (e.Till != nil) != (step.ended != nil) || e.Level != 3 {
			t.Errorf("%s: %+v", step.at, e)
		}
		if step.ended == nil && e.Facts["says"] != "Coasts named: Japan." {
			t.Errorf("%s: says %q", step.at, e.Facts["says"])
		}
		if e.Name != "Kuril Islands" || e.Facts["magnitude"] != 7.2 || e.Lat != 43.8 || e.Lon != 147.7 {
			t.Errorf("%s: %+v", step.at, e)
		}
	}
}

// The Aleutians, 30 November 2026: a warning from one centre while the other
// was still looking, then an advisory, then nothing.
func TestATsunamiIsAsGraveAsTheGravestMessageThatHolds(t *testing.T) {
	var now time.Time
	source := tsunamiServer(t, &now)
	id := ""
	for _, step := range []struct {
		at    string
		state string
		level int
		ended any
	}{
		{"03:20", "warning", 3, nil},
		{"04:20", "advisory", 2, nil},
		{"04:40", "advisory", 2, nil}, // the Pacific centre is done, Alaska's isn't
		{"05:05", "warning", 3, "cancelled"},
	} {
		now, _ = time.Parse("2006-01-02 15:04", "2026-11-30 "+step.at)
		events, err := source.read(context.Background(), now)
		if err != nil || len(events) != 1 {
			t.Fatalf("%s: got %+v, %v, want one event for both centres", step.at, events, err)
		}
		e := events[0]
		if e.Facts["state"] != step.state || e.Level != step.level || e.Facts["ended"] != step.ended {
			t.Errorf("%s: %+v", step.at, e)
		}
		if says, _ := e.Facts["says"].(string); step.ended == nil && !strings.Contains(says, "coastal areas of Alaska") {
			t.Errorf("%s: says %q", step.at, says)
		}
		if id != "" && e.ID != id {
			t.Errorf("%s: the id went from %s to %s", step.at, id, e.ID)
		}
		id = e.ID
	}
}

func TestATsunamiNobodySpeaksOfAnyMoreIsNotCalledOver(t *testing.T) {
	sent := time.Date(2026, 12, 18, 13, 4, 0, 0, time.UTC)
	m := tsunamiMessage{path: "PHEB/x/1/WEPA40", series: "PHEB/x/WEPA40", sent: sent, quake: sent, state: tsunamiThreat}
	if e := tsunamiEvents([]tsunamiMessage{m}, sent.Add(5*time.Hour)); e[0].Till != nil {
		t.Errorf("still on after five hours: %+v", e[0])
	}
	e := tsunamiEvents([]tsunamiMessage{m}, sent.Add(7*time.Hour))[0]
	if e.Till == nil || !e.Till.Equal(sent.Add(tsunamiSilence)) || e.Facts["ended"] != "silent" {
		t.Errorf("got %+v, want it to end in silence", e)
	}
}

func TestATsunamiWarningThatCannotBeReadIsStillShown(t *testing.T) {
	page, _ := os.ReadFile("testdata/tsunami/list.html")
	broken := true
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/php/esri.php":
			w.Write(page)
		case broken:
			http.Error(w, "busy", http.StatusServiceUnavailable)
		default:
			serveTsunami(w, r)
		}
	}))
	defer srv.Close()
	source := newTsunamiSource(srv.Client(), srv.URL)
	now := time.Date(2026, 12, 18, 13, 40, 0, 0, time.UTC)
	events, err := source.read(context.Background(), now)
	if err != nil || len(events) == 0 || events[len(events)-1].Till != nil {
		t.Fatalf("got %+v, %v, want the threat the list speaks of", events, err)
	}
	broken = false
	events, _ = source.read(context.Background(), now)
	if e := events[len(events)-1]; e.Facts["ended"] != "passed" {
		t.Errorf("got %+v, want it read again", e)
	}
}

func TestATsunamiPageWithoutMessagesIsNoAnswer(t *testing.T) {
	for _, page := range []string{"", "<table><tr><td>Down for maintenance</td></tr></table>"} {
		if m, err := tsunamiList([]byte(page)); err == nil {
			t.Errorf("%q: got %+v, want an error", page, m)
		}
	}
}

func TestReadTsunamiCAPTakesTheGravestPart(t *testing.T) {
	info := func(event string) string {
		return "<info><event>" + event + "</event><headline>There is a " + event + ".</headline></info>"
	}
	alert := func(status, kind string, parts ...string) string {
		return "<alert><status>" + status + "</status><msgType>" + kind + "</msgType>" + strings.Join(parts, "") + "</alert>"
	}
	for _, c := range []struct {
		body string
		want tsunamiState
	}{
		{alert("Actual", "Alert", info("Tsunami Watch"), info("Tsunami Warning"), info("Tsunami Advisory")), tsunamiWarning},
		{alert("Actual", "Update", info("Tsunami Cancellation"), info("Tsunami Advisory")), tsunamiAdvisory},
		{alert("Actual", "Alert", info("Tsunami Information")), tsunamiNone},
		{alert("Actual", "Cancel"), tsunamiPassed},
		{alert("Test", "Alert", info("Tsunami Warning")), tsunamiNone},
	} {
		if got, _, err := readTsunamiCAP([]byte(c.body)); got != c.want || err != nil {
			t.Errorf("%s: got %q, %v, want %q", c.body, got, err, c.want)
		}
	}
	for _, body := range []string{alert("Actual", "Alert"), alert("Actual", "Alert", info("Something new")), "not found"} {
		if got, _, err := readTsunamiCAP([]byte(body)); err == nil {
			t.Errorf("%s: got %q, want an error", body, got)
		}
	}
}
