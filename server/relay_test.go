package main

import (
	"compress/gzip"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// elsewhere answers for every site, in place of the internet.
type elsewhere func(*http.Request) (int, string, string)

func (e elsewhere) RoundTrip(r *http.Request) (*http.Response, error) {
	code, kind, body := e(r)
	if code == 0 {
		return nil, io.ErrUnexpectedEOF
	}
	return &http.Response{StatusCode: code, Header: http.Header{"Content-Type": {kind}}, Body: io.NopCloser(strings.NewReader(body)), Request: r}, nil
}

func relayOf(e elsewhere) (*Server, *time.Time) {
	now := time.Date(2026, 12, 31, 12, 0, 0, 0, time.UTC)
	r := newRelay()
	r.client.Transport = e
	r.now = func() time.Time { return now }
	return &Server{store: NewMemoryStore(), relays: r}, &now
}

func ask(s *Server, path string, accept string) *httptest.ResponseRecorder {
	w, r := httptest.NewRecorder(), httptest.NewRequest("GET", path, nil)
	r.Header.Set("Accept-Encoding", accept)
	s.Routes().ServeHTTP(w, r)
	return w
}

func TestCanadasAlertsArePassedOn(t *testing.T) {
	var asked []string
	s, now := relayOf(func(r *http.Request) (int, string, string) {
		asked = append(asked, r.URL.String())
		return 200, "application/atom+xml", "<feed/>"
	})
	w := ask(s, "/v1/alert-ready/rss1/", "gzip")
	z, err := gzip.NewReader(w.Body)
	if err != nil {
		t.Fatal(err)
	}
	if body, _ := io.ReadAll(z); string(body) != "<feed/>" || w.Header().Get("Access-Control-Allow-Origin") != "*" {
		t.Fatalf("got %q, %v", body, w.Header())
	}
	// The next one within the minute doesn't trouble them again.
	*now = now.Add(50 * time.Second)
	if w := ask(s, "/v1/alert-ready/rss1/", ""); w.Body.String() != "<feed/>" {
		t.Fatalf("got %q", w.Body)
	}
	*now = now.Add(20 * time.Second)
	ask(s, "/v1/alert-ready/rss1/", "")
	ask(s, "/v1/alert-ready/capcp1/2026-12-31/2026_12_31T00_27_57_00_00Iurn_oid_2.49.0.1.124.18.2026.xml", "")
	want := "https://rss1.naad-adna.pelmorex.com/ https://rss1.naad-adna.pelmorex.com/ https://capcp1.naad-adna.pelmorex.com/2026-12-31/2026_12_31T00_27_57_00_00Iurn_oid_2.49.0.1.124.18.2026.xml"
	if got := strings.Join(asked, " "); got != want {
		t.Errorf("asked for %s", got)
	}
}

func TestOnlyWhatIsMeantIsPassedOn(t *testing.T) {
	s, _ := relayOf(func(r *http.Request) (int, string, string) {
		t.Errorf("asked for %s", r.URL)
		return 200, "text/html", "no"
	})
	for _, path := range []string{
		"/v1/alert-ready/", "/v1/alert-ready/example.com/", "/v1/alert-ready/rss1/other", "/v1/alert-ready/capcp1/a/b/c.xml",
		"/v1/alert-ready/capcp1/%2e%2e/x.xml?y", "/v1/alert-ready/evil.com%2Frss1/",
		"/app/fonts/", "/app/fonts/css", "/app/fonts/noto/v1/a.html", "/app/fonts/noto/v1/a%2Fb.woff2",
	} {
		if w := ask(s, path, ""); w.Code == 200 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
}

func TestOneRequestForEverybodyWhoWaits(t *testing.T) {
	var times atomic.Int32
	gate := make(chan struct{})
	s, now := relayOf(func(r *http.Request) (int, string, string) {
		times.Add(1)
		<-gate
		return 200, "font/woff2", "letters"
	})
	routes, path := s.Routes(), "/app/fonts/notosansarabic/v33/abc.woff2"
	var all sync.WaitGroup
	for range 20 {
		all.Go(func() {
			w := httptest.NewRecorder()
			routes.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
			if w.Code != 200 || w.Body.String() != "letters" || !strings.Contains(w.Header().Get("Cache-Control"), "immutable") {
				t.Errorf("got %d %q", w.Code, w.Body)
			}
		})
	}
	close(gate)
	all.Wait()
	*now = now.Add(23 * time.Hour)
	ask(s, path, "")
	if times.Load() != 1 {
		t.Errorf("asked %d times", times.Load())
	}
}

func TestAFailureIsTriedAgainSoon(t *testing.T) {
	code := 0
	s, now := relayOf(func(*http.Request) (int, string, string) { return code, "font/woff2", "letters" })
	path := "/app/fonts/notosans/v1/abc.woff2"
	if w := ask(s, path, ""); w.Code != 502 {
		t.Fatalf("got %d", w.Code)
	}
	code = 404
	*now = now.Add(11 * time.Second)
	if w := ask(s, path, ""); w.Code != 404 || w.Header().Get("Cache-Control") != "" {
		t.Fatalf("got %d %v", w.Code, w.Header())
	}
	code = 200
	*now = now.Add(11 * time.Second)
	if w := ask(s, path, ""); w.Code != 200 {
		t.Fatalf("got %d", w.Code)
	}
}

func TestTheRelayForgetsBeforeItIsFull(t *testing.T) {
	big := strings.Repeat("x", 5<<20)
	s, now := relayOf(func(*http.Request) (int, string, string) { return 200, "font/woff2", big })
	for i := range 30 {
		*now = now.Add(time.Second)
		if w := ask(s, "/app/fonts/notosans/v1/"+string(rune('a'+i%26))+strings.Repeat("z", i)+".woff2", ""); w.Code != 200 {
			t.Fatalf("got %d", w.Code)
		}
	}
	if r := s.relays; r.size > maxRelay || r.size != len(r.kept)*len(big) {
		t.Errorf("%d bytes of %d things are kept", r.size, len(r.kept))
	}
}
