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
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/Relatora/holdfast/server/osm"
)

const (
	extractsURL = "https://download.geofabrik.de/index-v1.json"
	// pmtilesTool cuts the map. The version is the one tool/fetch_region.py uses.
	pmtilesTool = "github.com/protomaps/go-pmtiles@v1.31.2"
	// sourceBytes is how much room country files may take. The oldest goes first.
	sourceBytes = 10_000_000_000
	// sourceAge is when a country file is downloaded again.
	sourceAge = 7 * 24 * time.Hour
)

// GeofabrikBuilder makes squares from Geofabrik's country files, the Protomaps
// planet build and the GHSL population grid.
type GeofabrikBuilder struct {
	Dir       string // where squares go
	Downloads string // where country files are kept
	Planet    func() string
	Python    string
	ToolsDir  string
	Workers   int

	client http.Client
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
	path := filepath.Join(b.Downloads, "index-v1.json")
	if info, err := os.Stat(path); err != nil || time.Since(info.ModTime()) > 30*24*time.Hour {
		if err := b.download(ctx, extractsURL, path); err != nil && info == nil {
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

func (b *GeofabrikBuilder) BuildStreets(ctx context.Context, squares []osm.Square, sources []string) error {
	list, err := b.extracts(ctx)
	if err != nil {
		return err
	}
	var paths []string
	for _, e := range list {
		if slices.Contains(sources, e.ID) {
			path, err := b.source(ctx, e, sources)
			if err != nil {
				return fmt.Errorf("the country file %s: %w", e.ID, err)
			}
			paths = append(paths, path)
		}
	}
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

// write puts a file in place at once, so that nobody downloads half of it.
func (b *GeofabrikBuilder) write(name string, raw []byte) error {
	path := filepath.Join(b.Dir, name)
	if err := os.WriteFile(path+".part", raw, 0o644); err != nil {
		return err
	}
	return os.Rename(path+".part", path)
}

func (b *GeofabrikBuilder) sourcePath(id string) string {
	return filepath.Join(b.Downloads, strings.ReplaceAll(id, "/", "-")+".osm.pbf")
}

// source gives the path of a country file, downloading it when there is none
// or an old one. needed are the files of this batch, which must stay.
func (b *GeofabrikBuilder) source(ctx context.Context, e *osm.Extract, needed []string) (string, error) {
	path := b.sourcePath(e.ID)
	info, err := os.Stat(path)
	have := err == nil
	if have && time.Since(info.ModTime()) < sourceAge {
		return path, nil
	}
	started := time.Now()
	if err = b.makeRoom(ctx, e, needed); err == nil {
		err = b.download(ctx, e.URL, path)
	}
	if err != nil {
		if have {
			log.Printf("areas: %s could not be renewed, using the one from %s: %v", e.ID, info.ModTime().Format(time.DateOnly), err)
			return path, nil
		}
		return "", err
	}
	log.Printf("areas: downloaded %s in %s", e.ID, time.Since(started).Round(time.Second))
	return path, nil
}

// makeRoom deletes country files, the oldest first, until a new one fits.
func (b *GeofabrikBuilder) makeRoom(ctx context.Context, e *osm.Extract, needed []string) error {
	request, err := http.NewRequestWithContext(ctx, http.MethodHead, e.URL, nil)
	if err != nil {
		return err
	}
	request.Header.Set("User-Agent", "holdfast-server")
	response, err := b.client.Do(request)
	if err != nil {
		return err
	}
	response.Body.Close()
	size := response.ContentLength
	if size > sourceBytes {
		return fmt.Errorf("%d MB is more than this server keeps", size/1e6)
	}
	files, err := filepath.Glob(filepath.Join(b.Downloads, "*.osm.pbf"))
	if err != nil {
		return err
	}
	type kept struct {
		path  string
		size  int64
		built time.Time
	}
	var all []kept
	total := size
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
		if slices.ContainsFunc(needed, func(id string) bool { return b.sourcePath(id) == f.path }) {
			continue
		}
		if err := os.Remove(f.path); err != nil {
			return err
		}
		total -= f.size
	}
	return nil
}

// download fetches a file, checks it against the sum Geofabrik gives beside
// it, and only then puts it in place.
func (b *GeofabrikBuilder) download(ctx context.Context, url, path string) error {
	get := func(url string) (*http.Response, error) {
		request, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
		if err != nil {
			return nil, err
		}
		request.Header.Set("User-Agent", "holdfast-server")
		response, err := b.client.Do(request)
		if err == nil && response.StatusCode != http.StatusOK {
			response.Body.Close()
			err = fmt.Errorf("HTTP %d", response.StatusCode)
		}
		return response, err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	response, err := get(url)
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
	n, err := io.Copy(io.MultiWriter(file, sum), response.Body)
	if err = cmp.Or(err, file.Close()); err != nil {
		return err
	}
	if response.ContentLength >= 0 && n != response.ContentLength {
		return errors.New("the download broke off")
	}
	if strings.HasSuffix(url, ".pbf") {
		response, err := get(url + ".md5")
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
