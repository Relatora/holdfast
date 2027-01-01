package main

import (
	"bytes"
	"compress/gzip"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

// A relay passes on what a browser can't get, or had better not ask for
// itself: the app in the browser only. Canada's emergency alerts come from
// servers that answer apps but not web pages, and Google would learn from a
// request for letters who opens Holdfast, and when.
//
// It asks for everything once, whoever wants it, and keeps it in memory.
type relay struct {
	client *http.Client
	now    func() time.Time

	mu   sync.Mutex
	kept map[string]*relayed
	size int
}

// relayed is one answer. Whoever comes while it is on its way waits for it.
type relayed struct {
	done  chan struct{}
	until time.Time
	code  int
	kind  string
	body  []byte
}

const (
	// maxRelayed is the largest thing that is passed on. Canada's list is about
	// a megabyte.
	maxRelayed = 8 << 20
	// maxRelay is what is kept altogether.
	maxRelay = 64 << 20
)

func newRelay() *relay {
	return &relay{client: &http.Client{Timeout: 20 * time.Second}, now: time.Now, kept: map[string]*relayed{}}
}

// get is what url says, no older than keep.
func (r *relay) get(ctx context.Context, url string, keep time.Duration) (*relayed, error) {
	r.mu.Lock()
	known := r.kept[url]
	if known != nil && known.until.Before(r.now()) {
		r.drop(url)
		known = nil
	}
	if known == nil {
		known = &relayed{done: make(chan struct{}), until: r.now().Add(r.client.Timeout + time.Second)}
		r.kept[url] = known
		// Not with this caller's context: others may be waiting for it too.
		go r.fetch(url, keep, known)
	}
	r.mu.Unlock()
	select {
	case <-known.done:
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	if known.code == 0 {
		return nil, errors.New("no answer")
	}
	return known, nil
}

func (r *relay) fetch(url string, keep time.Duration, into *relayed) {
	code, kind, body, err := r.ask(url)
	r.mu.Lock()
	defer r.mu.Unlock()
	defer close(into.done)
	if err == nil {
		into.code, into.kind, into.body = code, kind, body
	}
	if r.kept[url] != into {
		return
	}
	if err != nil || code != http.StatusOK {
		// Asked for again soon, and not by everybody at once.
		keep = min(keep, 10*time.Second)
	}
	into.until = r.now().Add(keep)
	r.size += len(into.body)
	for other, old := range r.kept {
		if r.size <= maxRelay && len(r.kept) <= 4000 {
			break
		}
		if old != into && !old.until.After(r.now().Add(keep)) && isDone(old) {
			r.drop(other)
		}
	}
}

func isDone(k *relayed) bool {
	select {
	case <-k.done:
		return true
	default:
		return false
	}
}

// drop forgets url. The lock is held.
func (r *relay) drop(url string) {
	if old := r.kept[url]; old != nil {
		r.size -= len(old.body)
		delete(r.kept, url)
	}
}

func (r *relay) ask(url string) (int, string, []byte, error) {
	req, err := http.NewRequest(http.MethodGet, url, nil)
	if err != nil {
		return 0, "", nil, err
	}
	req.Header.Set("User-Agent", "Holdfast")
	resp, err := r.client.Do(req)
	if err != nil {
		return 0, "", nil, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxRelayed+1))
	if err != nil {
		return 0, "", nil, err
	}
	if len(body) > maxRelayed {
		return 0, "", nil, fmt.Errorf("%s is too large", url)
	}
	return resp.StatusCode, resp.Header.Get("Content-Type"), body, nil
}

var (
	// The list on rss1 and rss2, the alerts on capcp1 and capcp2, as
	// 2026-12-31/2026_12_31T12_00_00_00_00I2.49.0….xml.
	alertReadyPath = regexp.MustCompile(`^(rss[12]/|capcp[12]/\d{4}-\d\d-\d\d/[\w.,+=-]+\.xml)$`)
	fontPath       = regexp.MustCompile(`^[a-z0-9]+/v[0-9]+/[\w.-]+\.(woff2|ttf|otf)$`)
)

// alertReady passes on Canada's alerts for the app in the browser.
func (s *Server) alertReady(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("path")
	if !alertReadyPath.MatchString(name) {
		http.NotFound(w, r)
		return
	}
	site, rest, _ := strings.Cut(name, "/")
	keep := time.Minute
	if rest != "" {
		keep = time.Hour // an alert that changes comes as a new one
	}
	s.relay(w, r, "https://"+site+".naad-adna.pelmorex.com/"+rest, keep, "no-cache")
}

// letters passes on the letters of alphabets that the app doesn't bring.
func (s *Server) letters(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("path")
	if !fontPath.MatchString(name) {
		http.NotFound(w, r)
		return
	}
	// Those it always needs lie beside it.
	if file := filepath.Join(s.siteDir, "app", "fonts", filepath.FromSlash(name)); fileExists(file) {
		site(s.siteDir).ServeHTTP(w, r)
		return
	}
	s.relay(w, r, "https://fonts.gstatic.com/s/"+name, 24*time.Hour, "public, max-age=31536000, immutable")
}

func (s *Server) relay(w http.ResponseWriter, r *http.Request, url string, keep time.Duration, cache string) {
	got, err := s.relays.get(r.Context(), url, keep)
	if err != nil {
		httpError(w, http.StatusBadGateway, "could not be had just now")
		return
	}
	if got.code != http.StatusOK {
		httpError(w, got.code, "not there")
		return
	}
	h := w.Header()
	h.Set("Content-Type", got.kind)
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Cache-Control", cache)
	// The list of alerts shrinks to a tenth; letters are packed already.
	if strings.Contains(got.kind, "xml") && strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") {
		var packed bytes.Buffer
		z := gzip.NewWriter(&packed)
		z.Write(got.body)
		z.Close()
		h.Set("Content-Encoding", "gzip")
		h.Set("Vary", "Accept-Encoding")
		w.Write(packed.Bytes())
		return
	}
	w.Write(got.body)
}
