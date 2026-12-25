package main

import (
	"cmp"
	"context"
	"crypto/md5"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/Relatora/holdfast/server/osm"
)

const (
	// sourceBytes is how much room country files may take. The oldest goes first.
	sourceBytes = 10_000_000_000
	// sourceAge is when a country file is downloaded again.
	sourceAge = 7 * 24 * time.Hour
	// sourceDownloads is how many are downloaded side by side. Geofabrik sends
	// each at about half a megabyte a second, so this is what makes the wait
	// for a border region bearable, without taking more than a few connections
	// of a free service.
	sourceDownloads = 3
	// stallTime is how long a download may stand still before it is given up.
	// Without this, one dead connection would hold up everybody in the queue.
	stallTime = time.Minute
)

var errStalled = errors.New("the download stood still")

// countryFiles keeps OpenStreetMap's data by country, as Geofabrik offers it.
// It is safe for concurrent use; who asks for a file that is on its way waits
// for the same download.
type countryFiles struct {
	dir    string
	stall  time.Duration
	client http.Client
	slots  chan struct{}

	mu       sync.Mutex
	arriving map[string]*arrival // by path
	held     map[string]int      // by path, how many are reading it
}

// arrival is a download under way.
type arrival struct {
	size int64 // 0 until it is known
	done chan struct{}
	err  error // set before done is closed
}

func newCountryFiles(dir string) *countryFiles {
	return &countryFiles{
		dir: dir, stall: stallTime, slots: make(chan struct{}, sourceDownloads),
		arriving: map[string]*arrival{}, held: map[string]int{},
	}
}

func (c *countryFiles) path(id string) string {
	return filepath.Join(c.dir, strings.ReplaceAll(id, "/", "-")+".osm.pbf")
}

// Get gives the paths of country files, downloading those that are missing or
// old. They stay until release is called.
func (c *countryFiles) Get(ctx context.Context, list []*osm.Extract) (paths []string, release func(), err error) {
	c.mu.Lock()
	for _, e := range list {
		paths = append(paths, c.path(e.ID))
		c.held[c.path(e.ID)]++
	}
	c.mu.Unlock()
	release = func() {
		c.mu.Lock()
		defer c.mu.Unlock()
		for _, path := range paths {
			if c.held[path]--; c.held[path] == 0 {
				delete(c.held, path)
			}
		}
	}

	problems := make([]error, len(list))
	var all sync.WaitGroup
	for i, e := range list {
		all.Go(func() {
			if err := c.fetch(ctx, e); err != nil {
				problems[i] = fmt.Errorf("the country file %s: %w", e.ID, err)
			}
		})
	}
	all.Wait()
	if err := errors.Join(problems...); err != nil {
		release()
		return nil, nil, err
	}
	return paths, release, nil
}

// fetch makes sure that a country file is there. An old one is better than
// none when a new one can't be had.
func (c *countryFiles) fetch(ctx context.Context, e *osm.Extract) error {
	path := c.path(e.ID)
	c.mu.Lock()
	if a, ok := c.arriving[path]; ok {
		c.mu.Unlock()
		select {
		case <-a.done:
			return a.err
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	info, err := os.Stat(path)
	have := err == nil
	if have && time.Since(info.ModTime()) < sourceAge {
		c.mu.Unlock()
		return nil
	}
	a := &arrival{done: make(chan struct{})}
	c.arriving[path] = a
	c.mu.Unlock()

	started := time.Now()
	a.err = c.replace(ctx, e, a)
	switch {
	case a.err == nil:
		log.Printf("areas: downloaded %s in %s", e.ID, time.Since(started).Round(time.Second))
	case have:
		log.Printf("areas: %s could not be renewed, using the one from %s: %v", e.ID, info.ModTime().Format(time.DateOnly), a.err)
		a.err = nil
	}
	c.mu.Lock()
	delete(c.arriving, path)
	c.mu.Unlock()
	close(a.done)
	return a.err
}

func (c *countryFiles) replace(ctx context.Context, e *osm.Extract, a *arrival) error {
	select {
	case c.slots <- struct{}{}:
		defer func() { <-c.slots }()
	case <-ctx.Done():
		return ctx.Err()
	}
	response, err := c.request(ctx, http.MethodHead, e.URL)
	if err != nil {
		return err
	}
	response.Body.Close()
	if err := c.makeRoom(response.ContentLength, a); err != nil {
		return err
	}
	return c.download(ctx, e.URL, c.path(e.ID))
}

// makeRoom deletes country files, the oldest first, until a new one fits. It
// spares those being read.
func (c *countryFiles) makeRoom(size int64, a *arrival) error {
	if size > sourceBytes {
		return fmt.Errorf("%d MB is more than this server keeps", size/1e6)
	}
	files, err := filepath.Glob(filepath.Join(c.dir, "*.osm.pbf"))
	if err != nil {
		return err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	a.size = max(size, 0)
	total := a.size
	for _, other := range c.arriving {
		if other != a {
			total += other.size
		}
	}
	type kept struct {
		path  string
		size  int64
		built time.Time
	}
	var all []kept
	for _, path := range files {
		if info, err := os.Stat(path); err == nil {
			all = append(all, kept{path, info.Size(), info.ModTime()})
			total += info.Size()
		}
	}
	slices.SortFunc(all, func(x, y kept) int { return x.built.Compare(y.built) })
	for _, f := range all {
		if total <= sourceBytes {
			break
		}
		if c.held[f.path] > 0 {
			continue
		}
		if err := os.Remove(f.path); err != nil {
			return err
		}
		total -= f.size
	}
	return nil
}

func (c *countryFiles) request(ctx context.Context, method, url string) (*http.Response, error) {
	request, err := http.NewRequestWithContext(ctx, method, url, nil)
	if err != nil {
		return nil, err
	}
	request.Header.Set("User-Agent", "holdfast-server")
	response, err := c.client.Do(request)
	if err != nil {
		return nil, cmp.Or(context.Cause(ctx), err)
	}
	if response.StatusCode != http.StatusOK {
		response.Body.Close()
		return nil, fmt.Errorf("HTTP %d", response.StatusCode)
	}
	return response, nil
}

// watched is a body that reports every sign of life.
type watched struct {
	io.Reader
	alive func()
}

func (w watched) Read(p []byte) (int, error) {
	n, err := w.Reader.Read(p)
	if n > 0 {
		w.alive()
	}
	return n, err
}

// download saves a file under its name once all of it is there. The checksum
// that Geofabrik gives with each country file has to match.
func (c *countryFiles) download(ctx context.Context, url, path string) error {
	ctx, cancel := context.WithCancelCause(ctx)
	defer cancel(nil)
	timer := time.AfterFunc(c.stall, func() { cancel(errStalled) })
	defer timer.Stop()

	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	response, err := c.request(ctx, http.MethodGet, url)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	part := path + ".part"
	file, err := os.Create(part)
	if err != nil {
		return err
	}
	defer os.Remove(part) // nothing is left of it once it is in place
	sum := md5.New()
	n, err := io.Copy(io.MultiWriter(file, sum), watched{response.Body, func() { timer.Reset(c.stall) }})
	if err = cmp.Or(err, file.Close()); err != nil {
		return cmp.Or(context.Cause(ctx), err)
	}
	if response.ContentLength >= 0 && n != response.ContentLength {
		return errors.New("the download broke off")
	}
	if strings.HasSuffix(url, ".pbf") {
		response, err := c.request(ctx, http.MethodGet, url+".md5")
		if err != nil {
			return fmt.Errorf("its checksum: %w", err)
		}
		defer response.Body.Close()
		line, err := io.ReadAll(io.LimitReader(response.Body, 1000))
		if err != nil {
			return err
		}
		if !strings.HasPrefix(string(line), hex.EncodeToString(sum.Sum(nil))) {
			return errors.New("the checksum doesn't match; the file may have been replaced meanwhile")
		}
	}
	return os.Rename(part, path)
}
