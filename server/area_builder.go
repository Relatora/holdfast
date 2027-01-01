package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"sync"
	"time"

	"github.com/Relatora/holdfast/server/osm"
)

const (
	extractsURL = "https://download.geofabrik.de/index-v1.json"
	// pmtilesTool cuts the map. The version is the one tool/fetch_region.py uses.
	pmtilesTool = "github.com/protomaps/go-pmtiles@v1.31.2"
)

// GeofabrikBuilder makes squares from Geofabrik's country files, the Protomaps
// planet build and the GHSL population grid.
type GeofabrikBuilder struct {
	Dir       string // where squares go
	Countries *countryFiles
	Planet    func() string
	Python    string
	ToolsDir  string
	Workers   int

	// One country at a time: reading one takes a gigabyte or two.
	reading sync.Mutex

	mu     sync.Mutex
	list   osm.Extracts
	listed time.Time
}

// extracts is the list of country files, read once a month.
func (b *GeofabrikBuilder) extracts(ctx context.Context) (osm.Extracts, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.list != nil && time.Since(b.listed) < 30*24*time.Hour {
		return b.list, nil
	}
	path := filepath.Join(b.Countries.dir, "index-v1.json")
	if info, err := os.Stat(path); err != nil || time.Since(info.ModTime()) > 30*24*time.Hour {
		if err := b.Countries.download(ctx, extractsURL, path); err != nil && info == nil {
			return nil, fmt.Errorf("the list of country files: %w", err)
		}
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	list, err := osm.ParseExtracts(raw)
	if err != nil {
		return nil, err
	}
	b.list, b.listed = list, time.Now()
	return list, nil
}

func (b *GeofabrikBuilder) Sources(ctx context.Context, s osm.Square) ([]string, error) {
	list, err := b.extracts(ctx)
	if err != nil {
		return nil, err
	}
	var ids []string
	for _, e := range list.For(s) {
		ids = append(ids, e.ID)
	}
	return ids, nil
}

// countries gives the paths of country files, see countryFiles.Get.
func (b *GeofabrikBuilder) countries(ctx context.Context, sources []string) ([]string, func(), error) {
	list, err := b.extracts(ctx)
	if err != nil {
		return nil, nil, err
	}
	var needed []*osm.Extract
	for _, e := range list {
		if slices.Contains(sources, e.ID) {
			needed = append(needed, e)
		}
	}
	return b.Countries.Get(ctx, needed)
}

func (b *GeofabrikBuilder) Prefetch(ctx context.Context, sources []string) error {
	_, release, err := b.countries(ctx, sources)
	if err == nil {
		release()
	}
	return err
}

func (b *GeofabrikBuilder) BuildStreets(ctx context.Context, squares []osm.Square, sources []string) error {
	paths, release, err := b.countries(ctx, sources)
	if err != nil {
		return err
	}
	defer release()
	b.reading.Lock()
	defer b.reading.Unlock()
	started := time.Now()
	data, err := osm.Read(paths, b.Workers)
	if err != nil {
		return err
	}
	var ids []string
	for _, s := range squares {
		ids = append(ids, s.ID())
	}
	generated := time.Now().UTC().Format("2006-01-02T15:04:05Z")
	places := data.Places.Divide(ids, generated, func(lat, lon float64) string { return osm.SquareAt(lat, lon).ID() })
	for id, pack := range places {
		raw, err := pack.Encode()
		if err != nil {
			return err
		}
		if err := b.write(id+".pois.json", raw); err != nil {
			return err
		}
	}
	for s, pack := range data.Network.Routes(squares) {
		if err := b.write(s.ID()+".routing.bin", pack); err != nil {
			return err
		}
	}
	log.Printf("areas: streets and places of %d squares from %v in %s", len(squares), sources, time.Since(started).Round(time.Second))
	// What a country leaves behind is worth giving back before the next one.
	data = nil
	runtime.GC()
	return nil
}

func (b *GeofabrikBuilder) BuildAddresses(ctx context.Context, squares []osm.Square, sources []string) error {
	paths, release, err := b.countries(ctx, sources)
	if err != nil {
		return err
	}
	defer release()
	b.reading.Lock()
	defer b.reading.Unlock()
	started := time.Now()
	found, err := osm.ReadAddresses(paths, b.Workers, func(lat, lon float64) bool { return slices.Contains(squares, osm.SquareAt(lat, lon)) })
	if err != nil {
		return err
	}
	for s, pack := range found.Divide(squares) {
		if err := b.write(s.ID()+addressesSuffix, pack); err != nil {
			return err
		}
	}
	log.Printf("areas: addresses of %d squares from %v in %s", len(squares), sources, time.Since(started).Round(time.Second))
	return nil
}

func (b *GeofabrikBuilder) BuildBusinesses(ctx context.Context, squares []osm.Square, sources []string) error {
	paths, release, err := b.countries(ctx, sources)
	if err != nil {
		return err
	}
	defer release()
	b.reading.Lock()
	defer b.reading.Unlock()
	started := time.Now()
	found, err := osm.ReadBusinesses(paths, b.Workers, func(lat, lon float64) bool { return slices.Contains(squares, osm.SquareAt(lat, lon)) })
	if err != nil {
		return err
	}
	for s, pack := range found.Divide(squares) {
		if err := b.write(s.ID()+businessesSuffix, pack); err != nil {
			return err
		}
	}
	log.Printf("areas: businesses of %d squares from %v in %s", len(squares), sources, time.Since(started).Round(time.Second))
	return nil
}

// filesFor gives the country files that hold a map: those it names, or those
// where it is.
func (b *GeofabrikBuilder) filesFor(ctx context.Context, region CatalogRegion) (sources, paths []string, release func(), err error) {
	list, err := b.extracts(ctx)
	if err != nil {
		return nil, nil, nil, err
	}
	if sources = region.Sources; len(sources) == 0 {
		for _, e := range list.Within(boxOf(region)) {
			sources = append(sources, e.ID)
		}
	}
	if len(sources) == 0 {
		return nil, nil, nil, errors.New("no country file has this place")
	}
	paths, release, err = b.countries(ctx, sources)
	return sources, paths, release, err
}

func boxOf(region CatalogRegion) osm.Box {
	return osm.Box{West: region.BBox[0], South: region.BBox[1], East: region.BBox[2], North: region.BBox[3]}
}

// CityAddresses writes a city map's addresses, <dir>/<id>.addresses.bin.
func (b *GeofabrikBuilder) CityAddresses(ctx context.Context, dir string, region CatalogRegion) error {
	area := boxOf(region)
	sources, paths, release, err := b.filesFor(ctx, region)
	if err != nil {
		return err
	}
	defer release()
	b.reading.Lock()
	defer b.reading.Unlock()
	started := time.Now()
	found, err := osm.ReadAddresses(paths, b.Workers, area.Holds)
	if err != nil {
		return err
	}
	log.Printf("prepare %s: addresses from %v in %s", region.ID, sources, time.Since(started).Round(time.Second))
	return writeWhole(filepath.Join(dir, region.ID+addressesSuffix), found.Pack(area))
}

// CityBusinesses writes a city map's shops, restaurants and offices,
// <dir>/<id>.businesses.bin.
func (b *GeofabrikBuilder) CityBusinesses(ctx context.Context, dir string, region CatalogRegion) error {
	area := boxOf(region)
	sources, paths, release, err := b.filesFor(ctx, region)
	if err != nil {
		return err
	}
	defer release()
	b.reading.Lock()
	defer b.reading.Unlock()
	started := time.Now()
	found, err := osm.ReadBusinesses(paths, b.Workers, area.Holds)
	if err != nil {
		return err
	}
	log.Printf("prepare %s: businesses from %v in %s", region.ID, sources, time.Since(started).Round(time.Second))
	return writeWhole(filepath.Join(dir, region.ID+businessesSuffix), found.Pack(area))
}

// BuildCity writes a city map's streets, <dir>/<id>.routing.bin.
func (b *GeofabrikBuilder) BuildCity(ctx context.Context, dir string, region CatalogRegion) error {
	area := boxOf(region)
	sources, paths, release, err := b.filesFor(ctx, region)
	if err != nil {
		return err
	}
	defer release()
	b.reading.Lock()
	defer b.reading.Unlock()
	started := time.Now()
	data, err := osm.Read(paths, b.Workers)
	if err != nil {
		return err
	}
	pack := data.Network.Within(area)
	log.Printf("prepare %s: streets from %v in %s", region.ID, sources, time.Since(started).Round(time.Second))
	data = nil
	runtime.GC()
	return writeWhole(filepath.Join(dir, region.ID+".routing.bin"), pack)
}

// BuildCountry writes the places of a country, <dir>/<id>.pois.json, and its
// streets, <dir>/<id>.streets.bin.
func (b *GeofabrikBuilder) BuildCountry(ctx context.Context, dir string, region CatalogRegion) error {
	area := boxOf(region)
	sources, paths, release, err := b.filesFor(ctx, region)
	if err != nil {
		return err
	}
	defer release()
	b.reading.Lock()
	defer b.reading.Unlock()
	started := time.Now()
	data, err := osm.Read(paths, b.Workers)
	if err != nil {
		return err
	}
	places, err := data.Places.Divide([]string{region.ID}, started.UTC().Format("2006-01-02T15:04:05Z"), func(lat, lon float64) string {
		if area.Holds(lat, lon) {
			return region.ID
		}
		return ""
	})[region.ID].Encode()
	if err != nil {
		return err
	}
	if err := writeWhole(filepath.Join(dir, region.ID+".pois.json"), places); err != nil {
		return err
	}
	streets := data.Network.InSquares(area)
	log.Printf("prepare %s: streets and places from %v in %s", region.ID, sources, time.Since(started).Round(time.Second))
	data = nil
	runtime.GC()
	return writeWhole(filepath.Join(dir, region.ID+streetsSuffix), streets)
}

func (b *GeofabrikBuilder) write(name string, raw []byte) error {
	return writeWhole(filepath.Join(b.Dir, name), raw)
}

// writeWhole puts a file in place at once, so that nobody downloads half of it.
func writeWhole(path string, raw []byte) error {
	if err := os.WriteFile(path+".part", raw, 0o644); err != nil {
		return err
	}
	return os.Rename(path+".part", path)
}

func (b *GeofabrikBuilder) BuildMap(ctx context.Context, s osm.Square) error {
	// A hair inside the edges, or the neighbours would come along.
	const inside = 1e-5
	west, south, east, north := s.Bounds()
	return b.cut(ctx, s.ID()+".pmtiles", "--minzoom="+strconv.Itoa(worldZoom+1), "--maxzoom=14",
		fmt.Sprintf("--bbox=%.6f,%.6f,%.6f,%.6f", west+inside, south+inside, east-inside, north-inside))
}

func (b *GeofabrikBuilder) BuildWorld(ctx context.Context) error {
	return b.cut(ctx, worldFile, "--maxzoom="+strconv.Itoa(worldZoom))
}

// cut takes a part out of the planet build.
func (b *GeofabrikBuilder) cut(ctx context.Context, name string, choice ...string) error {
	planet := b.Planet()
	if planet == "" {
		return errors.New("the world map isn't available at the moment")
	}
	path := filepath.Join(b.Dir, name)
	os.Remove(path + ".part") // the tool won't write over one
	args := append([]string{"run", pmtilesTool, "extract", planet, path + ".part"}, choice...)
	if err := runTool(ctx, "go", args...); err != nil {
		return err
	}
	return os.Rename(path+".part", path)
}

func (b *GeofabrikBuilder) BuildPopulation(ctx context.Context, s osm.Square) error {
	west, south, east, north := s.Bounds()
	return runTool(ctx, b.Python, filepath.Join(b.ToolsDir, "build_population.py"), s.ID(),
		fmt.Sprintf("--bbox=%.6f,%.6f,%.6f,%.6f", west, south, east, north), "--out-dir", b.Dir)
}

// runTool runs a program. Its last line is the error, and all of it goes to
// the log.
func runTool(ctx context.Context, name string, args ...string) error {
	cmd := exec.CommandContext(ctx, name, args...)
	cmd.Env = append(os.Environ(), "PYTHONIOENCODING=utf-8")
	out, err := cmd.CombinedOutput()
	if err != nil {
		log.Printf("%s %v output:\n%s", name, args, out)
		return errors.New(lastLine(string(out), err.Error()))
	}
	return nil
}
