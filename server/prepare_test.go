package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// fakeBuilder writes small files instead of running the real tools. Each
// build waits on release (when set), so a test can look at a job mid-run.
type fakeBuilder struct {
	dir        string
	release    chan struct{}
	failMap    bool
	failPois   bool
	failRoutes bool
	cells      bool // a tower source is configured
	countries  bool // there are country files
	maps       atomic.Int32
}

func (b *fakeBuilder) BuildMap(_ context.Context, r CatalogRegion) error {
	b.maps.Add(1)
	part := filepath.Join(b.dir, r.ID+".pmtiles.part")
	if err := os.WriteFile(part, make([]byte, 500), 0o644); err != nil {
		return err
	}
	if b.release != nil {
		<-b.release
	}
	if b.failMap {
		return errors.New("planet build unreachable")
	}
	return os.Rename(part, filepath.Join(b.dir, r.ID+".pmtiles"))
}

func (b *fakeBuilder) BuildPois(_ context.Context, r CatalogRegion) error {
	if b.failPois {
		return errors.New("overpass busy")
	}
	return os.WriteFile(filepath.Join(b.dir, r.ID+".pois.json"), []byte(fmt.Sprintf(`{"format":%d,"pois":[]}`, poisFormat)), 0o644)
}

func (b *fakeBuilder) BuildPopulation(_ context.Context, r CatalogRegion) error {
	return os.WriteFile(filepath.Join(b.dir, r.ID+".population.bin"), []byte("HFPP"), 0o644)
}

func (b *fakeBuilder) ReadsCountries() bool { return b.countries }

func (b *fakeBuilder) BuildAddresses(_ context.Context, r CatalogRegion) error {
	return os.WriteFile(filepath.Join(b.dir, r.ID+".addresses.bin"), []byte("HFAD"), 0o644)
}

func (b *fakeBuilder) BuildBusinesses(_ context.Context, r CatalogRegion) error {
	return os.WriteFile(filepath.Join(b.dir, r.ID+".businesses.bin"), []byte("HFBU"), 0o644)
}

func (b *fakeBuilder) BuildCountry(ctx context.Context, r CatalogRegion) error {
	if err := b.BuildPois(ctx, r); err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(b.dir, r.ID+".streets.bin"), []byte("HFSQ"), 0o644)
}

func (b *fakeBuilder) BuildsCells() bool { return b.cells }

func (b *fakeBuilder) BuildCells(_ context.Context, r CatalogRegion) error {
	return os.WriteFile(filepath.Join(b.dir, r.ID+".cells.bin"), []byte("HFCT"), 0o644)
}

func (b *fakeBuilder) BuildRoutes(_ context.Context, r CatalogRegion) error {
	if b.failRoutes {
		return errors.New("overpass at capacity")
	}
	return os.WriteFile(filepath.Join(b.dir, r.ID+".routing.bin"), []byte("HFRT"), 0o644)
}

var testCatalog = map[string]CatalogRegion{
	"sarnia": {ID: "sarnia", Level: "city", ApproxBytes: 1000},
	"mexico": {ID: "mexico", Level: "country", ApproxBytes: 2000},
	"egypt":  {ID: "egypt", Level: "country", ApproxBytes: 2000, Sources: []string{"egypt"}},
	"europe": {ID: "europe", Level: "continent", ApproxBytes: 46_000_000_000},
	"world":  {ID: "world", Level: "world", ApproxBytes: 1, RemoteURL: "https://example.org/planet.pmtiles"},
}

func newPreparer(t *testing.T, b *fakeBuilder) *Preparer {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	return NewPreparer(ctx, b.dir, testCatalog, b, 10_000)
}

// waitFor polls the job until it leaves the queued/running states.
func waitFor(t *testing.T, p *Preparer, id string) Job {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if job, _ := p.Status(id); job.State == JobDone || job.State == JobFailed {
			return job
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("job %s did not finish", id)
	return Job{}
}

func TestPrepareBuildsMapAndSupplies(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir()}
	p := newPreparer(t, b)

	if _, err := p.Start("sarnia"); err != nil {
		t.Fatal(err)
	}
	job := waitFor(t, p, "sarnia")
	if job.State != JobDone || job.Note != "" || job.BytesDone != job.BytesTotal {
		t.Fatalf("job = %+v", job)
	}
	for _, name := range []string{"sarnia.pmtiles", "sarnia.pois.json", "sarnia.routing.bin", "sarnia.population.bin"} {
		if _, err := os.Stat(filepath.Join(b.dir, name)); err != nil {
			t.Errorf("%s missing: %v", name, err)
		}
	}
}

func TestPrepareReportsProgressFromThePartialFile(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), release: make(chan struct{})}
	p := newPreparer(t, b)
	p.Start("sarnia")

	deadline := time.Now().Add(5 * time.Second)
	for {
		job, _ := p.Status("sarnia")
		if job.State == JobRunning && job.BytesDone == 500 {
			break // 500 of 1000 bytes written: half way
		}
		if time.Now().After(deadline) {
			t.Fatalf("never saw progress; last %+v", job)
		}
		time.Sleep(5 * time.Millisecond)
	}
	close(b.release)
	waitFor(t, p, "sarnia")
}

func TestPrepareIsIdempotentWhileRunning(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), release: make(chan struct{})}
	p := newPreparer(t, b)
	p.Start("sarnia")
	p.Start("sarnia")
	close(b.release)
	waitFor(t, p, "sarnia")
	if n := b.maps.Load(); n != 1 {
		t.Fatalf("built %d times, want 1", n)
	}
}

func TestPrepareSkipsWhatIsAlreadyHosted(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir()}
	os.WriteFile(filepath.Join(b.dir, "sarnia.pmtiles"), []byte("x"), 0o644)
	os.WriteFile(filepath.Join(b.dir, "sarnia.pois.json"), []byte("{}"), 0o644)
	os.WriteFile(filepath.Join(b.dir, "sarnia.routing.bin"), []byte("HFRT"), 0o644)
	os.WriteFile(filepath.Join(b.dir, "sarnia.population.bin"), []byte("HFPP"), 0o644)
	p := newPreparer(t, b)

	job, err := p.Start("sarnia")
	if err != nil || job.State != JobDone {
		t.Fatalf("job = %+v, err = %v", job, err)
	}
	if b.maps.Load() != 0 {
		t.Fatal("rebuilt a hosted region")
	}
}

func TestPrepareRetriesOnlyAMissingSupplyList(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir()}
	os.WriteFile(filepath.Join(b.dir, "sarnia.pmtiles"), []byte("x"), 0o644)
	p := newPreparer(t, b)

	p.Start("sarnia")
	if job := waitFor(t, p, "sarnia"); job.State != JobDone || job.Note != "" {
		t.Fatalf("job = %+v", job)
	}
	if b.maps.Load() != 0 {
		t.Fatal("rebuilt the map when only the supply list was missing")
	}
	if _, err := os.Stat(filepath.Join(b.dir, "sarnia.pois.json")); err != nil {
		t.Fatal("supply list not built")
	}
}

func TestPrepareWithoutRoutesStillSucceeds(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), failRoutes: true}
	p := newPreparer(t, b)
	p.Start("sarnia")
	if job := waitFor(t, p, "sarnia"); job.State != JobDone || !strings.Contains(job.Note, "Directions") {
		t.Fatalf("job = %+v", job)
	}
	// Asking again retries only the routing pack.
	b.failRoutes = false
	p.Start("sarnia")
	if job := waitFor(t, p, "sarnia"); job.State != JobDone || job.Note != "" {
		t.Fatalf("retry = %+v", job)
	}
	if n := b.maps.Load(); n != 1 {
		t.Fatalf("map built %d times, want 1", n)
	}
}

func TestPrepareRefusesWhatItShouldNotBuild(t *testing.T) {
	p := newPreparer(t, &fakeBuilder{dir: t.TempDir()})
	for id, want := range map[string]error{
		"atlantis": errUnknownRegion,
		"europe":   errTooBig,
		"world":    errStreamed,
	} {
		if _, err := p.Start(id); !errors.Is(err, want) {
			t.Errorf("Start(%s) = %v, want %v", id, err, want)
		}
	}
}

func TestPrepareFailureCanBeRetried(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), failMap: true}
	p := newPreparer(t, b)
	p.Start("sarnia")
	if job := waitFor(t, p, "sarnia"); job.State != JobFailed || !strings.Contains(job.Error, "unreachable") {
		t.Fatalf("job = %+v", job)
	}
	if _, ok := p.Active()["sarnia"]; !ok {
		t.Error("a failed job should stay listed so the app can show why")
	}

	b.failMap = false
	p.Start("sarnia")
	if job := waitFor(t, p, "sarnia"); job.State != JobDone {
		t.Fatalf("retry: %+v", job)
	}
}

func TestPrepareWithoutSuppliesStillSucceeds(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), failPois: true}
	p := newPreparer(t, b)
	p.Start("sarnia")
	if job := waitFor(t, p, "sarnia"); job.State != JobDone || !strings.Contains(job.Note, "supply list") {
		t.Fatalf("job = %+v", job)
	}

	// Countries never get a supply pack: Overpass can't answer that big an area.
	p.Start("mexico")
	if job := waitFor(t, p, "mexico"); job.State != JobDone || job.Note == "" {
		t.Fatalf("mexico = %+v", job)
	}
}

func TestPrepareEndpoints(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir()}
	s := &Server{store: NewMemoryStore(), regionsDir: b.dir, preparer: newPreparer(t, b)}
	ts := httptest.NewServer(s.Routes())
	t.Cleanup(ts.Close)

	resp, err := http.Post(ts.URL+"/regions/sarnia/prepare", "", nil)
	if err != nil {
		t.Fatal(err)
	}
	if job := decode[Job](t, resp); resp.StatusCode != http.StatusAccepted || job.RegionID != "sarnia" {
		t.Fatalf("POST: %d %+v", resp.StatusCode, job)
	}
	waitFor(t, s.preparer, "sarnia")

	resp, _ = http.Get(ts.URL + "/regions/sarnia/prepare")
	if job := decode[Job](t, resp); job.State != JobDone {
		t.Fatalf("GET: %+v", job)
	}

	resp, _ = http.Post(ts.URL+"/regions/europe/prepare", "", nil)
	resp.Body.Close()
	if resp.StatusCode != http.StatusRequestEntityTooLarge {
		t.Fatalf("europe: %d", resp.StatusCode)
	}

	resp, _ = http.Get(ts.URL + "/regions/index.json")
	index := decode[struct {
		Regions map[string]any `json:"regions"`
		Prepare struct {
			Enabled  bool  `json:"enabled"`
			MaxBytes int64 `json:"maxBytes"`
		} `json:"prepare"`
	}](t, resp)
	if _, ok := index.Regions["sarnia"]; !ok || !index.Prepare.Enabled || index.Prepare.MaxBytes != 10_000 {
		t.Fatalf("index = %+v", index)
	}
}

// hostSarnia writes a complete set of Sarnia files dated [age] ago.
func hostSarnia(t *testing.T, dir string, age time.Duration) {
	t.Helper()
	when := time.Now().Add(-age)
	for _, name := range regionFiles("sarnia") {
		path := filepath.Join(dir, name)
		if err := os.WriteFile(path, []byte("old"), 0o644); err != nil {
			t.Fatal(err)
		}
		os.Chtimes(path, when, when)
	}
}

func TestRefreshRebuildsFromFreshDataButKeepsPopulation(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir()}
	hostSarnia(t, b.dir, 40*24*time.Hour)
	before := BuiltAt(b.dir, "sarnia")
	p := newPreparer(t, b)

	b.release = make(chan struct{})
	job, err := p.Refresh("sarnia")
	if err != nil || !job.Refresh {
		t.Fatalf("Refresh = %+v, %v", job, err)
	}
	// Apps resume every job index.json lists by downloading its region, so
	// a refresh must not be listed.
	if _, listed := p.Active()["sarnia"]; listed {
		t.Fatal("a refresh job is listed as active")
	}
	close(b.release)
	if job := waitFor(t, p, "sarnia"); job.State != JobDone {
		t.Fatalf("job = %+v", job)
	}
	if b.maps.Load() != 1 {
		t.Fatal("the map was not rebuilt")
	}
	for _, name := range []string{"sarnia.pois.json", "sarnia.routing.bin"} {
		if data, _ := os.ReadFile(filepath.Join(b.dir, name)); string(data) == "old" {
			t.Errorf("%s was not rebuilt", name)
		}
	}
	if data, _ := os.ReadFile(filepath.Join(b.dir, "sarnia.population.bin")); string(data) != "old" {
		t.Error("the population grid comes from a fixed dataset and should be kept")
	}
	if after := BuiltAt(b.dir, "sarnia"); !after.After(before) {
		t.Fatalf("builtAt did not move: %v -> %v", before, after)
	}
}

func TestFailedRefreshKeepsTheOldMap(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), failMap: true}
	hostSarnia(t, b.dir, 40*24*time.Hour)
	p := newPreparer(t, b)
	p.Refresh("sarnia")
	if job := waitFor(t, p, "sarnia"); job.State != JobFailed {
		t.Fatalf("job = %+v", job)
	}
	if data, _ := os.ReadFile(filepath.Join(b.dir, "sarnia.pmtiles")); string(data) != "old" {
		t.Fatal("a failed refresh must leave the hosted map alone")
	}
}

func TestRefreshNeedsAHostedRegion(t *testing.T) {
	p := newPreparer(t, &fakeBuilder{dir: t.TempDir()})
	if _, err := p.Refresh("sarnia"); !errors.Is(err, errNotHosted) {
		t.Fatalf("err = %v, want errNotHosted", err)
	}
	if _, err := p.Refresh("world"); !errors.Is(err, errStreamed) {
		t.Fatalf("world: err = %v, want errStreamed", err)
	}
}

func TestAutoRefreshPicksOnlyOldRegionsAndBacksOff(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), failMap: true}
	hostSarnia(t, b.dir, 40*24*time.Hour)
	os.WriteFile(filepath.Join(b.dir, "mexico.pmtiles"), []byte("new"), 0o644) // built just now
	p := newPreparer(t, b)
	now := time.Now()
	month := 30 * 24 * time.Hour

	if due := p.refreshDue(now, month); len(due) != 1 || due[0] != "sarnia" {
		t.Fatalf("due = %v, want [sarnia]", due)
	}
	waitFor(t, p, "sarnia") // fails: the map is still old

	// An hour later the failed region is not retried yet...
	if due := p.refreshDue(now.Add(time.Hour), month); len(due) != 0 {
		t.Fatalf("retried after an hour: %v", due)
	}
	// ...but a day later it is.
	if due := p.refreshDue(now.Add(25*time.Hour), month); len(due) != 1 {
		t.Fatalf("not retried after a day: %v", due)
	}
	waitFor(t, p, "sarnia")
}

func TestAnOlderPlacesFormatRebuildsOnlyTheList(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir()}
	hostSarnia(t, b.dir, 24*time.Hour)
	mapBefore, before := mapBuiltAt(b.dir, "sarnia"), BuiltAt(b.dir, "sarnia")
	p := newPreparer(t, b)
	now, month := time.Now(), 30*24*time.Hour

	if due := p.refreshDue(now, month); len(due) != 1 || due[0] != "sarnia" {
		t.Fatalf("due = %v, want [sarnia]", due)
	}
	if job := waitFor(t, p, "sarnia"); job.State != JobDone || !job.Refresh {
		t.Fatalf("job = %+v", job)
	}
	if b.maps.Load() != 0 || !mapBuiltAt(b.dir, "sarnia").Equal(mapBefore) {
		t.Fatal("the map was rebuilt for a list of places")
	}
	if data, _ := os.ReadFile(filepath.Join(b.dir, "sarnia.routing.bin")); string(data) != "old" {
		t.Error("the routes were rebuilt for a list of places")
	}
	if !BuiltAt(b.dir, "sarnia").After(before) {
		t.Error("apps are not told of the new list")
	}
	// Up to date now. And the new list has not made the map any younger.
	if due := p.refreshDue(now.Add(48*time.Hour), month); len(due) != 0 {
		t.Fatalf("rebuilt again: %v", due)
	}
	p.refreshDue(now.Add(29*24*time.Hour+time.Hour), month)
	waitFor(t, p, "sarnia")
	if b.maps.Load() != 1 {
		t.Fatal("a month later the map itself was not refreshed")
	}
}

func TestAMapFromBeforeHouseNumbersAndBusinessesGetsOnlyThose(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), countries: true}
	hostSarnia(t, b.dir, 5*24*time.Hour)
	os.Remove(filepath.Join(b.dir, "sarnia.addresses.bin"))
	os.Remove(filepath.Join(b.dir, "sarnia.businesses.bin"))
	os.WriteFile(filepath.Join(b.dir, "sarnia.pois.json"), []byte(fmt.Sprintf(`{"format":%d,"pois":[]}`, poisFormat)), 0o644)
	os.Chtimes(filepath.Join(b.dir, "sarnia.routing.bin"), streetsSince, streetsSince)
	map1 := mapBuiltAt(b.dir, "sarnia")
	p := newPreparer(t, b)
	now, month := time.Now(), 30*24*time.Hour
	if due := p.refreshDue(now, month); !slices.Equal(due, []string{"sarnia"}) {
		t.Fatalf("due = %v, want [sarnia]", due)
	}
	if job := waitFor(t, p, "sarnia"); job.State != JobDone {
		t.Fatalf("job = %+v", job)
	}
	if b.maps.Load() != 0 || !mapBuiltAt(b.dir, "sarnia").Equal(map1) {
		t.Error("the map was rebuilt for house numbers")
	}
	if data, _ := os.ReadFile(filepath.Join(b.dir, "sarnia.routing.bin")); string(data) != "old" {
		t.Error("the streets were rebuilt for house numbers")
	}
	if !p.exists("sarnia.addresses.bin") {
		t.Fatal("no house numbers")
	}
	if !p.exists("sarnia.businesses.bin") {
		t.Fatal("no businesses")
	}
	if due := p.refreshDue(now.Add(48*time.Hour), month); len(due) != 0 {
		t.Errorf("due again: %v", due)
	}
	routes := (&Server{store: NewMemoryStore(), regionsDir: b.dir, preparer: p}).Routes()
	get := func(path string) string {
		w := httptest.NewRecorder()
		routes.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		return w.Body.String()
	}
	if index := get("/regions/index.json"); !strings.Contains(index, `"addressesBytes":4`) || !strings.Contains(index, `"businessesBytes":4`) {
		t.Errorf("apps aren't told: %s", index)
	}
	if got := get("/regions/sarnia.addresses.bin") + get("/regions/sarnia.businesses.bin"); got != "HFADHFBU" {
		t.Errorf("apps get %q", got)
	}
}

func TestStreetsFromBeforeLanesAreMadeAgainAlone(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), countries: true}
	hostSarnia(t, b.dir, 5*24*time.Hour)
	os.WriteFile(filepath.Join(b.dir, "sarnia.pois.json"), []byte(fmt.Sprintf(`{"format":%d,"pois":[]}`, poisFormat)), 0o644)
	before := streetsSince.Add(-time.Hour)
	if err := os.Chtimes(filepath.Join(b.dir, "sarnia.routing.bin"), before, before); err != nil {
		t.Fatal(err)
	}
	map1, places := mapBuiltAt(b.dir, "sarnia"), filepath.Join(b.dir, "sarnia.pois.json")
	places1, _ := os.Stat(places)
	p := newPreparer(t, b)
	now, month := time.Now(), 30*24*time.Hour
	if due := p.refreshDue(now, month); !slices.Equal(due, []string{"sarnia"}) {
		t.Fatalf("due = %v, want [sarnia]", due)
	}
	if job := waitFor(t, p, "sarnia"); job.State != JobDone {
		t.Fatalf("job = %+v", job)
	}
	if data, _ := os.ReadFile(filepath.Join(b.dir, "sarnia.routing.bin")); string(data) == "old" {
		t.Error("the streets are the old ones")
	}
	if now, _ := os.Stat(places); !mapBuiltAt(b.dir, "sarnia").Equal(map1) || !now.ModTime().Equal(places1.ModTime()) {
		t.Error("the map or its places were made again for the streets")
	}
	if due := p.refreshDue(now.Add(48*time.Hour), month); len(due) != 0 {
		t.Errorf("due again: %v", due)
	}
	// Without country files there would be nothing new in them.
	b.countries = false
	os.Chtimes(filepath.Join(b.dir, "sarnia.routing.bin"), before, before)
	if due := p.refreshDue(now.Add(96*time.Hour), month); len(due) != 0 {
		t.Errorf("due without country files: %v", due)
	}
}

func TestAFailedPlacesListKeepsTheOldOne(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), failPois: true}
	hostSarnia(t, b.dir, time.Hour)
	p := newPreparer(t, b)
	p.refreshDue(time.Now(), 30*24*time.Hour)
	if job := waitFor(t, p, "sarnia"); job.State != JobFailed {
		t.Fatalf("job = %+v", job)
	}
	if data, _ := os.ReadFile(filepath.Join(b.dir, "sarnia.pois.json")); string(data) != "old" {
		t.Fatal("the old list is gone")
	}
}

// The number is kept in two languages. This is what holds them together.
func TestTheImporterWritesTheFormatTheServerExpects(t *testing.T) {
	source, err := os.ReadFile("../tool/import_pois.py")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(source), fmt.Sprintf("\nFORMAT = %d", poisFormat)) {
		t.Fatalf("import_pois.py does not write format %d", poisFormat)
	}
	path := filepath.Join(t.TempDir(), "x.pois.json")
	for text, want := range map[string]int{
		`{"format":2,"region":"x","pois":[]}`:  2,
		`{"region":"x","pois":[{"name":"y"}]}`: 1,
	} {
		os.WriteFile(path, []byte(text), 0o644)
		if got := poisFormatOf(path); got != want {
			t.Errorf("%s is format %d, want %d", text, got, want)
		}
	}
}

func TestIndexReportsBuiltAtAndRefreshEndpoint(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir()}
	hostSarnia(t, b.dir, 40*24*time.Hour)
	s := &Server{store: NewMemoryStore(), regionsDir: b.dir, preparer: newPreparer(t, b)}
	ts := httptest.NewServer(s.Routes())
	t.Cleanup(ts.Close)

	builtAt := func() time.Time {
		resp, err := http.Get(ts.URL + "/regions/index.json")
		if err != nil {
			t.Fatal(err)
		}
		index := decode[struct {
			Regions map[string]struct {
				BuiltAt time.Time `json:"builtAt"`
			} `json:"regions"`
		}](t, resp)
		return index.Regions["sarnia"].BuiltAt
	}
	old := builtAt()
	if age := time.Since(old); age < 39*24*time.Hour || age > 41*24*time.Hour {
		t.Fatalf("builtAt = %v, want about 40 days ago", old)
	}

	resp, _ := http.Post(ts.URL+"/regions/sarnia/refresh", "", nil)
	if job := decode[Job](t, resp); resp.StatusCode != http.StatusAccepted || !job.Refresh {
		t.Fatalf("POST refresh: %d %+v", resp.StatusCode, job)
	}
	waitFor(t, s.preparer, "sarnia")
	if fresh := builtAt(); !fresh.After(old) {
		t.Fatalf("builtAt after refresh = %v, was %v", fresh, old)
	}

	resp, _ = http.Post(ts.URL+"/regions/mexico/refresh", "", nil)
	resp.Body.Close()
	if resp.StatusCode != http.StatusNotFound {
		t.Fatalf("refreshing a region that isn't hosted: %d, want 404", resp.StatusCode)
	}
}

func TestCellsAreBuiltOnlyWithATowerSource(t *testing.T) {
	cells := "sarnia.cells.bin"

	// No OpenCelliD token: no tower pack, and the region still counts as
	// complete, so asking again doesn't rebuild it every time.
	b := &fakeBuilder{dir: t.TempDir()}
	p := newPreparer(t, b)
	if _, err := p.Start("sarnia"); err != nil {
		t.Fatal(err)
	}
	if job := waitFor(t, p, "sarnia"); job.State != JobDone || job.Note != "" {
		t.Fatalf("job = %+v", job)
	}
	if _, err := os.Stat(filepath.Join(b.dir, cells)); err == nil {
		t.Fatal("cells built without a tower source")
	}
	if !p.complete(testCatalog["sarnia"]) {
		t.Fatal("a region without a tower source should be complete")
	}

	// With one, the pack is built alongside the rest.
	b = &fakeBuilder{dir: t.TempDir(), cells: true}
	p = newPreparer(t, b)
	if _, err := p.Start("sarnia"); err != nil {
		t.Fatal(err)
	}
	waitFor(t, p, "sarnia")
	if _, err := os.Stat(filepath.Join(b.dir, cells)); err != nil {
		t.Fatalf("cells missing: %v", err)
	}
	// Countries don't get one: a phone only needs the towers around it.
	if wantsCells(testCatalog["mexico"]) {
		t.Fatal("a country should not get a tower pack")
	}
}

func TestIndexListsTheCellsPack(t *testing.T) {
	dir := t.TempDir()
	for name, size := range map[string]int{"sarnia.pmtiles": 10, "sarnia.cells.bin": 7} {
		if err := os.WriteFile(filepath.Join(dir, name), make([]byte, size), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	srv := &Server{regionsDir: dir}
	rec := httptest.NewRecorder()
	srv.regionIndex(rec, httptest.NewRequest("GET", "/regions/index.json", nil))
	var body struct {
		Regions map[string]struct {
			CellsBytes *int64 `json:"cellsBytes"`
		} `json:"regions"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if got := body.Regions["sarnia"].CellsBytes; got == nil || *got != 7 {
		t.Fatalf("cellsBytes = %v, want 7", got)
	}
	if !regionFileName.MatchString("sarnia.cells.bin") {
		t.Fatal("the cells pack must be downloadable")
	}
}

// Streets come from country files, and from the tool when that fails.
func TestStreetsFallBackToTheTool(t *testing.T) {
	var asked []string
	b := ToolBuilder{Python: "no-such-program", ToolsDir: t.TempDir(), OutDir: t.TempDir()}
	b.Streets = func(_ context.Context, dir string, region CatalogRegion) error {
		asked = append(asked, region.ID)
		if region.ID == "atlantis" {
			return errors.New("no country file has this place")
		}
		return nil
	}
	if err := b.BuildRoutes(context.Background(), CatalogRegion{ID: "toronto"}); err != nil {
		t.Errorf("toronto: %v", err)
	}
	if err := b.BuildRoutes(context.Background(), CatalogRegion{ID: "atlantis"}); err == nil {
		t.Error("the tool wasn't tried for atlantis")
	}
	if len(asked) != 2 {
		t.Errorf("asked for %v", asked)
	}
}

// A country that names its files comes with streets, places, house numbers and
// businesses; any other is a map alone.
func TestPrepareCountry(t *testing.T) {
	b := &fakeBuilder{dir: t.TempDir(), countries: true}
	p := newPreparer(t, b)
	for _, id := range []string{"egypt", "mexico"} {
		if _, err := p.Start(id); err != nil {
			t.Fatal(err)
		}
		if job := waitFor(t, p, id); job.State != JobDone || (job.Note == "") != (id == "egypt") {
			t.Fatalf("%s: %+v", id, job)
		}
	}
	for _, suffix := range []string{".pois.json", ".streets.bin", ".addresses.bin", ".businesses.bin"} {
		if !p.exists("egypt" + suffix) {
			t.Errorf("Egypt has no %s", suffix)
		}
		if p.exists("mexico" + suffix) {
			t.Errorf("Mexico has a %s", suffix)
		}
	}
	// One from before there were streets gets them, and keeps its map.
	os.Remove(filepath.Join(b.dir, "egypt.streets.bin"))
	if due := p.refreshDue(time.Now(), 24*time.Hour); !slices.Equal(due, []string{"egypt"}) {
		t.Fatalf("due: %v", due)
	}
	waitFor(t, p, "egypt")
	if !p.exists("egypt.streets.bin") || b.maps.Load() != 2 {
		t.Errorf("streets %v, maps made %d times", p.exists("egypt.streets.bin"), b.maps.Load())
	}
}
