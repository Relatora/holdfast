package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"fmt"
	"image"
	"image/png"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// serve answers every path with its page, and everything else with a 404.
func serve(t *testing.T, pages map[string]string) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		page, ok := pages[r.URL.Path]
		if !ok {
			http.NotFound(w, r)
			return
		}
		fmt.Fprint(w, page)
	}))
	t.Cleanup(srv.Close)
	return srv
}

const bergHead = "\ufeffIceberg,Length (NM),Width (NM),Latitude,Longitude,Area (sqMI),Area (sqNM),Area (sqKM),Last Update\r\n"

// Rows of the table of 24 December 2026, and some that are no good.
func TestIcebergs(t *testing.T) {
	now := time.Date(2026, 12, 29, 12, 0, 0, 0, time.UTC)
	srv := serve(t, map[string]string{"/": bergHead +
		"D15A,51,22,-66.63,81.92,1172.77,885.59,3037.47,12/24/2026\r\n" +
		"b22f,14,7,-67.44,-175.06,84.93,64.13,219.96,12/24/2026\r\n" +
		"C99,14,7,-67.44,-175.06,84.93,64.13,219.96,10/1/2026\r\n" + // not seen for months
		"C98,14,7,,-175.06,84.93,64.13,219.96,12/24/2026\r\n" + // nowhere
		"C97,,,-60,10,,,,12/24/2026\r\n"})
	events, err := icebergs(srv.Client(), srv.URL)(context.Background(), now)
	if err != nil {
		t.Fatal(err)
	}
	if len(events) != 3 {
		t.Fatalf("got %d, want 3: %+v", len(events), events)
	}
	big, small, bare := events[0], events[1], events[2]
	if big.ID != "usnic:D15A" || big.Level != 2 || big.Facts["longKm"] != 94.0 || big.Facts["wideKm"] != 41.0 || big.Facts["areaKm2"] != 3037.0 {
		t.Errorf("the largest = %+v", big)
	}
	if !big.At.Equal(time.Date(2026, 12, 24, 0, 0, 0, 0, time.UTC)) || !big.From.Before(now.Add(-worldSpan)) {
		t.Errorf("seen %v, since %v: want the 24th, and there for the whole picture", big.At, big.From)
	}
	if small.Name != "B22F" || small.Level != 1 || small.Lon != -175.06 {
		t.Errorf("a small one = %+v", small)
	}
	if len(bare.Facts) != 0 {
		t.Errorf("no size is known of it: %+v", bare.Facts)
	}
}

func TestATableOfIcebergsThatIsNoLongerKeptUp(t *testing.T) {
	now := time.Date(2026, 12, 29, 12, 0, 0, 0, time.UTC)
	for name, page := range map[string]string{
		"empty":         "",
		"other columns": "Iceberg,Latitude,Longitude\nA1,-60,10\n",
		"old":           bergHead + "D15A,51,22,-66.63,81.92,1172.77,885.59,3037.47,12/24/2025\n",
		"a web page":    "<html><body>Moved</body></html>",
	} {
		srv := serve(t, map[string]string{"/": page})
		if events, err := icebergs(srv.Client(), srv.URL)(context.Background(), now); err == nil {
			t.Errorf("%s: got %+v, want an error", name, events)
		}
	}
}

func standing(number int, name string, lat, lon float64, year int, known string) string {
	return fmt.Sprintf(`{"properties":{"VolcanoNumber":%d,"VolcanoName":%q,"LatitudeDecimal":%g,"LongitudeDecimal":%g,`+
		`"StartDate":null,"StartDateYear":%d,"StartDateMonth":null,"StartDateDay":null,"EndDate":%q}}`, number, name, lat, lon, year, known)
}

func TestVolcanoesThatHaveBeenEruptingForYears(t *testing.T) {
	now := time.Date(2026, 12, 29, 12, 0, 0, 0, time.UTC)
	srv := serve(t, map[string]string{"/": `{"features":[` + strings.Join([]string{
		standing(390020, "Erebus", -77.53, 167.17, 1972, "20261115"),
		standing(222120, "Lengai, Ol Doinyo", -2.764, 35.914, 2017, "20261004"),
		standing(257100, "Yasur", -19.532, 169.447, 1270, "20261115"),
		standing(1, "Quiet", 1, 1, 2001, "20240101"),
	}, ",") + `]}`})
	events, err := standingEruptions(srv.Client(), srv.URL)(context.Background(), now)
	if err != nil || len(events) != 3 {
		t.Fatalf("got %+v, %v", events, err)
	}
	if e := events[0]; e.ID != "gvp:390020" || e.Kind != "eruption" || e.Till != nil || e.Facts["sinceYear"] != 1972 || e.Source != volcanoesSource {
		t.Errorf("Erebus = %+v", e)
	}
	if events[1].Name != "Ol Doinyo Lengai" || events[2].From.Year() != 1270 {
		t.Errorf("got %q and %v", events[1].Name, events[2].From)
	}
}

func TestAVolcanoIsThereOnce(t *testing.T) {
	over := time.Now()
	old := func(name string, lat, lon float64) WorldEvent {
		return WorldEvent{Kind: "eruption", Name: name, Lat: lat, Lon: lon, Facts: map[string]any{"sinceYear": 2017}}
	}
	got := withoutDoubles([]WorldEvent{
		old("Aira", 31.5772, 130.6589), old("Erebus", -77.53, 167.17), old("Marapi", -0.38, 100.47), old("At 180", 10, 179.95),
		{Kind: "eruption", Name: "Sakurajima (aira Caldera)", Lat: 31.6, Lon: 130.65},
		{Kind: "eruption", Name: "Marapi", Lat: -0.38, Lon: 100.47, Till: &over}, // its ash is gone, and it goes on
		{Kind: "eruption", Name: "Beside it", Lat: 10, Lon: -179.95},
		{Kind: "quake", Name: "Ross Island", Lat: -77.5, Lon: 167.2},
	})
	var names []string
	for _, e := range got {
		names = append(names, e.Name)
		if e.Name == "Marapi" && isStanding(e) && !e.From.Equal(over) {
			t.Errorf("the replay has two of Marapi: it is there from %s, and its ash until %s", e.From, over)
		}
	}
	if s := strings.Join(names, ", "); s != "Erebus, Marapi, Sakurajima (aira Caldera), Marapi, Beside it, Ross Island" {
		t.Errorf("left: %s", s)
	}
}

// polarFile is a small map as the ice center makes them, with cells of 250 km
// and numbers from [at]. Its two strips lie in the wrong order, with bytes
// to spare after the last, as in the real ones.
func polarFile(south bool, at func(x, y int) int) string {
	const wide, high = 31, 44
	left, top, drawn := -3850000.0, 5850000.0, uint16(3411)
	if south {
		left, top, drawn = -3950000, 4350000, 3412
	}
	en := binary.LittleEndian
	var cells []byte
	for i := range wide * high {
		cells = en.AppendUint16(cells, uint16(at(i%wide, i/wide)))
	}
	half := wide * high / 2 * 2
	const data = 400
	b := make([]byte, data)
	copy(b, "II*\x00\x08\x00\x00\x00")
	b = append(append(append(b, cells[half:]...), 0, 0, 0, 0), cells[:half]...)
	second, first := uint32(data), uint32(data+len(cells)-half+4)
	entries := 0
	extra := 200
	put := func(tag, kind uint16, count int, value []byte) {
		e := b[10+entries*12:]
		en.PutUint16(e, tag)
		en.PutUint16(e[2:], kind)
		en.PutUint32(e[4:], uint32(count))
		if len(value) > 4 {
			en.PutUint32(e[8:], uint32(extra))
			extra += copy(b[extra:], value)
		} else {
			copy(e[8:], value)
		}
		entries++
	}
	short := func(v ...uint16) (out []byte) {
		for _, n := range v {
			out = en.AppendUint16(out, n)
		}
		return out
	}
	long := func(v ...uint32) (out []byte) {
		for _, n := range v {
			out = en.AppendUint32(out, n)
		}
		return out
	}
	double := func(v ...float64) (out []byte) {
		for _, n := range v {
			out = en.AppendUint64(out, math.Float64bits(n))
		}
		return out
	}
	put(256, 3, 1, short(wide))
	put(257, 3, 1, short(high))
	put(258, 3, 1, short(16))
	put(259, 3, 1, short(1))
	put(273, 4, 2, long(first, second))
	put(279, 4, 2, long(uint32(half), uint32(len(cells)-half+4)))
	put(33550, 12, 3, double(250000, 250000, 0))
	put(33922, 12, 6, double(0, 0, 0, left, top, 0))
	put(34735, 3, 4, short(3072, 0, 1, drawn))
	en.PutUint16(b[8:], uint16(entries))
	return string(b)
}

// cellAt is the cell of a small map that has the place in it.
func cellAt(south bool, lon, lat float64) (int, int) {
	m := &polarMap{south: south, left: -3850000, top: 5850000, cell: 250000}
	if south {
		m.left, m.top = -3950000, 4350000
	}
	x, y := m.onMap(lon, lat)
	return int(x), int(y)
}

// The corners that the ice center gives for its maps.
func TestThePolarMapsAreWhereTheyShouldBe(t *testing.T) {
	for _, c := range []struct {
		south    bool
		lon, lat float64
	}{{false, 168.35, 30.98}, {true, -42.24, -39.23}} {
		m := &polarMap{south: c.south, left: -3850000, top: 5850000, cell: 25000}
		if c.south {
			m.left, m.top = -3950000, 4350000
		}
		if x, y := m.onMap(c.lon, c.lat); math.Abs(x) > 0.1 || math.Abs(y) > 0.1 {
			t.Errorf("the corner of the map (south: %v) is at %.2f, %.2f", c.south, x, y)
		}
	}
}

func iceFolders(day string, north, south string) map[string]string {
	pages := map[string]string{}
	for pole, letter := range map[string]string{"north": "N", "south": "S"} {
		root := "/" + pole + "/daily/geotiff/"
		pages[root] = `<a href="../">up</a><a href="2025/">2025/</a><a href="2026/">2026/</a><a href="2027/">2027/</a>`
		pages[root+"2025/"], pages[root+"2027/"] = "", "" // nothing in the new year yet
		pages[root+"2026/"] = `<a href="11_Nov/">11_Nov/</a><a href="12_Dec/">12_Dec/</a>`
		pages[root+"2026/11_Nov/"] = ""
		name := letter + "_" + day + "_concentration_v4.0.tif"
		pages[root+"2026/12_Dec/"] = `<a href="` + letter + `_20261201_concentration_v4.0.tif">x</a><a href="` + name + `">x</a>` +
			`<a href="` + letter + "_" + day + `_extent_v4.0.tif">x</a>`
		pages[root+"2026/12_Dec/"+name] = map[string]string{"N": north, "S": south}[letter]
	}
	return pages
}

func TestSeaIceBecomesALayer(t *testing.T) {
	// Ice north of Alaska and all of it in the hole over the pole, land in
	// Siberia; in the south ice off Dronning Maud Land and a shelf.
	bx, by := cellAt(false, -155, 77)
	px, py := cellAt(false, 0, 89.9)
	north := polarFile(false, func(x, y int) int {
		switch {
		case abs(x-px) <= 1 && abs(y-py) <= 1:
			return icePole
		case abs(x-bx) <= 1 && abs(y-by) <= 1 || abs(x-px) <= 3 && abs(y-py) <= 3:
			return iceFull
		case x > 25:
			return 2540
		}
		return 0
	})
	sx, sy := cellAt(true, 0, -66)
	south := polarFile(true, func(x, y int) int {
		switch lx, ly := cellAt(true, 0, -89.9); {
		case abs(x-sx) <= 2 && y <= sy+1 && y >= sy-3:
			return iceFull / 2
		case abs(x-lx) <= 7 && abs(y-ly) <= 7:
			return 2540
		}
		return 0
	})
	srv := serve(t, iceFolders("20261228", north, south))
	world := &World{layers: []*worldLayer{{ID: "ice", Name: seaIceSource, read: (&seaIce{client: srv.Client(), url: srv.URL + "/"}).read}}}
	now := time.Date(2027, 1, 1, 3, 0, 0, 0, time.UTC)
	if v := world.view(now); v.Layers != nil {
		t.Errorf("a layer before there is one: %+v", v.Layers)
	}
	if err := world.refreshLayer(context.Background(), world.layers[0], now); err != nil {
		t.Fatal(err)
	}
	v := world.view(now)
	if len(v.Layers) != 1 || v.Layers[0].File != "ice-20261228-00.png" || v.Layers[0].Day.Day() != 28 {
		t.Fatalf("layers = %+v", v.Layers)
	}

	// Through the front door, as a phone gets it.
	handler := (&Server{world: world}).Routes()
	get := func(file string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, httptest.NewRequest("GET", "/v1/world/layers/"+file, nil))
		return w
	}
	if got := get("ice-20261227-00.png").Code; got != http.StatusNotFound {
		t.Errorf("a file that isn't there answers %d", got)
	}
	answer := get(v.Layers[0].File)
	img, err := png.Decode(bytes.NewReader(answer.Body.Bytes()))
	if err != nil {
		t.Fatal(err)
	}
	if img.Bounds().Size() != image.Pt(layerWide, layerHigh) {
		t.Errorf("it is %v", img.Bounds())
	}
	white := func(lon, lat float64) float64 {
		r, _, _, _ := img.At(int((lon+180)*4), int((90-lat)*4)).RGBA()
		return float64(r) / 0xFFFF
	}
	for _, p := range []struct {
		where          string
		lon, lat, want float64
	}{
		{"north of Alaska", -155, 77, 1},
		{"the pole", 30, 89.8, 1},
		{"the Atlantic", -40, 50, 0},
		{"the equator", 0, 0, 0},
		{"off Dronning Maud Land", 0, -66, 0.5},
		{"an ice shelf", -178, -82, 1},
		{"the Southern Ocean", 100, -55, 0},
	} {
		if got := white(p.lon, p.lat); math.Abs(got-p.want) > 0.2 {
			t.Errorf("%s: %.2f of it is ice, want %.2f", p.where, got, p.want)
		}
	}

	// Nothing newer: the same file stays, and nothing is read again.
	srv.Config.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, ".tif") {
			t.Errorf("read %s again", r.URL.Path)
		}
		page := iceFolders("20261228", "", "")[r.URL.Path]
		fmt.Fprint(w, page)
	})
	if err := world.refreshLayer(context.Background(), world.layers[0], now); err != nil || world.layerFile("ice-20261228-00.png") == nil {
		t.Errorf("the second time: %v", err)
	}
}

func TestALayerThatIsMissingIsAskedForAgainSoon(t *testing.T) {
	l := &worldLayer{ID: "currents", Every: 3 * time.Hour}
	if wait := l.retryAfter(); wait > 2*time.Minute {
		t.Errorf("nothing to show, and it waits %s", wait)
	}
	l.file = []byte("yesterday's")
	if wait := l.retryAfter(); wait < 10*time.Minute {
		t.Errorf("there is one to show, and it asks again after %s", wait)
	}
}

func TestIceMapsThatAreNoMaps(t *testing.T) {
	good := polarFile(false, func(int, int) int { return 0 })
	if _, err := readPolarMap([]byte(good), false); err != nil {
		t.Fatal(err)
	}
	if _, err := readPolarMap([]byte(good), true); err == nil {
		t.Error("the north passes for the south")
	}
	for _, cut := range []int{0, 5, 9, 60, 150, 399, 1000, len(good) - 10} {
		if _, err := readPolarMap([]byte(good[:cut]), false); err == nil {
			t.Errorf("cut off after %d bytes it is still a map", cut)
		}
	}
	// Whatever is in it, it must not bring the server down.
	for i := range len(good[:400]) {
		bad := []byte(good)
		bad[i] ^= 0xFF
		readPolarMap(bad, false)
	}
}

func abs(n int) int { return max(n, -n) }
