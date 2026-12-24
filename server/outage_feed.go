package main

// Keeps up with the RIPE NCC's files, and hands what changed to outages.go.
//
// It is as sparing as it can be: the smallest collectors, a whole table only
// at the start or after a gap, and the address list once a week. That is
// about 220 MB to start with and 315 MB a day.

import (
	"compress/gzip"
	"context"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"sync"
	"time"
)

const (
	risURL       = "https://www.ripe.net/ris"
	risDataURL   = "https://data.ris.ripe.net"
	addressesURL = "https://ftp.ripe.net/pub/stats/ripencc/nro-stats/latest/nro-delegated-stats"

	risStep = 5 * time.Minute // from one file of changes to the next

	// risReady is how long after its five minutes a file is there, and
	// risLost how long to wait for one before going on without.
	risReady = 90 * time.Second
	risLost  = 20 * time.Minute

	// risReload is how often a collector's whole table may be fetched.
	risReload = 6 * time.Hour

	addressesAge = 7 * 24 * time.Hour
	risMaxFile   = 256 << 20

	// risBehind is how far behind a whole table is less to fetch than every
	// change since.
	risBehind = 16 * time.Hour
)

// errNotThere is a file that hasn't been written yet, or never will be.
var errNotThere = errors.New("no such file")

// risCollectors are four small ones far apart: Tokyo, Palo Alto, Miami and
// Dubai.
var risCollectors = []string{"rrc06", "rrc14", "rrc16", "rrc26"}

// OutageFeed is a source of the worldwide picture.
type OutageFeed struct {
	dir        string // where files are kept
	data       string // URLs
	addresses  string
	client     *http.Client
	collectors []*risCollector

	table   *RouteTable
	book    *AddressBook
	bookAge time.Time

	mu  sync.Mutex
	log *OutageLog
	ok  bool // it could tell, last time
}

type risCollector struct {
	id     string
	next   time.Time // the start of the next file of changes; zero without a table
	loaded time.Time // when its table was last asked for
}

func NewOutageFeed(dir string) *OutageFeed {
	f := &OutageFeed{
		dir: dir, data: risDataURL, addresses: addressesURL,
		client: &http.Client{Timeout: 10 * time.Minute},
		table:  NewRouteTable(),
		log:    LoadOutageLog(filepath.Join(dir, "outages.json")),
	}
	for _, id := range risCollectors {
		f.collectors = append(f.collectors, &risCollector{id: id})
	}
	return f
}

// Run keeps up until ctx is cancelled.
func (f *OutageFeed) Run(ctx context.Context) {
	if err := os.MkdirAll(f.dir, 0o755); err != nil {
		log.Printf("outages: %v", err)
		return
	}
	for {
		if err := f.CatchUp(ctx, time.Now().UTC()); err != nil && ctx.Err() == nil {
			log.Printf("outages: %v", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Minute):
		}
	}
}

// read is this feed's part of the worldwide picture.
func (f *OutageFeed) read(context.Context, time.Time) ([]WorldEvent, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if !f.ok {
		return nil, errors.New("not up to date with the routing data")
	}
	return f.log.Events(), nil
}

// CatchUp does everything there is to do at now.
func (f *OutageFeed) CatchUp(ctx context.Context, now time.Time) error {
	if err := f.freshBook(ctx, now); err != nil {
		return err
	}
	for _, c := range f.collectors {
		if !c.next.IsZero() || now.Sub(c.loaded) < risReload {
			continue
		}
		c.loaded = now
		if err := f.load(ctx, c); err != nil {
			log.Printf("outages: table of %s: %v", c.id, err)
		}
	}
	for ctx.Err() == nil {
		more, err := f.step(ctx, now)
		if err != nil || !more {
			return err
		}
	}
	return ctx.Err()
}

// step applies the changes of the earliest five minutes that a collector
// still has to come, and looks at the world as it was at the end of them.
func (f *OutageFeed) step(ctx context.Context, now time.Time) (more bool, err error) {
	var at time.Time
	for _, c := range f.collectors {
		if !c.next.IsZero() && (at.IsZero() || c.next.Before(at)) {
			at = c.next
		}
	}
	if !at.IsZero() && now.Sub(at) > risBehind {
		for _, c := range f.collectors {
			f.lose(c)
		}
		return false, nil // a computer that was asleep: start over in a minute
	}
	end := at.Add(risStep)
	if at.IsZero() || now.Before(end.Add(risReady)) {
		f.settle(now, at)
		return false, nil
	}

	// Fetched side by side, and applied one by one once they are all here:
	// half of the neighbours a moment ahead of the rest would be no picture.
	var wait sync.WaitGroup
	due := []*risCollector{}
	for _, c := range f.collectors {
		if c.next.Equal(at) {
			due = append(due, c)
		}
	}
	files, failed := make([]string, len(due)), make([]error, len(due))
	for i, c := range due {
		wait.Add(1)
		go func() {
			defer wait.Done()
			files[i] = filepath.Join(f.dir, c.id+".changes.gz")
			url := fmt.Sprintf("%s/%s/%s/updates.%s.gz", f.data, c.id, at.Format("2006.01"), at.Format("20060102.1504"))
			failed[i] = f.download(ctx, url, files[i])
		}()
	}
	wait.Wait()
	for i, c := range due {
		if failed[i] == nil {
			continue
		}
		if !errors.Is(failed[i], errNotThere) {
			f.settle(now, at)
			return false, failed[i] // our own line, most likely
		}
		if now.Sub(end) < risLost {
			f.settle(now, at)
			return false, nil // only late, so far
		}
		log.Printf("outages: %s at %s: %v", c.id, at.Format("15:04"), failed[i])
		f.lose(c)
	}
	for i, c := range due {
		if failed[i] != nil {
			continue
		}
		in, err := openGzip(files[i])
		if err == nil {
			err = f.table.Apply(c.id, in)
			in.Close()
		}
		if err != nil {
			log.Printf("outages: %s at %s: %v", c.id, at.Format("15:04"), err)
			f.lose(c)
			continue
		}
		c.next = end
	}

	blocks, peers := look(f.table, f.book, func(id string) bool {
		for _, c := range f.collectors {
			if c.id == id {
				return !c.next.Before(end)
			}
		}
		return false
	})
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.log.Judge(end, blocks, peers) {
		if err := f.log.Save(filepath.Join(f.dir, "outages.json")); err != nil {
			return true, err
		}
	}
	return true, nil
}

// settle notes whether the last look is recent enough to speak of now.
func (f *OutageFeed) settle(now, at time.Time) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.ok = !at.IsZero() && now.Sub(f.log.Judged) < time.Hour
}

// lose gives up on what a collector said, until its next whole table.
func (f *OutageFeed) lose(c *risCollector) {
	c.next = time.Time{}
	f.table.Forget(c.id)
}

// load fetches a whole table, unless the one on disk is the newest there is.
func (f *OutageFeed) load(ctx context.Context, c *risCollector) error {
	path := filepath.Join(f.dir, c.id+".table.gz")
	if err := f.download(ctx, fmt.Sprintf("%s/%s/latest-bview.gz", f.data, c.id), path); err != nil {
		return err
	}
	written, err := f.table.LoadTable(c.id, func() (io.ReadCloser, error) { return openGzip(path) }, risPeersMax/len(f.collectors))
	if err != nil {
		os.Remove(path)
		return err
	}
	c.next = written.Truncate(risStep)
	return nil
}

func (f *OutageFeed) freshBook(ctx context.Context, now time.Time) error {
	if f.book != nil && now.Sub(f.bookAge) < addressesAge {
		return nil
	}
	path := filepath.Join(f.dir, "addresses.txt")
	if about, err := os.Stat(path); err != nil || now.Sub(about.ModTime()) >= addressesAge {
		if err := f.download(ctx, f.addresses, path); err != nil {
			if f.book != nil {
				f.bookAge = now.Add(time.Hour - addressesAge) // the old one does for now
				return nil
			}
			return fmt.Errorf("address list: %w", err)
		}
	}
	in, err := os.Open(path)
	if err != nil {
		return err
	}
	defer in.Close()
	book, err := ReadAddressBook(in)
	if err != nil {
		in.Close()
		os.Remove(path)
		return err
	}
	f.book, f.bookAge = book, now
	return nil
}

// download puts the file at url at path. One already there is only replaced
// by a newer one.
func (f *OutageFeed) download(ctx context.Context, url, path string) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "holdfast-server")
	tag, _ := os.ReadFile(path + ".etag")
	if _, err := os.Stat(path); err == nil && len(tag) > 0 {
		req.Header.Set("If-None-Match", string(tag))
	}
	resp, err := f.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotModified {
		return nil
	}
	if resp.StatusCode == http.StatusNotFound {
		return errNotThere
	}
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	os.Remove(path + ".etag")
	out, err := os.Create(path + ".part")
	if err != nil {
		return err
	}
	size, err := io.Copy(out, io.LimitReader(resp.Body, risMaxFile))
	if closed := out.Close(); err == nil {
		err = closed
	}
	if err == nil && resp.ContentLength >= 0 && size != resp.ContentLength {
		err = io.ErrUnexpectedEOF
	}
	if err != nil {
		os.Remove(path + ".part")
		return err
	}
	if err := os.Rename(path+".part", path); err != nil {
		return err
	}
	if tag := resp.Header.Get("ETag"); tag != "" {
		return os.WriteFile(path+".etag", []byte(tag), 0o644)
	}
	return nil
}

// openGzip opens a packed file; closing it closes both.
func openGzip(path string) (io.ReadCloser, error) {
	file, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	unpacked, err := gzip.NewReader(file)
	if err != nil {
		file.Close()
		return nil, err
	}
	return struct {
		io.Reader
		io.Closer
	}{unpacked, file}, nil
}
