package main

// On-demand region preparation.
//
// The catalog shipped in the app lists 80 regions, from a city to the whole
// planet. A production deployment would build every one ahead of time in a
// pipeline and put the files on object storage. The dev server can't host
// all of them up front, so instead it builds a region the first time someone
// asks for it, using the same tools a developer runs by hand:
//
//	tool/fetch_region.py  cuts the basemap out of the Protomaps planet build
//	tool/import_pois.py   pulls the supply locations from Overpass
//	tool/build_routing.py compiles the road and rail network for directions
//	tool/build_population.py cuts the GHSL population grid for casualty estimates
//	tool/build_cells.py cuts OpenCelliD's tower list for offline positioning
//
// Jobs run one at a time: each is bandwidth-bound, so running two at once
// would only make both slower. Every tool writes to "<file>.part" and renames
// when complete, so the file server (which only serves complete names) never
// hands out half a region.
//
// Hosted regions age: OpenStreetMap changes every day. A refresh job rebuilds
// a hosted region from fresh data while the old files keep being served, and
// the server can refresh regions older than REFRESH_DAYS by itself (see
// AutoRefresh). Apps compare each region's builtAt in index.json with their
// own copy to offer the update.
//
// What the tools write improves too. When the places list or the streets can say
// more than they did, AutoRefresh rebuilds the older ones right away, whatever
// their age, and only those: the map itself can be gigabytes and hasn't changed.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

// CatalogRegion is the part of an assets/regions/catalog.json entry the
// server needs.
type CatalogRegion struct {
	ID          string     `json:"id"`
	Name        string     `json:"name"`
	Level       string     `json:"level"`
	BBox        [4]float64 `json:"bbox"`
	ApproxBytes int64      `json:"approxBytes"`
	RemoteURL   string     `json:"remoteUrl"`
	// Sources are the country files that its streets, places, house numbers and
	// businesses come from. Cities find theirs by where they are. A larger map
	// has these things only when it is said here: what touches its box can be
	// many more countries than it is about.
	Sources []string `json:"sources"`
}

// LoadCatalog reads the app's region catalog, keyed by id.
func LoadCatalog(path string) (map[string]CatalogRegion, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var file struct {
		Regions []CatalogRegion `json:"regions"`
	}
	if err := json.Unmarshal(raw, &file); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	byID := make(map[string]CatalogRegion, len(file.Regions))
	for _, r := range file.Regions {
		byID[r.ID] = r
	}
	return byID, nil
}

// JobState is where one preparation job stands.
type JobState string

const (
	JobQueued  JobState = "queued"
	JobRunning JobState = "running"
	JobDone    JobState = "done"
	JobFailed  JobState = "failed"
)

// Job is the JSON the app polls while a region is being prepared.
type Job struct {
	RegionID string   `json:"regionId"`
	State    JobState `json:"state"`
	// Step is "map", "supplies", "routes" or "population" while running.
	Step string `json:"step,omitempty"`
	// BytesDone counts the basemap written so far; BytesTotal is the
	// catalog's measured size, so the ratio is a real progress fraction.
	BytesDone  int64  `json:"bytesDone"`
	BytesTotal int64  `json:"bytesTotal"`
	Error      string `json:"error,omitempty"`
	// Note explains a partial success, e.g. a map without a supply list.
	Note string `json:"note,omitempty"`
	// Refresh is true for a rebuild of a region that was already hosted.
	Refresh bool `json:"refresh,omitempty"`

	// outdatedOnly is a refresh of nothing but the places list or the streets,
	// whichever is from before the server knew to put more in it.
	outdatedOnly bool
}

// Builder produces a region's files in the regions directory. The real one
// runs the repo's tools; tests substitute a fake.
type Builder interface {
	// BuildMap writes <dir>/<id>.pmtiles, via <id>.pmtiles.part.
	BuildMap(ctx context.Context, region CatalogRegion) error
	// BuildPois writes <dir>/<id>.pois.json.
	BuildPois(ctx context.Context, region CatalogRegion) error
	// BuildRoutes writes <dir>/<id>.routing.bin.
	BuildRoutes(ctx context.Context, region CatalogRegion) error
	// BuildPopulation writes <dir>/<id>.population.bin.
	BuildPopulation(ctx context.Context, region CatalogRegion) error
	// BuildsCells is false when no tower source is configured (OpenCelliD
	// needs a token); the cells step is then skipped, quietly.
	BuildsCells() bool
	// BuildCells writes <dir>/<id>.cells.bin.
	BuildCells(ctx context.Context, region CatalogRegion) error
	// ReadsCountries is false when there are no country files, which the next
	// two are taken from.
	ReadsCountries() bool
	// BuildAddresses writes <dir>/<id>.addresses.bin.
	BuildAddresses(ctx context.Context, region CatalogRegion) error
	// BuildBusinesses writes <dir>/<id>.businesses.bin.
	BuildBusinesses(ctx context.Context, region CatalogRegion) error
	// BuildCountry writes the places of a country and its streets in squares,
	// <dir>/<id>.pois.json and <dir>/<id>.streets.bin.
	BuildCountry(ctx context.Context, region CatalogRegion) error
}

var (
	errUnknownRegion = errors.New("unknown region")
	errTooBig        = errors.New("too big to prepare on demand")
	errStreamed      = errors.New("this region streams from its own source")
	errNotHosted     = errors.New("not hosted yet; prepare it instead")
)

// Preparer queues and runs preparation jobs.
type Preparer struct {
	dir      string
	catalog  map[string]CatalogRegion
	builder  Builder
	maxBytes int64

	mu    sync.Mutex
	jobs  map[string]*Job
	queue chan string
	// lastAutoRefresh is when AutoRefresh last queued each region, so a
	// region whose refresh keeps failing is retried daily, not hourly.
	lastAutoRefresh map[string]time.Time
}

// NewPreparer starts the worker; it stops when ctx is cancelled.
func NewPreparer(ctx context.Context, dir string, catalog map[string]CatalogRegion, builder Builder, maxBytes int64) *Preparer {
	p := &Preparer{
		dir: dir, catalog: catalog, builder: builder, maxBytes: maxBytes,
		jobs:            map[string]*Job{},
		queue:           make(chan string, len(catalog)+1),
		lastAutoRefresh: map[string]time.Time{},
	}
	go p.work(ctx)
	return p
}

// MaxBytes is the largest region this server will prepare.
func (p *Preparer) MaxBytes() int64 { return p.maxBytes }

// Start queues a job for id, or returns the one already queued or running.
// Asking again after a failure retries. Asking for a region that is already
// hosted reports it as done without rebuilding.
func (p *Preparer) Start(id string) (Job, error) {
	region, err := p.buildable(id)
	if err != nil {
		return Job{}, err
	}

	p.mu.Lock()
	defer p.mu.Unlock()
	if job, ok := p.jobs[id]; ok && (job.State == JobQueued || job.State == JobRunning) {
		return p.snapshot(job), nil
	}
	if p.complete(region) {
		return Job{RegionID: id, State: JobDone, BytesDone: region.ApproxBytes, BytesTotal: region.ApproxBytes}, nil
	}
	job := &Job{RegionID: id, State: JobQueued, BytesTotal: region.ApproxBytes}
	p.jobs[id] = job
	p.queue <- id
	return p.snapshot(job), nil
}

// Refresh queues a rebuild of a hosted region from fresh data, or returns
// the job already queued or running for it. The old files stay in place
// (and keep being served) until each new one is complete.
func (p *Preparer) Refresh(id string) (Job, error) { return p.refresh(id, false) }

func (p *Preparer) refresh(id string, outdatedOnly bool) (Job, error) {
	region, err := p.buildable(id)
	if err != nil {
		return Job{}, err
	}
	if !p.exists(region.ID + ".pmtiles") {
		return Job{}, errNotHosted
	}

	p.mu.Lock()
	defer p.mu.Unlock()
	if job, ok := p.jobs[id]; ok && (job.State == JobQueued || job.State == JobRunning) {
		if job.State == JobQueued && !outdatedOnly {
			job.outdatedOnly = false // more is wanted than was queued
		}
		return p.snapshot(job), nil
	}
	job := &Job{RegionID: id, State: JobQueued, BytesTotal: region.ApproxBytes, Refresh: true, outdatedOnly: outdatedOnly}
	p.jobs[id] = job
	p.queue <- id
	return p.snapshot(job), nil
}

// buildable checks that id is a region this server may build at all.
func (p *Preparer) buildable(id string) (CatalogRegion, error) {
	region, ok := p.catalog[id]
	switch {
	case !ok:
		return region, errUnknownRegion
	case region.RemoteURL != "":
		return region, errStreamed
	case region.ApproxBytes > p.maxBytes:
		return region, errTooBig
	}
	return region, nil
}

// poisFormat is the format of the places lists that tool/import_pois.py writes
// (FORMAT there).
const poisFormat = 3

var formatField = regexp.MustCompile(`"format":\s*(\d+)`)

// poisFormatOf reads the format of a places list from the start of the file.
// Lists from before there was a number are format 1.
func poisFormatOf(path string) int {
	file, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer file.Close()
	head := make([]byte, 256)
	n, _ := io.ReadFull(file, head)
	if m := formatField.FindSubmatch(head[:n]); m != nil {
		if format, err := strconv.Atoi(string(m[1])); err == nil {
			return format
		}
	}
	return 1
}

// placesOutdated tells whether a hosted region's places list is there, but in
// an older format than this server's tools write.
func (p *Preparer) placesOutdated(region CatalogRegion) bool {
	name := region.ID + ".pois.json"
	return wantsSupplies(region) && p.exists(name) && poisFormatOf(filepath.Join(p.dir, name)) < poisFormat
}

// AutoRefresh refreshes hosted regions built more than maxAge ago, checking
// every interval until ctx is cancelled. Jobs still run one at a time, so a
// server with many stale regions works through them in turn.
func (p *Preparer) AutoRefresh(ctx context.Context, maxAge, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		for _, id := range p.refreshDue(time.Now(), maxAge) {
			log.Printf("refresh %s: older than %s, its places or streets are from before there was more in them, or it lacks house numbers or businesses", id, maxAge)
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// refreshDue queues a refresh of every hosted region whose map was built before
// now-maxAge, of the places list or the streets where only they are outdated, and of the
// house numbers and businesses where only they are missing, and returns their
// ids. A region queued in the last day is skipped: if its refresh failed (the
// planet build or Overpass was down), trying again every hour would only add
// load to a struggling service.
func (p *Preparer) refreshDue(now time.Time, maxAge time.Duration) []string {
	var due []string
	for id, region := range p.catalog {
		// The map's own age: a new places list doesn't make its streets newer.
		built := mapBuiltAt(p.dir, id)
		if built.IsZero() {
			continue
		}
		old := now.Sub(built) >= maxAge
		outdated := p.placesOutdated(region) || p.streetsOutdated(region)
		if !old && !outdated && !p.lacksCountryParts(region) {
			continue
		}
		p.mu.Lock()
		recent := now.Sub(p.lastAutoRefresh[id]) < 24*time.Hour
		p.mu.Unlock()
		if recent {
			continue
		}
		var err error
		if old || outdated {
			_, err = p.refresh(id, !old)
		} else {
			// A map from before there were house numbers or businesses: Start
			// makes only what is missing.
			_, err = p.Start(id)
		}
		if err != nil {
			continue // streamed, or now too big for this server
		}
		p.mu.Lock()
		p.lastAutoRefresh[id] = now
		p.mu.Unlock()
		due = append(due, id)
	}
	return due
}

// mapBuiltAt is when a hosted region's basemap was built, or zero if the
// region isn't hosted.
func mapBuiltAt(dir, id string) time.Time {
	info, err := os.Stat(filepath.Join(dir, id+".pmtiles"))
	if err != nil {
		return time.Time{}
	}
	return info.ModTime()
}

// BuiltAt is when a hosted region's files last changed: the newest
// modification time among them, or zero if the region isn't hosted.
func BuiltAt(dir, id string) time.Time {
	var newest time.Time
	for _, name := range regionFiles(id) {
		info, err := os.Stat(filepath.Join(dir, name))
		if err != nil {
			if name == id+".pmtiles" {
				return time.Time{} // no map, no region
			}
			continue
		}
		if t := info.ModTime(); t.After(newest) {
			newest = t
		}
	}
	return newest
}

// regionFiles names every file a region can have, the map first.
func regionFiles(id string) []string {
	return []string{id + ".pmtiles", id + ".pois.json", id + ".routing.bin", id + ".population.bin", id + ".cells.bin", id + addressesSuffix, id + businessesSuffix, id + streetsSuffix}
}

// Status reports the job for id. ok is false when there has been no job.
func (p *Preparer) Status(id string) (job Job, ok bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	j, ok := p.jobs[id]
	if !ok {
		return Job{}, false
	}
	return p.snapshot(j), true
}

// Active lists jobs that are queued, running or failed, for index.json, so
// an app that restarts mid-job can pick the progress back up.
func (p *Preparer) Active() map[string]Job {
	p.mu.Lock()
	defer p.mu.Unlock()
	out := map[string]Job{}
	for id, j := range p.jobs {
		// Refreshes are left out: an app resumes every listed job by
		// downloading its region, and nobody asked for a refreshed one.
		// The old files stay hosted throughout, so there is nothing to wait
		// for; apps see the result as a newer builtAt.
		if j.State != JobDone && !j.Refresh {
			out[id] = p.snapshot(j)
		}
	}
	return out
}

// snapshot copies a job, filling in live progress from the partial file.
// Callers hold p.mu.
func (p *Preparer) snapshot(j *Job) Job {
	out := *j
	if j.State == JobRunning && j.Step == "map" {
		if info, err := os.Stat(filepath.Join(p.dir, j.RegionID+".pmtiles.part")); err == nil {
			// The measured size is rounded to two significant figures, so
			// never report more than 99% until the job says it's done.
			out.BytesDone = min(info.Size(), j.BytesTotal*99/100)
		}
	}
	return out
}

func (p *Preparer) exists(name string) bool {
	_, err := os.Stat(filepath.Join(p.dir, name))
	return err == nil
}

// wantsSupplies: Overpass answers city- and province-sized queries;
// anything larger times out, so those regions ship as a map alone.
func wantsSupplies(region CatalogRegion) bool {
	return region.Level == "city" || region.Level == "province"
}

// wantsRoutes: a road network only comes back from Overpass for a city.
// Provinces and up need a planet-file pipeline (osmium), not built yet.
func wantsRoutes(region CatalogRegion) bool {
	return region.Level == "city"
}

// wantsPopulation: the population grid is small for a city or province
// (kilobytes to a few MB); a country's would be large and is rarely what a
// casualty estimate around one point needs.
func wantsPopulation(region CatalogRegion) bool {
	return region.Level == "city" || region.Level == "province"
}

// wantsCells: a tower pack for a city or province is tens to a few hundred
// kilobytes; a country's runs to tens of megabytes, and a phone only ever
// needs the towers around it.
func wantsCells(region CatalogRegion) bool {
	return region.Level == "city" || region.Level == "province"
}

// complete is true when nothing is left to build. A map whose supply list
// or routing pack failed earlier (Overpass is a shared, sometimes overloaded
// service) is not complete, so asking again retries just what is missing.

// streetsSince is when the server began to put ferries, toll roads and lanes in
// the streets. Those made before are made again; whoever has them on a device
// sees an update of a few megabytes.
var streetsSince = time.Date(2027, 1, 1, 0, 0, 0, 0, time.UTC)

// namesSince is when the streets and places of squares began to have their
// English names. Squares made before are made again when somebody asks for them.
// Hosted cities get the names when their maps are renewed: most are in countries
// that write in one alphabet, and a download for that alone isn't worth it.
var namesSince = time.Date(2027, 1, 1, 2, 0, 0, 0, time.UTC)

// streetsOutdated tells whether a hosted region's streets are from before that.
// Without country files the new ones would know no more.
func (p *Preparer) streetsOutdated(region CatalogRegion) bool {
	if !wantsRoutes(region) || !p.builder.ReadsCountries() {
		return false
	}
	info, err := os.Stat(filepath.Join(p.dir, region.ID+".routing.bin"))
	return err == nil && info.ModTime().Before(streetsSince)
}

func (p *Preparer) complete(region CatalogRegion) bool {
	return p.exists(region.ID+".pmtiles") &&
		(!wantsSupplies(region) || p.exists(region.ID+".pois.json")) &&
		(!wantsRoutes(region) || p.exists(region.ID+".routing.bin")) &&
		(!wantsPopulation(region) || p.exists(region.ID+".population.bin")) &&
		(!wantsCells(region) || !p.builder.BuildsCells() || p.exists(region.ID+".cells.bin")) &&
		!p.lacksCountryParts(region)
}

// streetsSuffix is the file with the streets of a country, see osm.InSquares.
const streetsSuffix = ".streets.bin"

// countryPart is a file of places to go to, read from country files. Maps with
// streets to drive have them.
type countryPart struct {
	suffix, step, what string
	without            string // what a map can't do for the lack of it
	build              func(context.Context, CatalogRegion) error
}

// countryParts are those that a region should have, none when there are no
// country files.
func (p *Preparer) countryParts(region CatalogRegion) []countryPart {
	if !wantsRoutes(region) && len(region.Sources) == 0 || !p.builder.ReadsCountries() {
		return nil
	}
	parts := []countryPart{
		{addressesSuffix, "addresses", "house numbers", "House numbers can only be found with a connection", p.builder.BuildAddresses},
		{businessesSuffix, "businesses", "businesses", "Shops and restaurants can only be found with a connection", p.builder.BuildBusinesses},
	}
	if !wantsRoutes(region) {
		parts = append(parts, countryPart{streetsSuffix, "routes", "streets and places", "Directions are unavailable", p.builder.BuildCountry})
	}
	return parts
}

// lacksCountryParts tells whether any of them is still to be made.
func (p *Preparer) lacksCountryParts(region CatalogRegion) bool {
	return slices.ContainsFunc(p.countryParts(region), func(part countryPart) bool { return !p.exists(region.ID + part.suffix) })
}

func (p *Preparer) work(ctx context.Context) {
	for {
		select {
		case <-ctx.Done():
			return
		case id := <-p.queue:
			p.run(ctx, p.catalog[id])
		}
	}
}

func (p *Preparer) run(ctx context.Context, region CatalogRegion) {
	p.mu.Lock()
	refresh, outdatedOnly := p.jobs[region.ID].Refresh, p.jobs[region.ID].outdatedOnly
	p.mu.Unlock()
	if outdatedOnly {
		p.runOutdated(ctx, region)
		return
	}
	// A refresh rebuilds everything that comes from OpenStreetMap. The
	// population grid comes from a fixed GHSL release, so it is kept.
	stale := func(name string) bool { return refresh || !p.exists(name) }

	if !stale(region.ID + ".pmtiles") {
		log.Printf("prepare %s: map already built", region.ID)
	} else {
		p.update(region.ID, func(j *Job) { j.State, j.Step = JobRunning, "map" })
		log.Printf("prepare %s: building map (~%d MB)", region.ID, region.ApproxBytes/1e6)
		if err := p.builder.BuildMap(ctx, region); err != nil {
			log.Printf("prepare %s: map failed: %v", region.ID, err)
			p.update(region.ID, func(j *Job) { j.State, j.Step, j.Error = JobFailed, "", err.Error() })
			return
		}
	}

	var notes []string
	if wantsSupplies(region) && stale(region.ID+".pois.json") {
		p.update(region.ID, func(j *Job) { j.State, j.Step, j.BytesDone = JobRunning, "supplies", j.BytesTotal })
		log.Printf("prepare %s: importing supply locations", region.ID)
		if err := p.builder.BuildPois(ctx, region); err != nil {
			log.Printf("prepare %s: supplies failed: %v", region.ID, err)
			notes = append(notes, "The supply list could not be built: "+err.Error())
		}
	} else if !wantsSupplies(region) && len(region.Sources) == 0 {
		notes = append(notes, "Supply lists are only built for cities and provinces.")
	}

	if wantsRoutes(region) && stale(region.ID+".routing.bin") {
		p.update(region.ID, func(j *Job) { j.State, j.Step, j.BytesDone = JobRunning, "routes", j.BytesTotal })
		log.Printf("prepare %s: building the routing network", region.ID)
		if err := p.builder.BuildRoutes(ctx, region); err != nil {
			log.Printf("prepare %s: routes failed: %v", region.ID, err)
			notes = append(notes, "Directions could not be built: "+err.Error())
		}
	} else if !wantsRoutes(region) && len(region.Sources) == 0 {
		notes = append(notes, "Offline directions are only built for cities so far.")
	}

	if wantsPopulation(region) && !p.exists(region.ID+".population.bin") {
		p.update(region.ID, func(j *Job) { j.State, j.Step, j.BytesDone = JobRunning, "population", j.BytesTotal })
		log.Printf("prepare %s: building the population grid", region.ID)
		if err := p.builder.BuildPopulation(ctx, region); err != nil {
			log.Printf("prepare %s: population failed: %v", region.ID, err)
			notes = append(notes, "Casualty estimates are unavailable: "+err.Error())
		}
	}

	// Towers are added and moved all the time, so a refresh rebuilds them.
	if wantsCells(region) && p.builder.BuildsCells() && stale(region.ID+".cells.bin") {
		p.update(region.ID, func(j *Job) { j.State, j.Step, j.BytesDone = JobRunning, "cells", j.BytesTotal })
		log.Printf("prepare %s: building the cell-tower pack", region.ID)
		if err := p.builder.BuildCells(ctx, region); err != nil {
			log.Printf("prepare %s: cells failed: %v", region.ID, err)
			notes = append(notes, "Offline positioning by cell towers is unavailable: "+err.Error())
		}
	}

	for _, part := range p.countryParts(region) {
		if !stale(region.ID + part.suffix) {
			continue
		}
		p.update(region.ID, func(j *Job) { j.State, j.Step, j.BytesDone = JobRunning, part.step, j.BytesTotal })
		log.Printf("prepare %s: collecting the %s", region.ID, part.what)
		if err := part.build(ctx, region); err != nil {
			log.Printf("prepare %s: %s failed: %v", region.ID, part.step, err)
			notes = append(notes, part.without+": "+err.Error())
		}
	}

	p.update(region.ID, func(j *Job) {
		j.State, j.Step, j.BytesDone, j.Note = JobDone, "", j.BytesTotal, strings.Join(notes, " ")
	})
	log.Printf("prepare %s: done", region.ID)
}

// runOutdated rebuilds a hosted region's places list and streets where they are
// outdated, and nothing else. The old ones stay when that fails.
func (p *Preparer) runOutdated(ctx context.Context, region CatalogRegion) {
	var failed error
	again := func(step, what string, build func(context.Context, CatalogRegion) error) {
		p.update(region.ID, func(j *Job) { j.State, j.Step, j.BytesDone = JobRunning, step, j.BytesTotal })
		log.Printf("prepare %s: making the %s again, with what was added to them", region.ID, what)
		if err := build(ctx, region); err != nil {
			log.Printf("prepare %s: %s failed: %v", region.ID, step, err)
			failed = errors.Join(failed, err)
		}
	}
	if p.placesOutdated(region) {
		again("supplies", "places", p.builder.BuildPois)
	}
	if p.streetsOutdated(region) {
		again("routes", "streets", p.builder.BuildRoutes)
	}
	if failed != nil {
		p.update(region.ID, func(j *Job) { j.State, j.Step, j.Error = JobFailed, "", failed.Error() })
		return
	}
	p.update(region.ID, func(j *Job) { j.State, j.Step = JobDone, "" })
	log.Printf("prepare %s: done", region.ID)
}

func (p *Preparer) update(id string, change func(*Job)) {
	p.mu.Lock()
	defer p.mu.Unlock()
	change(p.jobs[id])
}

// ToolBuilder runs the repo's Python tools.
type ToolBuilder struct {
	Python   string // interpreter, e.g. "python"
	ToolsDir string // the repo's tool/ directory
	OutDir   string // the regions directory
	// Streets writes a region's streets from country files; nil to always use
	// build_routing.py.
	Streets func(ctx context.Context, dir string, region CatalogRegion) error
	// Addresses writes a region's house numbers from country files; nil when
	// there are none.
	Addresses func(ctx context.Context, dir string, region CatalogRegion) error
	// Businesses does the same for its shops, restaurants and offices. It is
	// there whenever Addresses is.
	Businesses func(ctx context.Context, dir string, region CatalogRegion) error
	// Country writes the streets and places of a country. So is it.
	Country func(ctx context.Context, dir string, region CatalogRegion) error
	// Cells is true when OPENCELLID_TOKEN is set, which build_cells.py
	// reads from the environment it inherits.
	Cells bool
}

func (b ToolBuilder) BuildMap(ctx context.Context, region CatalogRegion) error {
	return b.run(ctx, "fetch_region.py", region.ID)
}

func (b ToolBuilder) BuildPois(ctx context.Context, region CatalogRegion) error {
	return b.run(ctx, "import_pois.py", region.ID)
}

// BuildRoutes makes the streets from country files if it can. The tool asks a
// public service for them, which knows nothing of forbidden turns, but is there
// when those files can't be had.
func (b ToolBuilder) BuildRoutes(ctx context.Context, region CatalogRegion) error {
	if b.Streets != nil {
		err := b.Streets(ctx, b.OutDir, region)
		if err == nil || ctx.Err() != nil {
			return err
		}
		log.Printf("prepare %s: no streets from country files, so without forbidden turns: %v", region.ID, err)
	}
	return b.run(ctx, "build_routing.py", region.ID)
}

func (b ToolBuilder) BuildPopulation(ctx context.Context, region CatalogRegion) error {
	return b.run(ctx, "build_population.py", region.ID)
}

func (b ToolBuilder) ReadsCountries() bool { return b.Addresses != nil }

func (b ToolBuilder) BuildAddresses(ctx context.Context, region CatalogRegion) error {
	return b.Addresses(ctx, b.OutDir, region)
}

func (b ToolBuilder) BuildBusinesses(ctx context.Context, region CatalogRegion) error {
	return b.Businesses(ctx, b.OutDir, region)
}

func (b ToolBuilder) BuildCountry(ctx context.Context, region CatalogRegion) error {
	return b.Country(ctx, b.OutDir, region)
}

func (b ToolBuilder) BuildsCells() bool { return b.Cells }

func (b ToolBuilder) BuildCells(ctx context.Context, region CatalogRegion) error {
	return b.run(ctx, "build_cells.py", region.ID)
}

func (b ToolBuilder) run(ctx context.Context, script, id string) error {
	cmd := exec.CommandContext(ctx, b.Python, filepath.Join(b.ToolsDir, script), id, "--out-dir", b.OutDir)
	cmd.Env = append(os.Environ(), "PYTHONIOENCODING=utf-8")
	out, err := cmd.CombinedOutput()
	if err != nil {
		// The full output goes to the log; the job (which the app shows)
		// gets the last line, which for a Python traceback is the error
		// itself, e.g. "urllib.error.HTTPError: HTTP Error 502: Bad Gateway".
		log.Printf("%s %s output:\n%s", script, id, out)
		return fmt.Errorf("%s", lastLine(string(out), err.Error()))
	}
	return nil
}

func lastLine(text, fallback string) string {
	lines := strings.Split(strings.TrimSpace(strings.ReplaceAll(text, "\r\n", "\n")), "\n")
	if last := strings.TrimSpace(lines[len(lines)-1]); last != "" {
		return last
	}
	return fallback
}
