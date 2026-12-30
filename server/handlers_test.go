package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func newTestServer(t *testing.T) (*httptest.Server, string) {
	t.Helper()
	dir := t.TempDir()
	ts := httptest.NewServer((&Server{store: NewMemoryStore(), regionsDir: dir}).Routes())
	t.Cleanup(ts.Close)
	return ts, dir
}

const report = `{"id":"e1","kind":"report","hazardId":"h1","deviceId":"a",
  "at":"2026-11-19T12:00:00Z","lat":45.42,"lon":-75.69,"payload":{"type":"flood"}}`
const vote = `{"id":"e2","kind":"vote","hazardId":"h1","deviceId":"b",
  "at":"2026-11-19T12:05:00Z","payload":{"kind":"confirm"}}`

func post(t *testing.T, url, body string) *http.Response {
	t.Helper()
	resp, err := http.Post(url+"/v1/events", "application/json", strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	return resp
}

func decode[T any](t *testing.T, resp *http.Response) T {
	t.Helper()
	defer resp.Body.Close()
	var v T
	if err := json.NewDecoder(resp.Body).Decode(&v); err != nil {
		t.Fatal(err)
	}
	return v
}

type page struct {
	Events []Event `json:"events"`
	Cursor int64   `json:"cursor"`
}

func TestEventsRoundTripAndIdempotency(t *testing.T) {
	ts, _ := newTestServer(t)

	first := decode[map[string]int](t, post(t, ts.URL, `{"events":[`+report+`,`+vote+`]}`))
	if first["added"] != 2 {
		t.Fatalf("added = %d, want 2", first["added"])
	}
	// A retry after a dropped connection must not duplicate anything.
	retry := decode[map[string]int](t, post(t, ts.URL, `{"events":[`+report+`,`+vote+`]}`))
	if retry["added"] != 0 {
		t.Fatalf("retry added = %d, want 0", retry["added"])
	}

	resp, _ := http.Get(ts.URL + "/v1/events?since=0")
	got := decode[page](t, resp)
	if len(got.Events) != 2 || got.Cursor == 0 {
		t.Fatalf("got %d events, cursor %d; want 2 and somewhere to resume from", len(got.Events), got.Cursor)
	}

	resp, _ = http.Get(fmt.Sprintf("%s/v1/events?since=%d", ts.URL, got.Cursor))
	if after := decode[page](t, resp); len(after.Events) != 0 || after.Cursor != got.Cursor {
		t.Fatalf("after cursor: %d events, cursor %d", len(after.Events), after.Cursor)
	}
	resp, _ = http.Get(fmt.Sprintf("%s/v1/events?since=%d", ts.URL, got.Cursor-1))
	if last := decode[page](t, resp); len(last.Events) != 1 || last.Events[0].ID != "e2" {
		t.Fatalf("from one before the end: %v, want only the vote", last.Events)
	}
}

// The log is lost with the process, but the phones keep their place in it.
func TestPhonesMissNothingWhenTheServerRestarts(t *testing.T) {
	ctx, start := context.Background(), time.Date(2026, 12, 23, 0, 0, 0, 0, time.UTC)
	before := newMemoryStoreAt(start)
	before.Append(ctx, []Event{{ID: "1"}, {ID: "2"}, {ID: "3"}})
	_, cursor, _ := before.Since(ctx, 0, nil, 10)

	after := newMemoryStoreAt(start.Add(time.Minute))
	after.Append(ctx, []Event{{ID: "4"}, {ID: "5"}})
	// The second is the small number phones have from before this numbering.
	for _, old := range []int64{cursor, 7} {
		if events, _, _ := after.Since(ctx, old, nil, 10); len(events) != 2 {
			t.Errorf("since %d: %d events, want both", old, len(events))
		}
	}
}

func TestBBoxIncludesVotesOfHazardsInside(t *testing.T) {
	ts, _ := newTestServer(t)
	post(t, ts.URL, `{"events":[`+report+`,`+vote+`]}`).Body.Close()

	resp, _ := http.Get(ts.URL + "/v1/events?bbox=-76,45,-75,46")
	if inside := decode[page](t, resp); len(inside.Events) != 2 {
		t.Fatalf("inside bbox: %d events, want 2 (report + its vote)", len(inside.Events))
	}
	resp, _ = http.Get(ts.URL + "/v1/events?bbox=0,0,1,1")
	if outside := decode[page](t, resp); len(outside.Events) != 0 {
		t.Fatalf("outside bbox: %d events, want 0", len(outside.Events))
	}
}

func TestRejectsInvalidEvents(t *testing.T) {
	ts, _ := newTestServer(t)
	cases := map[string]string{
		"bad kind":       `{"id":"x","kind":"delete","hazardId":"h","deviceId":"d","at":"2026-11-19T12:00:00Z","payload":{}}`,
		"report no lat":  `{"id":"x","kind":"report","hazardId":"h","deviceId":"d","at":"2026-11-19T12:00:00Z","payload":{}}`,
		"lat range":      `{"id":"x","kind":"report","hazardId":"h","deviceId":"d","at":"2026-11-19T12:00:00Z","lat":91,"lon":0,"payload":{}}`,
		"missing device": `{"id":"x","kind":"vote","hazardId":"h","at":"2026-11-19T12:00:00Z","payload":{}}`,
	}
	for name, event := range cases {
		t.Run(name, func(t *testing.T) {
			resp := post(t, ts.URL, `{"events":[`+event+`]}`)
			resp.Body.Close()
			if resp.StatusCode != http.StatusBadRequest {
				t.Fatalf("status = %d, want 400", resp.StatusCode)
			}
		})
	}
}

func TestRegionFilesSupportRangeRequests(t *testing.T) {
	ts, dir := newTestServer(t)
	content := bytes.Repeat([]byte("0123456789"), 100)
	os.WriteFile(filepath.Join(dir, "ottawa.pmtiles"), content, 0o644)
	os.WriteFile(filepath.Join(dir, "ottawa.pois.json"), []byte(`{"pois":[]}`), 0o644)

	req, _ := http.NewRequest("GET", ts.URL+"/regions/ottawa.pmtiles", nil)
	req.Header.Set("Range", "bytes=10-19")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusPartialContent || string(body) != "0123456789" {
		t.Fatalf("range: status %d body %q", resp.StatusCode, body)
	}
	if resp.Header.Get("Access-Control-Expose-Headers") == "" {
		t.Fatal("CORS expose headers missing; browsers could not read Content-Range")
	}

	resp, _ = http.Get(ts.URL + "/regions/index.json")
	index := decode[struct {
		Regions map[string]struct {
			PmtilesBytes int64 `json:"pmtilesBytes"`
		} `json:"regions"`
	}](t, resp)
	if index.Regions["ottawa"].PmtilesBytes != 1000 {
		t.Fatalf("index = %v", index)
	}
}

func TestRegionFilesRejectTraversal(t *testing.T) {
	ts, _ := newTestServer(t)
	for _, name := range []string{"..%2Fmain.go", "secret.txt", "OTTAWA.pmtiles"} {
		resp, _ := http.Get(ts.URL + "/regions/" + name)
		resp.Body.Close()
		if resp.StatusCode != http.StatusNotFound {
			t.Errorf("%s: status %d, want 404", name, resp.StatusCode)
		}
	}
}

func TestCredentialsOnlyReachAppsThatAskForThem(t *testing.T) {
	ts, _ := newTestServer(t)
	credential := `{"id":"c1","kind":"credential","hazardId":"credential:a","deviceId":"a",
  "at":"2026-11-20T12:00:00Z","payload":{"type":"training"}}`
	resp := post(t, ts.URL, `{"events":[`+report+`,`+credential+`]}`)
	resp.Body.Close()
	if resp.StatusCode >= 300 {
		t.Fatalf("POST: %d", resp.StatusCode)
	}

	count := func(query string) int {
		resp, err := http.Get(ts.URL + "/v1/events?since=0" + query)
		if err != nil {
			t.Fatal(err)
		}
		return len(decode[struct {
			Events []Event `json:"events"`
		}](t, resp).Events)
	}
	if n := count(""); n != 1 {
		t.Errorf("an old app (no kinds) got %d events, want only the report", n)
	}
	if n := count("&kinds=report,vote,credential"); n != 2 {
		t.Errorf("a new app got %d events, want 2", n)
	}
}

func TestSamplesNeedAPlaceAndOnlyReachAppsThatReadThem(t *testing.T) {
	ts, _ := newTestServer(t)
	sample := `{"id":"s1","kind":"sample","hazardId":"sample-1","deviceId":"a","lat":40.8,"lon":-91.26,
  "at":"2026-11-25T16:00:00Z","payload":{"contaminant":"lead","value":420,"lat":40.8,"lon":-91.26}}`
	resp := post(t, ts.URL, `{"events":[`+sample+`]}`)
	resp.Body.Close()
	if resp.StatusCode >= 300 {
		t.Fatalf("POST sample: %d", resp.StatusCode)
	}

	nowhere := `{"id":"s2","kind":"sample","hazardId":"sample-2","deviceId":"a",
  "at":"2026-11-25T16:00:00Z","payload":{"contaminant":"lead","value":420}}`
	resp = post(t, ts.URL, `{"events":[`+nowhere+`]}`)
	resp.Body.Close()
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("a sample without a place: %d, want 400", resp.StatusCode)
	}

	count := func(query string) int {
		resp, err := http.Get(ts.URL + "/v1/events?since=0" + query)
		if err != nil {
			t.Fatal(err)
		}
		return len(decode[struct {
			Events []Event `json:"events"`
		}](t, resp).Events)
	}
	if n := count("&kinds=report,vote,credential"); n != 0 {
		t.Errorf("an app that can't read samples got %d events", n)
	}
	if n := count("&kinds=report,vote,credential,sample"); n != 1 {
		t.Errorf("a new app got %d samples, want 1", n)
	}
}

func TestSignsNeedAPlaceAndOnlyReachAppsThatReadThem(t *testing.T) {
	ts, _ := newTestServer(t)
	send := func(place string) int {
		resp := post(t, ts.URL, `{"events":[{"id":"t1","kind":"sign","hazardId":"sign-1","deviceId":"a",`+place+`
  "at":"2026-12-30T16:00:00Z","payload":{"sign":"light"}}]}`)
		resp.Body.Close()
		return resp.StatusCode
	}
	if code := send(""); code != http.StatusBadRequest {
		t.Fatalf("a sign without a place: %d, want 400", code)
	}
	if code := send(`"lat":45.4,"lon":-75.7,`); code != http.StatusOK {
		t.Fatalf("POST sign: %d", code)
	}
	for kinds, want := range map[string]int{"": 0, "&kinds=report,vote,credential,sample": 0, "&kinds=report,vote,credential,sample,sign": 1} {
		got := decode[struct {
			Events []Event `json:"events"`
		}](t, fetch(t, ts.URL+"/v1/events?since=0"+kinds)).Events
		if len(got) != want {
			t.Errorf("%q got %d signs, want %d", kinds, len(got), want)
		}
	}
}

func TestIndexNamesTheNewestPlanetBuild(t *testing.T) {
	builds := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("User-Agent") != "holdfast-server" {
			http.Error(w, "forbidden", http.StatusForbidden) // as the real list does
			return
		}
		w.Write([]byte(`[{"key":"20231023.pmtiles"},{"key":"20261123.pmtiles"},{"key":"20261124.pmtiles"}]`))
	}))
	t.Cleanup(builds.Close)

	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	planet := &PlanetSource{buildsURL: builds.URL, client: builds.Client()}
	if err := planet.Refresh(ctx); err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer((&Server{store: NewMemoryStore(), regionsDir: t.TempDir(), planet: planet}).Routes())
	t.Cleanup(ts.Close)

	resp, _ := http.Get(ts.URL + "/regions/index.json")
	index := decode[struct {
		Planet string `json:"planet"`
	}](t, resp)
	if index.Planet != "https://build.protomaps.com/20261124.pmtiles" {
		t.Fatalf("planet = %q", index.Planet)
	}

	// A failed refresh keeps the last good answer.
	builds.Close()
	if err := planet.Refresh(ctx); err == nil {
		t.Fatal("expected an error with the list unreachable")
	}
	if planet.URL() != "https://build.protomaps.com/20261124.pmtiles" {
		t.Fatalf("lost the planet URL after a failed refresh: %q", planet.URL())
	}
}

func TestPlanetProxyPassesOnlyBoundedRanges(t *testing.T) {
	var gotRange string
	build := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotRange = r.Header.Get("Range")
		w.Header().Set("Content-Range", "bytes 0-6/140000000000")
		w.WriteHeader(http.StatusPartialContent)
		w.Write([]byte("PMTiles"))
	}))
	t.Cleanup(build.Close)
	planet := &PlanetSource{client: build.Client(), url: build.URL + "/20261124.pmtiles"}
	ts := httptest.NewServer((&Server{store: NewMemoryStore(), regionsDir: t.TempDir(), planet: planet}).Routes())
	t.Cleanup(ts.Close)

	get := func(rangeHeader string) *http.Response {
		req, _ := http.NewRequest("GET", ts.URL+"/regions/planet.pmtiles", nil)
		if rangeHeader != "" {
			req.Header.Set("Range", rangeHeader)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}

	resp := get("bytes=0-6")
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusPartialContent || string(body) != "PMTiles" || gotRange != "bytes=0-6" {
		t.Fatalf("proxied range: %d %q (upstream saw %q)", resp.StatusCode, body, gotRange)
	}
	if resp.Header.Get("Access-Control-Allow-Origin") != "*" {
		t.Fatal("no CORS header: the web app is the reason this exists")
	}

	for _, bad := range []string{"", "bytes=0-", "bytes=0-99999999999"} {
		resp := get(bad)
		resp.Body.Close()
		if resp.StatusCode != http.StatusRequestedRangeNotSatisfiable {
			t.Errorf("Range %q: status %d, want 416", bad, resp.StatusCode)
		}
	}
}
