package main

// Offline maps for any area on Earth.
//
// An area is a circle of 25, 50 or 100 km around a point. The world is divided
// into squares (see osm.Square), and an area is the squares its circle touches.
// A square is prepared the first time somebody asks for an area it is in, and
// is then the same few files for everybody:
//
//	<id>.pmtiles         the map, zoom 7 to 14
//	<id>.pois.json       places
//	<id>.routing.bin     streets and passenger lines
//	<id>.population.bin  how many people live where
//	<id>.addresses.bin   house numbers
//	<id>.businesses.bin  shops, restaurants, offices and the like
//
// Zoom 0 to 6 of the map are one file for the whole world, world.pmtiles.
//
// Streets and places come from Geofabrik's country files. Reading one takes
// about as long for one square as for all of them, so every waiting square
// that the same files hold is prepared in the same reading.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"sync"
	"time"

	"github.com/Relatora/holdfast/server/osm"
)

// SquareBuilder makes the files of squares. Tests substitute a fake.
type SquareBuilder interface {
	// Sources names the country files that a square needs, none for open sea.
	Sources(ctx context.Context, s osm.Square) ([]string, error)
	// Prefetch downloads country files that will be needed soon.
	Prefetch(ctx context.Context, sources []string) error
	// BuildStreets writes the streets and places of squares, from sources that
	// hold them all.
	BuildStreets(ctx context.Context, squares []osm.Square, sources []string) error
	BuildMap(ctx context.Context, s osm.Square) error
	// BuildWorld writes the map of the whole world, up to worldZoom.
	BuildWorld(ctx context.Context) error
	BuildPopulation(ctx context.Context, s osm.Square) error
	// BuildAddresses writes the house numbers of squares, from the same sources
	// as their streets. A square without any gets a file too.
	BuildAddresses(ctx context.Context, squares []osm.Square, sources []string) error
	// BuildBusinesses does the same for the shops, restaurants and offices.
	BuildBusinesses(ctx context.Context, squares []osm.Square, sources []string) error
}

// squareParts are the files of a square: what the app calls each, and the end
// of its name.
var squareParts = []squarePart{
	{"map", ".pmtiles"},
	{"places", ".pois.json"},
	{"streets", ".routing.bin"},
	{"population", populationSuffix},
	{"addresses", addressesSuffix},
	{"businesses", businessesSuffix},
}

const (
	populationSuffix = ".population.bin"
	addressesSuffix  = ".addresses.bin"
	businessesSuffix = ".businesses.bin"
)

type squarePart struct{ part, suffix string }

// extra is a part that a square can do without: its absence mustn't cost
// anybody their map, or make them download all of it again when it comes.
func extra(suffix string) bool {
	return suffix == populationSuffix || suffix == addressesSuffix || suffix == businessesSuffix
}

// areaSizes are the distances on offer, in kilometres. A free choice would let
// one request ask for a continent.
var areaSizes = []float64{25, 50, 100}

const (
	worldFile = "world.pmtiles"
	worldZoom = 6

	// waitingAreas is how many areas one address can have in the queue.
	waitingAreas = 2
	// waitingSquares is how long the queue may get, for everybody together:
	// about a day's work.
	waitingSquares = 2000
	// squareAge is when a square is prepared again, if somebody asks for it.
	squareAge = 30 * 24 * time.Hour
	// extraPause is how long to wait before trying again to make an extra part
	// of a square, when that failed.
	extraPause = 24 * time.Hour
)

var (
	errTooManyAreas = errors.New("two of your areas are still being prepared; try again when one is ready")
	errBusy         = errors.New("too many areas are waiting; try again later")
)

// Areas keeps the queue of squares and prepares them one batch at a time.
type Areas struct {
	dir     string
	builder SquareBuilder

	mu sync.Mutex
	// waiting are squares nobody has started on, first come first served.
	waiting []osm.Square
	// running is the batch being prepared now.
	running map[osm.Square]bool
	failed  map[osm.Square]string
	// lacking is when each square was last tried without getting all of its
	// extra parts.
	lacking map[osm.Square]time.Time
	asked     []askedArea
	wake      chan struct{}
	// stopped is closed once nothing is being written any more.
	stopped chan struct{}
}

// askedArea is an area somebody is waiting for.
type askedArea struct {
	area    area
	from    string
	squares []osm.Square
}

type area struct{ lat, lon, km float64 }

// NewAreas starts preparing; it stops when ctx is cancelled.
func NewAreas(ctx context.Context, dir string, builder SquareBuilder) *Areas {
	a := &Areas{
		dir: dir, builder: builder,
		running: map[osm.Square]bool{}, failed: map[osm.Square]string{}, lacking: map[osm.Square]time.Time{},
		wake: make(chan struct{}, 1), stopped: make(chan struct{}),
	}
	go a.work(ctx)
	return a
}

// SquareStatus is one square of an area as the app sees it.
type SquareStatus struct {
	ID string `json:"id"`
	// State is "ready", "waiting", "preparing", "failed" or "missing" (nobody
	// has asked for it). A square that is ready stays so while it is renewed.
	State string `json:"state"`
	// Bytes is the size of each file there is, by part.
	Bytes   map[string]int64 `json:"bytes,omitempty"`
	BuiltAt *time.Time       `json:"builtAt,omitempty"`
	Error   string           `json:"error,omitempty"`
}

// AreaStatus is what GET and POST /v1/areas answer.
type AreaStatus struct {
	Squares []SquareStatus `json:"squares"`
	// World is the size of world.pmtiles, 0 when it isn't there yet.
	World int64 `json:"world"`
	// Ready is true when all of it can be downloaded.
	Ready bool `json:"ready"`
	// Ahead is how many squares are prepared before the last of this area.
	Ahead int `json:"ahead"`
}

// Status tells how far an area is, without asking for anything.
func (a *Areas) Status(where area) AreaStatus {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.status(osm.SquaresAround(where.lat, where.lon, where.km))
}

func (a *Areas) status(squares []osm.Square) AreaStatus {
	out := AreaStatus{}
	if info, err := os.Stat(filepath.Join(a.dir, worldFile)); err == nil {
		out.World, out.Ready = info.Size(), true
	}
	for _, s := range squares {
		status := SquareStatus{ID: s.ID(), State: "missing"}
		place := slices.Index(a.waiting, s)
		if bytes, _, built := a.files(s); !built.IsZero() {
			built = built.UTC().Truncate(time.Second)
			status.State, status.Bytes, status.BuiltAt = "ready", bytes, &built
		} else if a.running[s] {
			status.State = "preparing"
			out.Ahead = max(out.Ahead, len(a.running)-1)
		} else if place >= 0 {
			status.State = "waiting"
			out.Ahead = max(out.Ahead, len(a.running)+place)
		} else if reason, ok := a.failed[s]; ok {
			status.State, status.Error = "failed", reason
		}
		out.Ready = out.Ready && status.State == "ready"
		out.Squares = append(out.Squares, status)
	}
	return out
}

// fresh tells whether a square has a file that needn't be made again.
func (a *Areas) fresh(s osm.Square, suffix string) bool {
	info, err := os.Stat(filepath.Join(a.dir, s.ID()+suffix))
	if err != nil || suffix == ".routing.bin" && info.ModTime().Before(streetsSince) {
		return false
	}
	// The population grid is one fixed release: there is nothing to renew.
	return suffix == populationSuffix || time.Since(info.ModTime()) < squareAge
}

// files are the sizes of a square's files, and when the oldest and the newest
// were made: the first says whether it is time to prepare it again, the second
// whether a device has all there is. Zero when one isn't there. Extra parts
// don't count for either.
func (a *Areas) files(s osm.Square) (bytes map[string]int64, oldest, newest time.Time) {
	bytes = map[string]int64{}
	for _, p := range squareParts {
		info, err := os.Stat(filepath.Join(a.dir, s.ID()+p.suffix))
		if err != nil {
			if extra(p.suffix) {
				continue
			}
			return nil, time.Time{}, time.Time{}
		}
		bytes[p.part] = info.Size()
		if extra(p.suffix) {
			continue
		}
		t := info.ModTime()
		if oldest.IsZero() || t.Before(oldest) {
			oldest = t
		}
		if t.After(newest) {
			newest = t
		}
	}
	return bytes, oldest, newest
}

// Ask queues what is missing or old of an area. from is who asks: one address
// can't fill the queue. Asking again for an area that is waiting is free, so
// an app can do it each time it opens.
func (a *Areas) Ask(where area, from string) (AreaStatus, error) {
	squares := osm.SquaresAround(where.lat, where.lon, where.km)
	a.mu.Lock()
	defer a.mu.Unlock()

	var needed []osm.Square
	unfinished := false
	for _, s := range squares {
		if a.running[s] || slices.Contains(a.waiting, s) {
			unfinished = true
			continue
		}
		_, built, _ := a.files(s)
		retry := time.Since(a.lacking[s]) >= extraPause && slices.ContainsFunc(squareParts, func(p squarePart) bool {
			return extra(p.suffix) && !a.fresh(s, p.suffix)
		})
		if time.Since(built) >= squareAge || !a.fresh(s, ".routing.bin") || retry {
			needed = append(needed, s)
		}
	}
	if len(needed) == 0 && !unfinished {
		return a.status(squares), nil
	}

	a.asked = slices.DeleteFunc(a.asked, func(o askedArea) bool {
		return !slices.ContainsFunc(o.squares, func(s osm.Square) bool {
			return a.running[s] || slices.Contains(a.waiting, s)
		})
	})
	mine, already := 0, false
	for _, o := range a.asked {
		if o.from == from {
			mine++
			already = already || o.area == where
		}
	}
	if len(a.waiting)+len(needed) > waitingSquares {
		return AreaStatus{}, errBusy
	}
	if !already {
		if len(needed) > 0 && mine >= waitingAreas {
			return AreaStatus{}, errTooManyAreas
		}
		a.asked = append(a.asked, askedArea{where, from, squares})
	}
	for _, s := range needed {
		delete(a.failed, s)
	}
	a.waiting = append(a.waiting, needed...)
	select {
	case a.wake <- struct{}{}:
	default: // awake already
	}
	return a.status(squares), nil
}

func (a *Areas) work(ctx context.Context) {
	defer close(a.stopped)
	var ahead sync.WaitGroup
	defer ahead.Wait()
	for {
		batch, sources := a.nextBatch(ctx)
		if len(batch) == 0 {
			select {
			case <-ctx.Done():
				return
			case <-a.wake:
			}
			continue
		}
		// Downloading a country takes far longer than reading it, so the next
		// one is on its way while this batch is prepared.
		ahead.Go(func() { a.lookAhead(ctx) })
		a.prepare(ctx, batch, sources)
		if ctx.Err() != nil {
			return
		}
	}
}

// lookAhead fetches what the first waiting square needs. If that fails, the
// square's own turn will tell.
func (a *Areas) lookAhead(ctx context.Context) {
	a.mu.Lock()
	if len(a.waiting) == 0 {
		a.mu.Unlock()
		return
	}
	next := a.waiting[0]
	a.mu.Unlock()
	sources, err := a.builder.Sources(ctx, next)
	if err == nil {
		err = a.builder.Prefetch(ctx, sources)
	}
	if err != nil && ctx.Err() == nil {
		log.Printf("areas: fetching ahead for %s: %v", next.ID(), err)
	}
}

// nextBatch takes the first waiting square, with every other one that the same
// country files hold. Where a neighbour needs those files and one more, all of
// them are read at once, so that none is read twice for squares side by side.
func (a *Areas) nextBatch(ctx context.Context) ([]osm.Square, []string) {
	a.mu.Lock()
	waiting := slices.Clone(a.waiting)
	a.mu.Unlock()

	sources := map[osm.Square][]string{}
	within := func(some, all []string) bool {
		return !slices.ContainsFunc(some, func(s string) bool { return !slices.Contains(all, s) })
	}
	var files []string
	var batch []osm.Square
	for i, s := range waiting {
		need, err := a.builder.Sources(ctx, s)
		if err != nil {
			if i == 0 {
				a.finish([]osm.Square{s}, map[osm.Square]error{s: err})
				return a.nextBatch(ctx)
			}
			continue
		}
		sources[s] = need
		if i == 0 || (within(files, need) && len(need) > len(files) && len(files) > 0) {
			files = need
		}
	}
	for _, s := range waiting {
		if need, ok := sources[s]; ok && within(need, files) {
			batch = append(batch, s)
		}
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	for _, s := range batch {
		a.running[s] = true
	}
	a.waiting = slices.DeleteFunc(a.waiting, func(s osm.Square) bool { return a.running[s] })
	return batch, files
}

func (a *Areas) prepare(ctx context.Context, batch []osm.Square, sources []string) {
	started := time.Now()
	log.Printf("areas: preparing %d squares from %v", len(batch), sources)
	failures := map[osm.Square]error{}
	lacking := map[osm.Square]bool{}
	// Only what is missing or old: a square may be here for an extra part.
	var forStreets []osm.Square
	fromCountries := []struct {
		what, suffix string
		build        func(context.Context, []osm.Square, []string) error
		squares      []osm.Square
		err          error
	}{
		{what: "addresses", suffix: addressesSuffix, build: a.builder.BuildAddresses},
		{what: "businesses", suffix: businessesSuffix, build: a.builder.BuildBusinesses},
	}
	for _, s := range batch {
		if !a.fresh(s, ".routing.bin") || !a.fresh(s, ".pois.json") {
			forStreets = append(forStreets, s)
		}
		for i := range fromCountries {
			if x := &fromCountries[i]; !a.fresh(s, x.suffix) {
				x.squares = append(x.squares, s)
			}
		}
	}

	// Streets keep the processor busy and maps the connection, so they don't
	// get in each other's way.
	var streets error
	var both sync.WaitGroup
	both.Go(func() {
		if len(forStreets) > 0 {
			streets = a.builder.BuildStreets(ctx, forStreets, sources)
		}
		for i := range fromCountries {
			if x := &fromCountries[i]; len(x.squares) > 0 {
				x.err = x.build(ctx, x.squares, sources)
			}
		}
	})
	both.Go(func() {
		if info, err := os.Stat(filepath.Join(a.dir, worldFile)); err != nil || time.Since(info.ModTime()) > squareAge {
			if err := a.builder.BuildWorld(ctx); err != nil {
				log.Printf("areas: the world map failed: %v", err)
			}
		}
		for _, s := range batch {
			if !a.fresh(s, ".pmtiles") {
				if err := a.builder.BuildMap(ctx, s); err != nil {
					failures[s] = err
				}
			}
			if !a.fresh(s, populationSuffix) {
				if err := a.builder.BuildPopulation(ctx, s); err != nil {
					log.Printf("areas: %s goes without its population: %v", s.ID(), err)
					lacking[s] = true
				}
			}
		}
	})
	both.Wait()
	if streets != nil {
		for _, s := range forStreets {
			failures[s] = streets
		}
	}
	for _, x := range fromCountries {
		if x.err == nil {
			continue
		}
		log.Printf("areas: %d squares go without their %s: %v", len(x.squares), x.what, x.err)
		for _, s := range x.squares {
			lacking[s] = true
		}
	}
	a.mu.Lock()
	for s := range lacking {
		a.lacking[s] = time.Now()
	}
	a.mu.Unlock()
	a.finish(batch, failures)
	log.Printf("areas: %d squares done in %s, %d failed", len(batch), time.Since(started).Round(time.Second), len(failures))
}

func (a *Areas) finish(batch []osm.Square, failures map[osm.Square]error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	for _, s := range batch {
		delete(a.running, s)
		a.waiting = slices.DeleteFunc(a.waiting, func(o osm.Square) bool { return o == s })
		if err := failures[s]; err != nil {
			log.Printf("areas: %s failed: %v", s.ID(), err)
			a.failed[s] = err.Error()
		}
	}
}

// ---- requests ----------------------------------------------------------------

// areaFrom reads lat, lon and km from a request.
func areaFrom(r *http.Request) (area, error) {
	var out area
	q := r.URL.Query()
	for name, field := range map[string]*float64{"lat": &out.lat, "lon": &out.lon, "km": &out.km} {
		value, err := strconv.ParseFloat(q.Get(name), 64)
		if err != nil {
			return out, fmt.Errorf("%s must be a number", name)
		}
		*field = value
	}
	// Written so that NaN, which compares as false with everything, fails too.
	if !(out.lat >= -85 && out.lat <= 85 && out.lon >= -180 && out.lon <= 180) {
		return out, errors.New("lat must be between -85 and 85, lon between -180 and 180")
	}
	if !slices.Contains(areaSizes, out.km) {
		return out, fmt.Errorf("km must be one of %v", areaSizes)
	}
	return out, nil
}

// areaStatus answers GET /v1/areas?lat=&lon=&km=.
func (s *Server) areaStatus(w http.ResponseWriter, r *http.Request) {
	s.answerArea(w, r, func(where area) (AreaStatus, error) { return s.areas.Status(where), nil })
}

// askArea answers POST /v1/areas?lat=&lon=&km=.
func (s *Server) askArea(w http.ResponseWriter, r *http.Request) {
	from, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		from = r.RemoteAddr
	}
	s.answerArea(w, r, func(where area) (AreaStatus, error) { return s.areas.Ask(where, from) })
}

func (s *Server) answerArea(w http.ResponseWriter, r *http.Request, answer func(area) (AreaStatus, error)) {
	if s.areas == nil {
		httpError(w, http.StatusNotFound, "this server doesn't prepare areas")
		return
	}
	where, err := areaFrom(r)
	if err != nil {
		httpError(w, http.StatusBadRequest, "%v", err)
		return
	}
	status, err := answer(where)
	if err != nil {
		httpError(w, http.StatusTooManyRequests, "%v", err)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(status)
}
