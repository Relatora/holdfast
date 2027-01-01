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
	"sync"
	"testing"
	"time"

	"github.com/Relatora/holdfast/server/osm"
)

// fakeSquares writes empty files instead of reading countries. West of 0° is
// one country, east of it another; the square on either side needs both.
type fakeSquares struct {
	dir     string
	release chan struct{} // when set, streets wait for it
	noMap   osm.Square    // fails
	nobody  bool          // the population server is away
	unnamed bool          // no addresses or businesses can be read

	mu      sync.Mutex
	batches [][]osm.Square
	sources [][]string
	ahead   [][]string
}

func (f *fakeSquares) Sources(_ context.Context, s osm.Square) ([]string, error) {
	switch {
	case s.X < 255:
		return []string{"west"}, nil
	case s.X > 256:
		return []string{"east"}, nil
	}
	return []string{"west", "east"}, nil
}

func (f *fakeSquares) Prefetch(_ context.Context, sources []string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.ahead = append(f.ahead, sources)
	return nil
}

func (f *fakeSquares) write(name string) error {
	return os.WriteFile(filepath.Join(f.dir, name), []byte("x"), 0o644)
}

func (f *fakeSquares) BuildStreets(ctx context.Context, squares []osm.Square, sources []string) error {
	f.mu.Lock()
	f.batches, f.sources = append(f.batches, squares), append(f.sources, sources)
	f.mu.Unlock()
	if f.release != nil {
		select {
		case <-f.release:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	for _, s := range squares {
		if err := errors.Join(f.write(s.ID()+".routing.bin"), f.write(s.ID()+".pois.json")); err != nil {
			return err
		}
	}
	return nil
}

func (f *fakeSquares) BuildMap(_ context.Context, s osm.Square) error {
	if s == f.noMap {
		return errors.New("the planet build is away")
	}
	return f.write(s.ID() + ".pmtiles")
}
func (f *fakeSquares) BuildWorld(context.Context) error { return f.write(worldFile) }
func (f *fakeSquares) BuildPopulation(_ context.Context, s osm.Square) error {
	if f.nobody {
		return errors.New("temporarily unavailable")
	}
	return f.write(s.ID() + ".population.bin")
}

func (f *fakeSquares) BuildAddresses(_ context.Context, squares []osm.Square, _ []string) error {
	if f.unnamed {
		return errors.New("temporarily unavailable")
	}
	for _, s := range squares {
		if err := f.write(s.ID() + ".addresses.bin"); err != nil {
			return err
		}
	}
	return nil
}

func (f *fakeSquares) BuildBusinesses(_ context.Context, squares []osm.Square, _ []string) error {
	if f.unnamed {
		return errors.New("temporarily unavailable")
	}
	for _, s := range squares {
		if err := f.write(s.ID() + ".businesses.bin"); err != nil {
			return err
		}
	}
	return nil
}

func newAreas(t *testing.T, f *fakeSquares) *Areas {
	t.Helper()
	f.dir = t.TempDir()
	ctx, cancel := context.WithCancel(context.Background())
	a := NewAreas(ctx, f.dir, f)
	t.Cleanup(func() { cancel(); <-a.stopped })
	return a
}

func waitForArea(t *testing.T, a *Areas, where area, done func(AreaStatus) bool) AreaStatus {
	t.Helper()
	var status AreaStatus
	for range 1000 {
		if status = a.Status(where); done(status) {
			return status
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("still %+v", status)
	return status
}

func ready(s AreaStatus) bool { return s.Ready }

func TestAreaIsPreparedOnceForEverybody(t *testing.T) {
	f := &fakeSquares{}
	a := newAreas(t, f)
	tokyo := area{35.68, 139.76, 50}
	if s := a.Status(tokyo); s.Ready || s.Squares[0].State != "missing" {
		t.Errorf("before anybody asked: %+v", s)
	}
	if _, err := a.Ask(tokyo, "one"); err != nil {
		t.Fatal(err)
	}
	s := waitForArea(t, a, tokyo, ready)
	if len(s.Squares) != 7 || s.World == 0 || s.Squares[0].Bytes["streets"] != 1 || s.Squares[0].BuiltAt == nil {
		t.Errorf("%+v", s)
	}
	// The next one who asks gets the same files.
	if s, err := a.Ask(tokyo, "two"); err != nil || !s.Ready {
		t.Errorf("%+v, %v", s, err)
	}
	if len(f.batches) != 1 {
		t.Errorf("prepared %d times", len(f.batches))
	}
	// New streets alone are news to a device that has the rest.
	soon := time.Now().Add(time.Hour).UTC().Truncate(time.Second)
	streets := filepath.Join(f.dir, osm.SquaresAround(35.68, 139.76, 50)[0].ID()+".routing.bin")
	if err := os.Chtimes(streets, soon, soon); err != nil {
		t.Fatal(err)
	}
	if built := a.Status(tokyo).Squares[0].BuiltAt; !built.Equal(soon) {
		t.Errorf("built %v, want %v", built, soon)
	}
	// A month later it is made again, and can be downloaded all the while.
	old := time.Now().Add(-squareAge - time.Hour)
	for _, q := range osm.SquaresAround(35.68, 139.76, 50) {
		if err := os.Chtimes(filepath.Join(f.dir, q.ID()+".pois.json"), old, old); err != nil {
			t.Fatal(err)
		}
	}
	if s, err := a.Ask(tokyo, "three"); err != nil || !s.Ready {
		t.Errorf("while renewing: %+v, %v", s, err)
	}
	places := filepath.Join(f.dir, osm.SquaresAround(35.68, 139.76, 50)[0].ID()+".pois.json")
	waitForArea(t, a, tokyo, func(AreaStatus) bool {
		info, err := os.Stat(places)
		return err == nil && time.Since(info.ModTime()) < squareAge
	})
}

func TestSquaresFromBeforeLanesGetNewStreets(t *testing.T) {
	f := &fakeSquares{}
	a := newAreas(t, f)
	where := area{35.68, 139.76, 25}
	if _, err := a.Ask(where, "one"); err != nil {
		t.Fatal(err)
	}
	waitForArea(t, a, where, ready)
	id := osm.SquaresAround(35.68, 139.76, 25)[0].ID()
	tiles, streets := filepath.Join(f.dir, id+".pmtiles"), filepath.Join(f.dir, id+".routing.bin")
	mapped, _ := os.Stat(tiles)
	before := streetsSince.Add(-time.Hour)
	if err := os.Chtimes(streets, before, before); err != nil {
		t.Fatal(err)
	}
	waitForArea(t, a, where, func(AreaStatus) bool {
		// An app asks each time it opens. While the first job is finishing, that
		// changes nothing.
		if s, err := a.Ask(where, "one"); err != nil || !s.Ready {
			t.Errorf("while renewing: %+v, %v", s, err)
		}
		info, err := os.Stat(streets)
		return err == nil && !info.ModTime().Before(streetsSince)
	})
	if info, _ := os.Stat(tiles); !info.ModTime().Equal(mapped.ModTime()) {
		t.Error("the map was made again for its streets")
	}
}

func TestSquaresOnABorderAreReadTogether(t *testing.T) {
	f := &fakeSquares{release: make(chan struct{})}
	a := newAreas(t, f)
	// The first keeps the worker busy while the others queue up.
	first, border, far := area{0, 90, 25}, area{45, 0, 100}, area{45, -60, 25}
	for i, where := range []area{first, border, far} {
		if _, err := a.Ask(where, fmt.Sprint(i)); err != nil {
			t.Fatal(err)
		}
		waitForArea(t, a, first, func(s AreaStatus) bool { return s.Squares[0].State == "preparing" })
	}
	if s := a.Status(far); s.Ahead < len(osm.SquaresAround(45, 0, 100)) {
		t.Errorf("only %d ahead of the last area", s.Ahead)
	}
	close(f.release)
	for _, where := range []area{first, border, far} {
		waitForArea(t, a, where, ready)
	}
	// Three areas, two readings: the border needs both countries, and what
	// is far out west comes with it.
	if len(f.batches) != 2 || !slices.Equal(f.sources[1], []string{"west", "east"}) {
		t.Errorf("read %v", f.sources)
	}
}

func TestOneAddressCannotFillTheQueue(t *testing.T) {
	f := &fakeSquares{release: make(chan struct{})}
	a := newAreas(t, f)
	defer close(f.release)
	places := []area{{10, 10, 25}, {20, 20, 25}, {30, 30, 25}}
	for _, where := range places[:2] {
		if _, err := a.Ask(where, "one"); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := a.Ask(places[2], "one"); !errors.Is(err, errTooManyAreas) {
		t.Errorf("the third area: %v", err)
	}
	// Asking again for what is waiting isn't a third one.
	if _, err := a.Ask(places[0], "one"); err != nil {
		t.Errorf("again: %v", err)
	}
	if _, err := a.Ask(places[2], "two"); err != nil {
		t.Errorf("somebody else: %v", err)
	}
}

func TestTheNextCountryIsFetchedAhead(t *testing.T) {
	f := &fakeSquares{release: make(chan struct{})}
	a := newAreas(t, f)
	west, east := area{10, -90, 25}, area{10, 90, 25}
	for _, where := range []area{west, east} {
		if _, err := a.Ask(where, "one"); err != nil {
			t.Fatal(err)
		}
	}
	// East has only just been asked for, so it may miss the look ahead of the
	// first batch; what counts is a batch that starts with others waiting.
	third := area{-10, -90, 25}
	if _, err := a.Ask(third, "two"); err != nil {
		t.Fatal(err)
	}
	close(f.release)
	for _, where := range []area{west, east, third} {
		waitForArea(t, a, where, ready)
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if len(f.ahead) == 0 {
		t.Error("nothing was fetched ahead")
	}
}

func TestTheQueueHasAnEnd(t *testing.T) {
	f := &fakeSquares{release: make(chan struct{})} // never lets go
	a := newAreas(t, f)
	a.mu.Lock()
	for i := range waitingSquares {
		a.waiting = append(a.waiting, osm.Square{X: uint16(i % 512), Y: uint16(i / 512)})
	}
	a.mu.Unlock()
	if _, err := a.Ask(area{-30, 100, 25}, "one"); !errors.Is(err, errBusy) {
		t.Errorf("with a full queue: %v", err)
	}
}

func TestAFailedSquareCanBeAskedForAgain(t *testing.T) {
	f := &fakeSquares{noMap: osm.SquareAt(10, 10)}
	a := newAreas(t, f)
	where := area{10, 10, 25}
	failed := func(s AreaStatus) bool {
		return slices.ContainsFunc(s.Squares, func(q SquareStatus) bool { return q.State == "failed" && q.Error != "" })
	}
	if _, err := a.Ask(where, "one"); err != nil {
		t.Fatal(err)
	}
	waitForArea(t, a, where, failed)
	a.mu.Lock()
	f.noMap = osm.Square{}
	a.mu.Unlock()
	if s, err := a.Ask(where, "one"); err != nil || failed(s) {
		t.Fatalf("%+v, %v", s, err)
	}
	waitForArea(t, a, where, ready)
}

func TestAMissingExtraHoldsNothingUp(t *testing.T) {
	f := &fakeSquares{nobody: true, unnamed: true}
	a := newAreas(t, f)
	where := area{10, 10, 25}
	if _, err := a.Ask(where, "one"); err != nil {
		t.Fatal(err)
	}
	s := waitForArea(t, a, where, ready)
	for _, part := range []string{"population", "addresses", "businesses"} {
		if _, ok := s.Squares[0].Bytes[part]; ok {
			t.Errorf("%s: %+v", part, s)
		}
	}
	built := *s.Squares[0].BuiltAt
	idle := func(AreaStatus) bool {
		a.mu.Lock()
		defer a.mu.Unlock()
		return len(a.running)+len(a.waiting) == 0
	}
	waitForArea(t, a, where, idle)
	// Not tried again at once, but a day later, and then only that.
	a.Ask(where, "one")
	if !idle(s) {
		t.Error("tried again at once")
	}
	a.mu.Lock()
	f.nobody, f.unnamed = false, false
	for q := range a.lacking {
		a.lacking[q] = time.Now().Add(-extraPause)
	}
	a.mu.Unlock()
	a.Ask(where, "one")
	s = waitForArea(t, a, where, func(s AreaStatus) bool {
		has := s.Squares[0].Bytes
		return s.Ready && has["population"] == 1 && has["addresses"] == 1 && has["businesses"] == 1
	})
	// Or everybody would download the whole map again for them.
	if !s.Squares[0].BuiltAt.Equal(built) {
		t.Errorf("built at %s became %s", built, s.Squares[0].BuiltAt)
	}
	if len(f.batches) != 1 {
		t.Errorf("streets were made %d times", len(f.batches))
	}
}

func TestAreaRequests(t *testing.T) {
	f := &fakeSquares{}
	a := newAreas(t, f)
	routes := (&Server{store: NewMemoryStore(), areas: a}).Routes()
	call := func(method, target string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		routes.ServeHTTP(w, httptest.NewRequest(method, target, nil))
		return w
	}
	for _, bad := range []string{"", "?lat=1&lon=2", "?lat=NaN&lon=2&km=25", "?lat=89&lon=2&km=25", "?lat=1&lon=2&km=5000"} {
		if w := call("POST", "/v1/areas"+bad); w.Code != http.StatusBadRequest {
			t.Errorf("%q: %d", bad, w.Code)
		}
	}
	if w := call("POST", "/v1/areas?lat=35.68&lon=139.76&km=25"); w.Code != http.StatusOK {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
	s := waitForArea(t, a, area{35.68, 139.76, 25}, ready)
	var got AreaStatus
	if err := json.Unmarshal(call("GET", "/v1/areas?lat=35.68&lon=139.76&km=25").Body.Bytes(), &got); err != nil || !got.Ready {
		t.Errorf("%+v, %v", got, err)
	}
	if w := call("GET", "/squares/"+s.Squares[0].ID+".routing.bin"); w.Code != http.StatusOK || w.Body.String() != "x" {
		t.Errorf("a file: %d %q", w.Code, w.Body)
	}
	for _, name := range []string{"..%2Fcatalog.json", "9-1-1.pmtiles.part", "9-1-1.pmtiles"} {
		if w := call("GET", "/squares/"+name); w.Code != http.StatusNotFound {
			t.Errorf("%s: %d", name, w.Code)
		}
	}
}
