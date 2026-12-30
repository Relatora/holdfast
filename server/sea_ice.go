package main

// The ice on the sea around both poles, as a layer of the picture of the
// world (see world_layers.go).
//
// The National Snow and Ice Data Center makes a map of each pole every day,
// from what satellites measured: how much of every 25 by 25 km is ice. The
// two are flat maps seen from over the pole, in the file format of scanners.
// Here they become one picture of the whole world with a pixel for every
// quarter of a degree, which is what the app's globe can lay over itself.

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"image"
	"image/color"
	"math"
	"net/http"
	"regexp"
	"slices"
	"time"
)

const (
	seaIceURL    = "https://noaadata.apps.nsidc.org/NOAA/G02135/"
	seaIceSource = "National Snow and Ice Data Center, Sea Ice Index"

	// The picture, in pixels.
	layerWide, layerHigh = 1440, 720
)

// seaIce reads the newest maps of both poles.
type seaIce struct {
	client *http.Client
	url    string
	// The maps it read last, by name.
	north, south string
}

func (s *seaIce) read(ctx context.Context, now time.Time) (time.Time, image.Image, error) {
	north, northDay, err := s.newest(ctx, "north", "N")
	if err != nil {
		return time.Time{}, nil, fmt.Errorf("north: %w", err)
	}
	south, southDay, err := s.newest(ctx, "south", "S")
	if err != nil {
		return time.Time{}, nil, fmt.Errorf("south: %w", err)
	}
	if north == s.north && south == s.south {
		return time.Time{}, nil, nil
	}
	img := image.NewGray(image.Rect(0, 0, layerWide, layerHigh))
	for _, pole := range []struct {
		file  string
		south bool
	}{{north, false}, {south, true}} {
		body, err := fetchBytes(ctx, s.client, pole.file)
		if err != nil {
			return time.Time{}, nil, err
		}
		m, err := readPolarMap(body, pole.south)
		if err != nil {
			return time.Time{}, nil, fmt.Errorf("%s: %w", pole.file, err)
		}
		m.drawOn(img)
	}
	s.north, s.south = north, south
	return minTime(northDay, southDay), img, nil
}

var (
	iceYears  = regexp.MustCompile(`href="(\d{4}/)"`)
	iceMonths = regexp.MustCompile(`href="(\d\d_[A-Z][a-z]{2}/)"`)
	iceMaps   = regexp.MustCompile(`href="([NS]_(\d{8})_concentration_v[\d.]+\.tif)"`)
)

// newest finds the last map of a pole. They lie in a folder for each month in
// one for each year, and on the first of January the new ones may be there
// with nothing in them.
func (s *seaIce) newest(ctx context.Context, pole, letter string) (file string, day time.Time, err error) {
	root := s.url + pole + "/daily/geotiff/"
	years, err := s.links(ctx, root, iceYears)
	if err != nil {
		return "", day, err
	}
	for _, year := range years[max(0, len(years)-2):] {
		months, err := s.links(ctx, root+year[1], iceMonths)
		if err != nil {
			return "", day, err
		}
		for _, month := range months[max(0, len(months)-2):] {
			maps, err := s.links(ctx, root+year[1]+month[1], iceMaps)
			if err != nil {
				return "", day, err
			}
			for _, m := range maps {
				if d, err := time.Parse("20060102", m[2]); err == nil && m[1][:1] == letter && !d.Before(day) {
					file, day = root+year[1]+month[1]+m[1], d
				}
			}
		}
	}
	if file == "" {
		return "", day, errors.New("no maps in it")
	}
	return file, day, nil
}

// links are the ones in a folder's page that fit, by name.
func (s *seaIce) links(ctx context.Context, url string, fits *regexp.Regexp) ([][]string, error) {
	page, err := fetchBytes(ctx, s.client, url)
	if err != nil {
		return nil, err
	}
	found := fits.FindAllStringSubmatch(string(page), -1)
	slices.SortFunc(found, func(a, b []string) int { return bytes.Compare([]byte(a[1]), []byte(b[1])) })
	return found, nil
}

// polarMap is one pole seen from above: how much of each cell is ice, 0 to 1.
type polarMap struct {
	south      bool
	wide, high int
	ice        []float64
	// The corner it begins in and how large a cell is, in metres from the pole.
	left, top, cell float64
}

// What the numbers in the file stand for: up to iceFull, tenths of a percent.
// The others are for land, coast and what is missing.
const (
	iceFull = 1000
	icePole = 2510 // right around the pole, where no satellite looks
)

// readPolarMap reads a TIFF file, as far as these maps use the format: one
// number of 16 bits for each cell, not packed, in strips that can lie in the
// file in any order.
func readPolarMap(b []byte, south bool) (*polarMap, error) {
	damaged := errors.New("not a map as expected")
	if len(b) < 8 {
		return nil, damaged
	}
	var en binary.ByteOrder = binary.LittleEndian
	if string(b[:2]) == "MM" {
		en = binary.BigEndian
	}
	at := int(en.Uint32(b[4:]))
	if en.Uint16(b[2:]) != 42 || at+2 > len(b) {
		return nil, damaged
	}
	tags := map[uint16][]float64{}
	for i, n := 0, int(en.Uint16(b[at:])); i < n; i++ {
		entry := at + 2 + i*12
		if entry+12 > len(b) {
			return nil, damaged
		}
		tag, kind, count := en.Uint16(b[entry:]), en.Uint16(b[entry+2:]), int(en.Uint32(b[entry+4:]))
		size := map[uint16]int{3: 2, 4: 4, 12: 8}[kind]
		if size == 0 || tag == 320 { // words, or the colours
			continue
		}
		data := b[entry+8 : entry+12]
		if count > len(b)/size {
			return nil, damaged
		}
		if count*size > 4 {
			start := int(en.Uint32(data))
			if start+count*size > len(b) {
				return nil, damaged
			}
			data = b[start : start+count*size]
		}
		for k := range count {
			switch kind {
			case 3:
				tags[tag] = append(tags[tag], float64(en.Uint16(data[k*2:])))
			case 4:
				tags[tag] = append(tags[tag], float64(en.Uint32(data[k*4:])))
			case 12:
				tags[tag] = append(tags[tag], math.Float64frombits(en.Uint64(data[k*8:])))
			}
		}
	}
	is := func(tag uint16, want ...float64) bool { return slices.Equal(tags[tag], want) }
	starts, sizes, scale, corner := tags[273], tags[279], tags[33550], tags[33922]
	if !is(258, 16) || !is(259, 1) || len(tags[256]) != 1 || len(tags[257]) != 1 ||
		len(starts) != len(sizes) || len(scale) < 2 || scale[0] <= 0 || scale[0] != scale[1] || len(corner) < 5 {
		return nil, damaged
	}
	// Which way it is drawn: polar stereographic, on Hughes' ellipsoid.
	drawn := float64(3411)
	if south {
		drawn = 3412
	}
	if !slices.Contains(tags[34735], drawn) {
		return nil, errors.New("drawn in another way than expected")
	}
	m := &polarMap{south: south, wide: int(tags[256][0]), high: int(tags[257][0]), left: corner[3], top: corner[4], cell: scale[0]}
	if m.wide > 5000 || m.high > 5000 {
		return nil, damaged
	}
	var raw []byte
	for i := range starts {
		from, to := int(starts[i]), int(starts[i]+sizes[i])
		if to > len(b) {
			return nil, damaged
		}
		raw = append(raw, b[from:to]...)
	}
	if len(raw) < m.wide*m.high*2 { // the last strip can be as long as the others
		return nil, damaged
	}
	m.fill(func(i int) int { return int(en.Uint16(raw[i*2:])) })
	return m, nil
}

// fill takes over the file's numbers. Where it has none, at the coast and
// around the pole, it is taken to be as next to it: the app draws the land
// over it, and no sea may show in between.
func (m *polarMap) fill(at func(int) int) {
	const unknown = -1
	m.ice = make([]float64, m.wide*m.high)
	for i := range m.ice {
		if n := at(i); n <= iceFull {
			m.ice[i] = float64(n) / iceFull
		} else {
			m.ice[i] = unknown
		}
	}
	// The hole around the pole is up to 12 cells wide; a coast takes 2.
	for round := range 12 {
		next := slices.Clone(m.ice)
		for i, ice := range m.ice {
			if ice != unknown || round >= 2 && at(i) != icePole {
				continue
			}
			sum, n := 0.0, 0
			for dy := -1; dy <= 1; dy++ {
				for dx := -1; dx <= 1; dx++ {
					x, y := i%m.wide+dx, i/m.wide+dy
					if x >= 0 && y >= 0 && x < m.wide && y < m.high && m.ice[y*m.wide+x] != unknown {
						sum += m.ice[y*m.wide+x]
						n++
					}
				}
			}
			if n > 0 {
				next[i] = sum / float64(n)
			}
		}
		m.ice = next
	}
	// These maps count the ice shelves of Antarctica as land: the app doesn't,
	// and would have open water there.
	shelves := polarDistance(60 * math.Pi / 180)
	for i := range m.ice {
		if m.ice[i] != unknown {
			continue
		}
		x, y := m.left+(float64(i%m.wide)+0.5)*m.cell, m.top-(float64(i/m.wide)+0.5)*m.cell
		m.ice[i] = 0
		if m.south && math.Hypot(x, y) < shelves {
			m.ice[i] = 1
		}
	}
}

// Hughes' ellipsoid, and the latitude where these maps are true to size.
const (
	hughesRadius       = 6378273.0
	hughesEccentricity = 0.081816153
	trueAtLat          = 70 * math.Pi / 180
)

// polarDistance is how far from the pole a latitude is on such a map, in
// metres (Snyder, Map Projections, 1987, 21-33 to 21-40).
func polarDistance(lat float64) float64 {
	t := func(lat float64) float64 {
		s := hughesEccentricity * math.Sin(lat)
		return math.Tan(math.Pi/4-lat/2) / math.Pow((1-s)/(1+s), hughesEccentricity/2)
	}
	s := hughesEccentricity * math.Sin(trueAtLat)
	return hughesRadius * math.Cos(trueAtLat) / math.Sqrt(1-s*s) * t(lat) / t(trueAtLat)
}

// onMap is where a place is, in cells from the corner. The north has 45
// degrees west pointing down, the south has Greenwich pointing up.
func (m *polarMap) onMap(lon, lat float64) (x, y float64) {
	if m.south {
		far, a := polarDistance(-lat*math.Pi/180), lon*math.Pi/180
		x, y = far*math.Sin(a), far*math.Cos(a)
	} else {
		far, a := polarDistance(lat*math.Pi/180), (lon+45)*math.Pi/180
		x, y = far*math.Sin(a), -far*math.Cos(a)
	}
	return (x - m.left) / m.cell, (m.top - y) / m.cell
}

// drawOn puts the ice on a picture of the whole world, with Greenwich in the
// middle and north up, white for all ice.
func (m *polarMap) drawOn(img *image.Gray) {
	size := img.Rect.Size()
	for py := range size.Y {
		lat := 90 - (float64(py)+0.5)*180/float64(size.Y)
		if m.south != (lat < 0) || math.Abs(lat) < 30 {
			continue
		}
		for px := range size.X {
			x, y := m.onMap((float64(px)+0.5)*360/float64(size.X)-180, lat)
			if ice := m.between(x-0.5, y-0.5); ice > 0 {
				img.SetGray(px, py, color.Gray{Y: uint8(math.Round(ice * 255))})
			}
		}
	}
}

// between is the ice at a point between the middles of four cells.
func (m *polarMap) between(x, y float64) float64 {
	x0, y0 := math.Floor(x), math.Floor(y)
	at := func(x, y int) float64 {
		if x < 0 || y < 0 || x >= m.wide || y >= m.high {
			return 0
		}
		return m.ice[y*m.wide+x]
	}
	i, j, fx, fy := int(x0), int(y0), x-x0, y-y0
	return (at(i, j)*(1-fx)+at(i+1, j)*fx)*(1-fy) + (at(i, j+1)*(1-fx)+at(i+1, j+1)*fx)*fy
}
