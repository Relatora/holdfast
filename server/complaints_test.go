package main

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func aComplaint(by, about, reason string) Complaint {
	return Complaint{
		ID: by + "-" + about, About: about, Person: "liar", Kind: "Flood", Words: "All of town",
		Reason: reason, By: by, At: time.Date(2026, 12, 28, 12, 0, 0, 0, time.UTC),
	}
}

func complaintFile(t *testing.T) (*Complaints, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "new", "complaints.jsonl")
	c, err := NewComplaints(path)
	if err != nil {
		t.Fatal(err)
	}
	return c, path
}

var someone = netip.MustParseAddr("192.0.2.1")

func TestComplaintCountsOnceAlsoAfterARestart(t *testing.T) {
	c, path := complaintFile(t)
	for range 3 {
		if err := c.Add(someone, aComplaint("a", "r1", "untrue")); err != nil {
			t.Fatal(err)
		}
	}
	again, err := NewComplaints(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := again.Add(someone, aComplaint("a", "r1", "abuse")); err != nil {
		t.Fatal(err)
	}
	if err := again.Add(someone, aComplaint("b", "r1", "abuse")); err != nil {
		t.Fatal(err)
	}
	all, err := readComplaints(path)
	if err != nil || len(all) != 2 {
		t.Fatalf("want 2 complaints, got %d (%v)", len(all), err)
	}
}

func TestComplaintsHaveAnEnd(t *testing.T) {
	c, _ := complaintFile(t)
	now := time.Date(2026, 12, 28, 12, 0, 0, 0, time.UTC)
	c.now = func() time.Time { return now }
	for i := range complaintsPerHour {
		if err := c.Add(someone, aComplaint("a", fmt.Sprint(i), "spam")); err != nil {
			t.Fatal(err)
		}
	}
	if err := c.Add(someone, aComplaint("a", "more", "spam")); err != errTooMany {
		t.Fatalf("want errTooMany, got %v", err)
	}
	if err := c.Add(netip.MustParseAddr("192.0.2.2"), aComplaint("b", "more", "spam")); err != nil {
		t.Fatalf("somebody else still may: %v", err)
	}
	now = now.Add(time.Hour)
	if err := c.Add(someone, aComplaint("a", "more", "spam")); err != nil {
		t.Fatalf("an hour later they may again: %v", err)
	}
}

func TestPostComplaint(t *testing.T) {
	c, path := complaintFile(t)
	routes := (&Server{store: NewMemoryStore(), complaints: c}).Routes()
	post := func(body string) int {
		r := httptest.NewRequest("POST", "/v1/complaints", strings.NewReader(body))
		w := httptest.NewRecorder()
		routes.ServeHTTP(w, r)
		return w.Code
	}
	good := `{"id":"1","about":"r1","person":"p","kind":"Flood","words":"w","reason":"abuse","note":"n","by":"me","at":"2026-12-28T12:00:00Z"}`
	for body, want := range map[string]int{
		good: http.StatusNoContent,
		strings.Replace(good, "abuse", "because", 1):     http.StatusBadRequest,
		strings.Replace(good, `"by":"me",`, "", 1):       http.StatusBadRequest,
		`{"note":"` + strings.Repeat("x", 40_000) + `"}`: http.StatusBadRequest,
		"nonsense": http.StatusBadRequest,
		// The longest the app sends, in letters of three bytes.
		strings.NewReplacer("r1", strings.Repeat("字", 200), `"w"`, `"`+strings.Repeat("字", 1000)+`"`).Replace(good): http.StatusNoContent,
	} {
		if got := post(body); got != want {
			t.Errorf("%.60s: got %d, want %d", body, got, want)
		}
	}
	kept, err := os.ReadFile(path)
	if err != nil || strings.Contains(string(kept), "192.0.2.1") {
		t.Errorf("the file must not hold the caller's address: %s (%v)", kept, err)
	}

	// Nobody can read them back over the network, not even from the folder of
	// the maps, which is where they are kept unless told otherwise.
	served := (&Server{store: NewMemoryStore(), regionsDir: filepath.Dir(filepath.Dir(path))}).Routes()
	for _, name := range []string{"new/complaints.jsonl", "new%2Fcomplaints.jsonl", "complaints.jsonl", ".complaints/complaints.jsonl"} {
		w := httptest.NewRecorder()
		served.ServeHTTP(w, httptest.NewRequest("GET", "/regions/"+name, nil))
		if w.Code != http.StatusNotFound {
			t.Errorf("%s: got %d", name, w.Code)
		}
	}
	w := httptest.NewRecorder()
	routes.ServeHTTP(w, httptest.NewRequest("GET", "/v1/complaints", nil))
	if w.Code != http.StatusMethodNotAllowed {
		t.Errorf("GET: got %d", w.Code)
	}
	w = httptest.NewRecorder()
	(&Server{store: NewMemoryStore()}).Routes().ServeHTTP(w, httptest.NewRequest("POST", "/v1/complaints", strings.NewReader(good)))
	if w.Code != http.StatusNotFound {
		t.Errorf("switched off: got %d", w.Code)
	}
}

func TestPrintComplaints(t *testing.T) {
	c, path := complaintFile(t)
	loud := aComplaint("a", "r2", "abuse")
	loud.Note = "look\x1b[2J\nhere"
	for _, one := range []Complaint{aComplaint("a", "r1", "untrue"), loud, aComplaint("b", "r2", "abuse")} {
		if err := c.Add(someone, one); err != nil {
			t.Fatal(err)
		}
	}
	// A line cut off by a power cut costs only itself.
	f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		t.Fatal(err)
	}
	f.WriteString(`{"id":"half`)
	f.Close()

	var out strings.Builder
	if err := printComplaints(&out, path); err != nil {
		t.Fatal(err)
	}
	said := out.String()
	if strings.Index(said, "report r2") > strings.Index(said, "report r1") || !strings.Contains(said, "3 complaint(s) about them in all") {
		t.Errorf("the most complained about comes first, with all about that person:\n%s", said)
	}
	if strings.ContainsRune(said, '\x1b') {
		t.Error("a stranger's words must not steer the terminal")
	}
}
