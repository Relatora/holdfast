package main

import (
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"testing"
	"time"
)

// slowRoads is a counter whose clock the test turns.
func slowRoads(drivers int) (*Speeds, *time.Time) {
	now := time.Date(2026, 12, 26, 8, 0, 0, 0, time.UTC)
	s := NewSpeeds(drivers)
	s.now = func() time.Time { return now }
	return s, &now
}

func drove(road string, pace float64) Drove { return Drove{In: "43,-83", Road: road, Pace: pace} }

func addr(s string) netip.Addr { return netip.MustParseAddr(s) }

func TestSlowTakesTwoPeopleWhoAgree(t *testing.T) {
	s, _ := slowRoads(2)
	for range 10 {
		s.Add(addr("10.0.0.1"), drove("a", 0.2))
	}
	if got := s.Slow("43,-83"); len(got) != 0 {
		t.Fatalf("one voice, however often: %v", got)
	}
	s.Add(addr("10.0.0.2"), drove("a", 0.4))
	if got := s.Slow("43,-83"); got["a"] != 0.4 {
		t.Fatalf("two agree: %v, want the milder of the two", got)
	}
	// One of them drives through: nobody stands there after all.
	s.Add(addr("10.0.0.2"), drove("a", 1))
	if got := s.Slow("43,-83"); len(got) != 0 {
		t.Fatalf("the newest word of each counts: %v", got)
	}
	if got := s.Slow("44,-83"); len(got) != 0 {
		t.Fatalf("another square: %v", got)
	}
}

func TestAFewFakesDontOutvoteTheRoad(t *testing.T) {
	s, _ := slowRoads(2)
	for i := range 3 {
		s.Add(addr(fmt.Sprintf("10.0.1.%d", i)), drove("a", 0))
	}
	for i := range 4 {
		s.Add(addr(fmt.Sprintf("10.0.2.%d", i)), drove("a", 0.95))
	}
	if got := s.Slow("43,-83"); len(got) != 0 {
		t.Fatalf("most drove on: %v", got)
	}
}

func TestSpeedsAreForgotten(t *testing.T) {
	s, now := slowRoads(2)
	s.Add(addr("10.0.0.1"), drove("a", 0.2))
	*now = now.Add(10 * time.Minute)
	s.Add(addr("10.0.0.2"), drove("a", 0.2))
	if len(s.Slow("43,-83")) != 1 {
		t.Fatal("both are still fresh")
	}
	*now = now.Add(6 * time.Minute)
	if got := s.Slow("43,-83"); len(got) != 0 {
		t.Fatalf("the first has run out: %v", got)
	}
	*now = now.Add(speedLasts)
	s.sweep(*now)
	if len(s.squares) != 0 || s.roads != 0 {
		t.Fatalf("kept: %d squares, %d roads", len(s.squares), s.roads)
	}
}

func TestNobodyCanBeFollowedFromRoadToRoad(t *testing.T) {
	s, _ := slowRoads(2)
	s.Add(addr("10.0.0.1"), drove("a", 0.2))
	s.Add(addr("10.0.0.1"), drove("b", 0.2))
	roads := s.squares["43,-83"]
	if roads["a"].voices[0].who == roads["b"].voices[0].who {
		t.Fatal("the same number on two roads")
	}
}

func TestOneHouseholdIsOneVoice(t *testing.T) {
	s, _ := slowRoads(2)
	// A phone has as many addresses of the newer kind as it likes.
	s.Add(addr("2001:db8:1:2::1"), drove("a", 0.2))
	s.Add(addr("2001:db8:1:2:ffff::9"), drove("a", 0.2))
	s.Add(addr("10.0.0.1"), drove("b", 0.2))
	s.Add(addr("::ffff:10.0.0.1"), drove("b", 0.2))
	if got := s.Slow("43,-83"); len(got) != 0 {
		t.Fatalf("counted twice: %v", got)
	}
	s.Add(addr("2001:db8:1:3::1"), drove("a", 0.2))
	if len(s.Slow("43,-83")) != 1 {
		t.Fatal("next door is somebody else")
	}
}

func TestOneAddressCanOnlySaySoMuch(t *testing.T) {
	s, now := slowRoads(2)
	taken := 0
	for i := range 1000 {
		if s.Add(addr("10.0.0.1"), drove(fmt.Sprint(i), 0)) {
			taken++
		}
	}
	if taken != speedsPerMinute {
		t.Fatalf("took %d in a minute", taken)
	}
	if !s.Add(addr("10.0.0.2"), drove("a", 0)) {
		t.Fatal("others go on")
	}
	*now = now.Add(time.Minute)
	if !s.Add(addr("10.0.0.1"), drove("a", 0)) {
		t.Fatal("and so does it, a minute later")
	}
}

func TestSpeedsOverHTTP(t *testing.T) {
	routes := (&Server{store: NewMemoryStore(), speeds: NewSpeeds(2), callerHeader: "CF-Connecting-IP"}).Routes()
	call := func(method, url, body, from string) (int, string) {
		r := httptest.NewRequest(method, url, strings.NewReader(body))
		if from != "" {
			r.Header.Set("CF-Connecting-IP", from)
		}
		w := httptest.NewRecorder()
		routes.ServeHTTP(w, r)
		b, _ := io.ReadAll(w.Result().Body)
		return w.Code, strings.TrimSpace(string(b))
	}
	const road = `{"in":"43,-83","road":"8593/19212/2/1","pace":0.25}`
	for _, from := range []string{"10.0.0.1", "10.0.0.2"} {
		if code, body := call("POST", "/v1/speeds", road, from); code != http.StatusNoContent {
			t.Fatalf("post: %d %s", code, body)
		}
	}
	code, body := call("GET", "/v1/traffic?in=43,-83_43,-82", "", "")
	if code != 200 || body != `{"slow":{"43,-83":{"8593/19212/2/1":0.25}}}` {
		t.Fatalf("get: %d %s", code, body)
	}
	for name, bad := range map[string][2]string{
		"too fast":     {`{"in":"43,-83","road":"a","pace":9}`, "10.0.0.1"},
		"backwards":    {`{"in":"43,-83","road":"a","pace":-1}`, "10.0.0.1"},
		"no square":    {`{"in":"Sarnia","road":"a","pace":1}`, "10.0.0.1"},
		"not a road":   {`{"in":"43,-83","road":"A B","pace":1}`, "10.0.0.1"},
		"not JSON":     {`hello`, "10.0.0.1"},
		"from nowhere": {road, ""},
	} {
		if code, _ := call("POST", "/v1/speeds", bad[0], bad[1]); code != http.StatusBadRequest {
			t.Errorf("%s: %d", name, code)
		}
	}
	for _, in := range []string{"", "here", strings.Repeat("43,-83_", 30) + "43,-83"} {
		if code, _ := call("GET", "/v1/traffic?in="+in, "", ""); code != http.StatusBadRequest {
			t.Errorf("in=%.20q: %d", in, code)
		}
	}
	// Without a proxy in front, a header proves nothing.
	open := &Server{}
	r := httptest.NewRequest("POST", "/", nil)
	r.RemoteAddr = "10.0.0.9:5000"
	r.Header.Set("CF-Connecting-IP", "10.0.0.1")
	if a, ok := open.caller(r); !ok || a != addr("10.0.0.9") {
		t.Fatalf("caller = %v", a)
	}
}
