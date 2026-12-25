package main

import (
	"context"
	"crypto/md5"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/Relatora/holdfast/server/osm"
)

// geofabrik is a stand-in that serves the same content under every name.
type geofabrik struct {
	mu       sync.Mutex
	content  string
	broken   bool          // gives the wrong checksum
	gate     chan struct{} // when set, content waits for it
	requests []string      // files sent, without checksums

	*httptest.Server
}

func newGeofabrik(t *testing.T) *geofabrik {
	g := &geofabrik{content: "a country"}
	g.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		g.mu.Lock()
		content, broken, gate := g.content, g.broken, g.gate
		if r.Method == http.MethodGet && strings.HasSuffix(r.URL.Path, ".pbf") {
			g.requests = append(g.requests, r.URL.Path)
		}
		g.mu.Unlock()
		switch {
		case strings.HasSuffix(r.URL.Path, ".md5") && broken:
			fmt.Fprint(w, "00000000000000000000000000000000  x.osm.pbf")
		case strings.HasSuffix(r.URL.Path, ".md5"):
			fmt.Fprintf(w, "%x  x.osm.pbf", md5.Sum([]byte(content)))
		default:
			w.Header().Set("Content-Length", fmt.Sprint(len(content)))
			if r.Method == http.MethodHead {
				return
			}
			fmt.Fprint(w, content[:1])
			w.(http.Flusher).Flush()
			if gate != nil {
				select {
				case <-gate:
				case <-r.Context().Done():
					return
				}
			}
			fmt.Fprint(w, content[1:])
		}
	}))
	t.Cleanup(g.Close)
	return g
}

func (g *geofabrik) set(content string, broken bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.content, g.broken = content, broken
}

func (g *geofabrik) sent() int {
	g.mu.Lock()
	defer g.mu.Unlock()
	return len(g.requests)
}

func (g *geofabrik) extract(id string) *osm.Extract {
	return &osm.Extract{ID: id, URL: g.URL + "/" + id + ".osm.pbf"}
}

func readCountry(c *countryFiles, e *osm.Extract) (string, error) {
	paths, release, err := c.Get(context.Background(), []*osm.Extract{e})
	if err != nil {
		return "", err
	}
	defer release()
	raw, err := os.ReadFile(paths[0])
	return string(raw), err
}

func TestCountryFilesAreCheckedAndRenewed(t *testing.T) {
	g := newGeofabrik(t)
	c := newCountryFiles(t.TempDir())
	land := g.extract("us/land")

	g.set("a country", true)
	if _, err := readCountry(c, land); err == nil {
		t.Error("took a file with the wrong checksum")
	}
	if left, _ := filepath.Glob(filepath.Join(c.dir, "*")); len(left) != 0 {
		t.Errorf("left behind: %v", left)
	}
	g.set("a country", false)
	if got, err := readCountry(c, land); err != nil || got != "a country" {
		t.Fatalf("%q, %v", got, err)
	}
	// Within a week it isn't downloaded again, after that it is. When that
	// fails, the old one still does.
	g.set("a country, newer", false)
	if got, _ := readCountry(c, land); got != "a country" {
		t.Errorf("downloaded again at once: %q", got)
	}
	old := time.Now().Add(-sourceAge - time.Hour)
	if err := os.Chtimes(c.path(land.ID), old, old); err != nil {
		t.Fatal(err)
	}
	g.set("a country, newer", true)
	if got, err := readCountry(c, land); err != nil || got != "a country" {
		t.Errorf("without a new one: %q, %v", got, err)
	}
	g.set("a country, newer", false)
	if got, err := readCountry(c, land); err != nil || got != "a country, newer" {
		t.Errorf("after a week: %q, %v", got, err)
	}
}

func TestCountryFilesComeSideBySideButOnlyOnce(t *testing.T) {
	g := newGeofabrik(t)
	g.gate = make(chan struct{})
	c := newCountryFiles(t.TempDir())
	var list []*osm.Extract
	for i := range sourceDownloads + 1 {
		list = append(list, g.extract(fmt.Sprint("land", i)))
	}
	results := make(chan error, 2)
	for range 2 { // the batch itself, and the look ahead for the same files
		go func() {
			_, release, err := c.Get(context.Background(), list)
			if err == nil {
				release()
			}
			results <- err
		}()
	}
	for range 400 {
		if g.sent() == sourceDownloads {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	time.Sleep(30 * time.Millisecond) // one more would have come by now
	if n := g.sent(); n != sourceDownloads {
		t.Errorf("%d downloads at a time, not %d", n, sourceDownloads)
	}
	close(g.gate)
	if err := errors.Join(<-results, <-results); err != nil {
		t.Fatal(err)
	}
	if n := g.sent(); n != len(list) {
		t.Errorf("%d downloads for %d files", n, len(list))
	}
	if len(c.held) != 0 || len(c.arriving) != 0 {
		t.Errorf("still held %v, arriving %v", c.held, c.arriving)
	}
}

func TestADeadDownloadIsGivenUp(t *testing.T) {
	g := newGeofabrik(t)
	g.gate = make(chan struct{}) // never opens
	c := newCountryFiles(t.TempDir())
	c.stall = 50 * time.Millisecond
	if _, err := readCountry(c, g.extract("land")); !errors.Is(err, errStalled) {
		t.Errorf("%v", err)
	}
	if left, _ := filepath.Glob(filepath.Join(c.dir, "*")); len(left) != 0 {
		t.Errorf("left behind: %v", left)
	}
}

func TestTheOldestCountryFileMakesRoom(t *testing.T) {
	c := newCountryFiles(t.TempDir())
	// Files with holes: they have a size without taking room.
	for i, id := range []string{"oldest", "older", "newest"} {
		file, err := os.Create(c.path(id))
		if err != nil {
			t.Fatal(err)
		}
		if err := errors.Join(file.Truncate(1000), file.Close()); err != nil {
			t.Fatal(err)
		}
		built := time.Now().Add(time.Duration(i-10) * time.Hour)
		os.Chtimes(c.path(id), built, built)
	}
	c.held[c.path("oldest")] = 1 // being read
	if err := c.makeRoom(sourceBytes-2000, &arrival{}); err != nil {
		t.Fatal(err)
	}
	there := func(id string) bool { _, err := os.Stat(c.path(id)); return err == nil }
	if !there("oldest") || there("older") || !there("newest") {
		t.Errorf("left: oldest %v, older %v, newest %v", there("oldest"), there("older"), there("newest"))
	}
	if err := c.makeRoom(sourceBytes+1, &arrival{}); err == nil {
		t.Error("took a file larger than all the room")
	}
}
