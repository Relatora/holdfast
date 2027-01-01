package osm

import (
	"bytes"
	"compress/zlib"
	"encoding/binary"
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"testing"
)

// The expected files were written by tool/build_routing.py and
// tool/import_pois.py from the same data, the streets around Sarnia's station
// and a made-up street with signs.

func TestStreetsAsThePythonTool(t *testing.T) {
	for _, name := range []string{"sarnia_streets", "signs"} {
		want, err := os.ReadFile("testdata/" + name + ".routing.bin")
		if err != nil {
			t.Fatal(err)
		}
		got := networkOf(readOverpass(t, "testdata/"+name+".json")).Whole()
		if !bytes.Equal(got, want) {
			t.Errorf("%s: %d bytes, not the same as the tool's %d", name, len(got), len(want))
		}
	}
}

func TestPlacesAsThePythonTool(t *testing.T) {
	raw, err := os.ReadFile("testdata/sarnia_places.expected.json")
	if err != nil {
		t.Fatal(err)
	}
	pack := placesOf(readOverpass(t, "testdata/sarnia_places.json")).
		Divide([]string{"all"}, "now", func(_, _ float64) string { return "all" })["all"]
	encoded, err := pack.Encode()
	if err != nil {
		t.Fatal(err)
	}
	var got, want map[string]any
	if err := json.Unmarshal(encoded, &got); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(raw, &want); err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"pois", "parking"} {
		if len(want[key].([]any)) == 0 || !reflect.DeepEqual(got[key], want[key]) {
			t.Errorf("%s differ from the tool's", key)
		}
	}
	if pack.Format != PlacesFormat || pack.Region != "all" {
		t.Errorf("format %d, region %q", pack.Format, pack.Region)
	}
}

func TestSquares(t *testing.T) {
	tokyo := SquareAt(35.68, 139.76)
	if tokyo.ID() != "9-454-201" {
		t.Errorf("Tokyo is in %s", tokyo.ID())
	}
	west, south, east, north := tokyo.Bounds()
	if !(west < 139.76 && 139.76 < east && south < 35.68 && 35.68 < north) {
		t.Errorf("the bounds %v %v %v %v don't hold Tokyo", west, south, east, north)
	}
	for _, id := range []string{"9-454-201", "9-0-511"} {
		if s, err := ParseSquare(id); err != nil || s.ID() != id {
			t.Errorf("%s: %v, %v", id, s, err)
		}
	}
	for _, id := range []string{"", "8-1-1", "9-512-0", "9-1-1x", "9--1-3", "9-01-1"} {
		if _, err := ParseSquare(id); err == nil {
			t.Errorf("%q was taken for a square", id)
		}
	}
}

func TestSquaresAround(t *testing.T) {
	for _, c := range []struct {
		name         string
		lat, lon, km float64
		want         int
	}{
		{"Tokyo", 35.68, 139.76, 100, 14},
		{"London", 51.51, -0.12, 100, 22},
		{"Sarnia", 42.97, -82.4, 50, 8},
	} {
		if got := SquaresAround(c.lat, c.lon, c.km); len(got) != c.want {
			t.Errorf("%s: %d squares, not %d", c.name, len(got), c.want)
		}
	}
	// The date line runs beside Taveuni: squares at both ends of the map.
	fiji := SquaresAround(-16.8, 179.97, 100)
	has := func(x uint16) bool { return slices.ContainsFunc(fiji, func(s Square) bool { return s.X == x }) }
	if len(fiji) > 20 || !has(0) || !has(511) {
		t.Errorf("Taveuni: %v", fiji)
	}
	// Every point of the circle has to be in one of them, everywhere.
	for _, lat := range []float64{-80, -45, 0, 35, 60, 80} {
		for _, lon := range []float64{-180, -179.9, 0, 100, 179.9} {
			found := SquaresAround(lat, lon, 50)
			for turn := range 72 {
				a := float64(turn) * math.Pi / 36
				y := lat + 49.5/111.2*math.Cos(a)
				x := lon + 49.5/111.2*math.Sin(a)/math.Cos(y*math.Pi/180)
				x = math.Mod(x+540, 360) - 180
				if s := SquareAt(y, x); !slices.Contains(found, s) {
					t.Fatalf("%v, %v: %s at %v, %v is missing", lat, lon, s.ID(), y, x)
				}
			}
		}
	}
}

// ---- a small country file ------------------------------------------------------

// message builds a protocol buffer, the opposite of fields.
type message []byte

func (m *message) number(field int, v uint64) {
	*m = binary.AppendUvarint(binary.AppendUvarint(*m, uint64(field)<<3), v)
}

func (m *message) data(field int, data []byte) {
	*m = binary.AppendUvarint(binary.AppendUvarint(*m, uint64(field)<<3|2), uint64(len(data)))
	*m = append(*m, data...)
}

func zigzag(v int64) uint64 { return uint64(v<<1) ^ uint64(v>>63) }

func packed(values ...uint64) []byte {
	var out []byte
	for _, v := range values {
		out = binary.AppendUvarint(out, v)
	}
	return out
}

func packedDeltas(values []int64) []byte {
	var out []byte
	last := int64(0)
	for _, v := range values {
		out = binary.AppendUvarint(out, zigzag(v-last))
		last = v
	}
	return out
}

type testNode struct {
	id       int64
	lat, lon float64
	tags     Tags
}
type testWay struct {
	id    int64
	nodes []int64
	tags  Tags
}
type testRelation struct {
	id      int64
	ways    []int64 // members without a role, or
	members []member
	tags    Tags
}

// writeCountry writes a file as Geofabrik does: sorted, one kind to a block.
func writeCountry(t *testing.T, name string, nodes []testNode, ways []testWay, relations []testRelation) string {
	t.Helper()
	var file []byte
	blob := func(kind string, content []byte) {
		var body message
		body.number(2, uint64(len(content)))
		var squeezed bytes.Buffer
		z := zlib.NewWriter(&squeezed)
		z.Write(content)
		z.Close()
		body.data(3, squeezed.Bytes())
		var header message
		header.data(1, []byte(kind))
		header.number(3, uint64(len(body)))
		file = binary.BigEndian.AppendUint32(file, uint32(len(header)))
		file = append(append(file, header...), body...)
	}
	block := func(fill func(group *message, text func(string) uint64)) {
		words := []string{""}
		var group, table, out message
		fill(&group, func(s string) uint64 {
			i := slices.Index(words, s)
			if i < 0 {
				i = len(words)
				words = append(words, s)
			}
			return uint64(i)
		})
		for _, w := range words {
			table.data(1, []byte(w))
		}
		out.data(1, table)
		out.data(2, group)
		blob("OSMData", out)
	}
	keysAndValues := func(m *message, tags Tags, text func(string) uint64) {
		var keys, values []uint64
		for k, v := range tags {
			keys, values = append(keys, text(k)), append(values, text(v))
		}
		m.data(2, packed(keys...))
		m.data(3, packed(values...))
	}

	var header message
	header.data(4, []byte("OsmSchema-V0.6"))
	header.data(4, []byte("DenseNodes"))
	header.data(5, []byte("Sort.Type_then_ID"))
	blob("OSMHeader", header)
	// Two blocks of nodes, so that the parts have to be put together.
	for half := range slices.Chunk(nodes, (len(nodes)+1)/2) {
		block(func(group *message, text func(string) uint64) {
			var ids, lats, lons []int64
			var tags []uint64
			for _, n := range half {
				ids, lats, lons = append(ids, n.id), append(lats, int64(fixed(n.lat))), append(lons, int64(fixed(n.lon)))
				for k, v := range n.tags {
					tags = append(tags, text(k), text(v))
				}
				tags = append(tags, 0)
			}
			var dense message
			dense.data(1, packedDeltas(ids))
			dense.data(8, packedDeltas(lats))
			dense.data(9, packedDeltas(lons))
			dense.data(10, packed(tags...))
			group.data(2, dense)
		})
	}
	block(func(group *message, text func(string) uint64) {
		for _, w := range ways {
			var m message
			m.number(1, uint64(w.id))
			keysAndValues(&m, w.tags, text)
			m.data(8, packedDeltas(w.nodes))
			group.data(3, m)
		}
	})
	if len(relations) > 0 {
		block(func(group *message, text func(string) uint64) {
			for _, r := range relations {
				var m message
				m.number(1, uint64(r.id))
				keysAndValues(&m, r.tags, text)
				for _, way := range r.ways {
					r.members = append(r.members, member{memberWay, way, ""})
				}
				var roles, kinds []uint64
				var ids []int64
				for _, one := range r.members {
					roles, kinds, ids = append(roles, text(one.role)), append(kinds, uint64(one.kind)), append(ids, one.id)
				}
				m.data(8, packed(roles...))
				m.data(9, packedDeltas(ids))
				m.data(10, packed(kinds...))
				group.data(4, m)
			}
		})
	}
	path := filepath.Join(t.TempDir(), name)
	if err := os.WriteFile(path, file, 0o644); err != nil {
		t.Fatal(err)
	}
	return path
}

// decoded is a pack read back, as far as the tests need it.
type decoded struct {
	speeds []uint64
	lanes  map[uint64]roadLanes
	version  uint64
	vertices [][2]int64
	edges    [][2]uint64
	lengths  []uint64 // decimetres
	names    []string // of each edge
	modes    []uint64
	flags    []uint64
	stations []string
	joins    map[int64][2]int64 // node number to position
	joinAt   map[int]int64      // vertex to node number
	turns    []decodedTurn
}

// decodedTurn is a row of streets that may not be driven one after the other:
// the places next to the junctions between them, with the first junction in
// front.
type decodedTurn struct {
	places [][2]int64
	hours  hours
}

func decode(t *testing.T, pack []byte) decoded {
	t.Helper()
	at := 4
	number := func() uint64 {
		v, n := binary.Uvarint(pack[at:])
		if n <= 0 {
			t.Fatal("the pack ends too soon")
		}
		at += n
		return v
	}
	signed := func() int64 { return unzigzag(number()) }
	text := func() string {
		n := int(number())
		at += n
		return string(pack[at-n : at])
	}
	d := decoded{version: number(), joins: map[int64][2]int64{}, joinAt: map[int]int64{}}
	names := []string{""} // 0 is a street without one
	for range number() {
		names = append(names, text())
	}
	var lat, lon int64
	for range number() {
		lat, lon = lat+signed(), lon+signed()
		d.vertices = append(d.vertices, [2]int64{lat, lon})
	}
	for range number() {
		d.edges = append(d.edges, [2]uint64{number(), number()})
		d.lengths, d.modes = append(d.lengths, number()), append(d.modes, number())
		d.flags = append(d.flags, number())
		number() // class
		d.speeds = append(d.speeds, number())
		d.names = append(d.names, names[number()])
		for range number() {
			signed()
			signed()
		}
	}
	for range number() {
		signed()
		signed()
		d.stations = append(d.stations, text())
	}
	if d.version >= 2 {
		index, id := uint64(0), int64(0)
		for range number() {
			index, id = index+number(), id+signed()
			d.joins[id], d.joinAt[int(index)] = d.vertices[index], id
		}
	}
	for at < len(pack) {
		part, size := number(), int(number())
		end := at + size
		if part == partLanes {
			kinds := []lanes{nil}
			for range number() {
				kind := lanes{}
				for range number() {
					kind = append(kind, uint16(number()))
				}
				kinds = append(kinds, kind)
			}
			edge := uint64(0)
			d.lanes = map[uint64]roadLanes{}
			for range number() {
				edge += number()
				d.lanes[edge] = roadLanes{kinds[number()], kinds[number()]}
			}
			if at != end {
				t.Fatalf("the lanes end at %d, not %d", at, end)
			}
			continue
		}
		if part != partTurns {
			t.Fatalf("part %d", part)
		}
		table := []hours{nil}
		for range number() {
			var h hours
			for range number() {
				h = append(h, span{uint8(number()), uint16(number()), uint16(number())})
			}
			table = append(table, h)
		}
		junction := uint64(0)
		for range number() {
			junction += number()
			turn := decodedTurn{[][2]int64{d.vertices[junction]}, table[number()]}
			for range number() {
				last := turn.places[len(turn.places)-1]
				turn.places = append(turn.places, [2]int64{last[0] + signed(), last[1] + signed()})
			}
			d.turns = append(d.turns, turn)
		}
		if at != end {
			t.Fatalf("the turns end at %d, not at %d", at, end)
		}
	}
	if at != len(pack) {
		t.Errorf("%d bytes left over", len(pack)-at)
	}
	return d
}

func TestReadsAcrossSquaresAndBorders(t *testing.T) {
	// A road along 0.1° north, over the square border at 0° east, with side
	// streets on both sides. The first country has all but the last stretch,
	// the second all but the first.
	nodes := []testNode{
		{1, .1, -.02, nil}, {2, .1, -.005, nil}, {3, .1, .003, nil}, {4, .1, .02, nil},
		{5, .11, -.005, nil}, {6, .11, .003, nil},
		{7, .1005, -.005, Tags{"railway": "station", "name": "Border"}},
		{8, .12, -.01, Tags{"amenity": "drinking_water"}},
		{9, .13, .01, nil}, {10, .13, .03, nil}, {11, .15, .01, nil},
		{12, .1, .019, Tags{"highway": "stop", "direction": "forward"}},
	}
	street := Tags{"highway": "residential", "name": "Long Road"}
	first := []testWay{
		{20, []int64{1, 2, 3}, street},
		{21, []int64{2, 5}, Tags{"highway": "residential"}},
		{23, []int64{1, 2, 3}, Tags{"railway": "rail"}},
		{24, []int64{5, 6}, Tags{"railway": "rail"}}, // nothing but freight
		{25, []int64{9, 10}, nil},
		{26, []int64{10, 11}, nil},
	}
	second := []testWay{
		{20, []int64{1, 2, 3}, street},
		{22, []int64{3, 12, 4}, street},
		{27, []int64{3, 6}, Tags{"highway": "footway"}},
	}
	relations := []testRelation{
		{30, []int64{23}, nil, Tags{"route": "train"}},
		{31, []int64{25, 26}, nil, Tags{"amenity": "hospital", "name": "Two Wings"}},
	}
	paths := []string{
		writeCountry(t, "first.osm.pbf", nodes, first, relations),
		writeCountry(t, "second.osm.pbf", nodes, second, nil),
	}
	data, err := Read(paths, 3)
	if err != nil {
		t.Fatal(err)
	}

	west, east, sea := SquareAt(.1, -.01), SquareAt(.1, .01), SquareAt(30, -40)
	packs := data.Network.Routes([]Square{west, east, sea})
	w, e := decode(t, packs[west]), decode(t, packs[east])
	// 1-2, 2-3 and 2-5, and the railway twice; the middle of 2-3 is west of 0°.
	if len(w.edges) != 5 || !slices.Equal(w.stations, []string{"Border"}) {
		t.Errorf("west: %+v", w)
	}
	// 3-12, 12-4 and 3-6: way 20 is in both files but counts once. At 12 there
	// is a stop sign.
	if len(e.edges) != 3 || !slices.Equal(e.flags, []uint64{stopAtEnd, 0, 0}) {
		t.Errorf("east: %+v", e)
	}
	if w.version != 2 || len(w.joins) != 1 || !reflect.DeepEqual(w.joins, e.joins) || w.joins[3] != [2]int64{100000, 3000} {
		t.Errorf("the squares join at %v and %v, not at node 3", w.joins, e.joins)
	}
	if d := decode(t, packs[sea]); len(d.edges) != 0 {
		t.Errorf("streets at sea: %+v", d)
	}
	// A square has to be the same whichever others are made with it.
	if alone := data.Network.Routes([]Square{east}); !bytes.Equal(alone[east], packs[east]) {
		t.Error("the square is different when made alone")
	}

	ids := []string{west.ID(), east.ID()}
	places := data.Places.Divide(ids, "", func(lat, lon float64) string { return SquareAt(lat, lon).ID() })
	if p := places[west.ID()].Pois; len(p) != 1 || p[0].ID != "n8" {
		t.Errorf("places in the west: %+v", p)
	}
	// In the middle of both wings together.
	if p := places[east.ID()].Pois; len(p) != 1 || p[0].ID != "r31" || p[0].Lat != .14 || p[0].Lon != .02 {
		t.Errorf("places in the east: %+v", p)
	}
}

func TestRefusesBrokenFiles(t *testing.T) {
	good := writeCountry(t, "good.osm.pbf",
		[]testNode{{1, 0, 0, nil}, {2, 1, 1, nil}}, []testWay{{3, []int64{1, 2}, Tags{"highway": "path"}}}, nil)
	raw, err := os.ReadFile(good)
	if err != nil {
		t.Fatal(err)
	}
	for name, content := range map[string][]byte{
		"cut off":     raw[:len(raw)-5],
		"something":   []byte("<!DOCTYPE html><html>not found</html>"),
		"a bad block": append(slices.Clone(raw[:len(raw)-20]), make([]byte, 20)...),
	} {
		path := filepath.Join(t.TempDir(), "broken.osm.pbf")
		if err := os.WriteFile(path, content, 0o644); err != nil {
			t.Fatal(err)
		}
		if _, err := Read([]string{path}, 2); err == nil {
			t.Errorf("%s: no error", name)
		}
	}
}

func TestExtracts(t *testing.T) {
	list, err := ParseExtracts([]byte(`{"features":[
		{"properties":{"id":"land","urls":{"pbf":"https://x/land.osm.pbf"}},"geometry":{"type":"Polygon","coordinates":[[[0,0],[9,0],[9,9],[0,9],[0,0]]]}},
		{"properties":{"id":"west","parent":"land","urls":{"pbf":"https://x/west.osm.pbf"}},"geometry":{"type":"MultiPolygon","coordinates":[[[[0,0],[4,0],[4,9],[0,9],[0,0]],[[1,1],[3,1],[3,3],[1,3],[1,1]]]]}},
		{"properties":{"id":"enclave","parent":"land","urls":{"pbf":"https://x/enclave.osm.pbf"}},"geometry":{"type":"Polygon","coordinates":[[[1,1],[3,1],[3,3],[1,3],[1,1]]]}},
		{"properties":{"id":"east","parent":"land","urls":{"pbf":"https://x/east.osm.pbf"}},"geometry":{"type":"Polygon","coordinates":[[[4,0],[9,0],[9,9],[4,9],[4,0]]]}},
		{"properties":{"id":"both","parent":"land","urls":{"pbf":"https://x/both.osm.pbf"}},"geometry":{"type":"Polygon","coordinates":[[[0,0],[9,0],[9,9],[0,9],[0,0]]]}}
	]}`))
	if err != nil {
		t.Fatal(err)
	}
	names := func(l Extracts) (ids []string) {
		for _, e := range l {
			ids = append(ids, e.ID)
		}
		slices.Sort(ids)
		return ids
	}
	// "land" has smaller parts, and "both" only repeats them.
	if got := names(list); !slices.Equal(got, []string{"east", "enclave", "west"}) {
		t.Errorf("kept %v", got)
	}
	for _, c := range []struct {
		lat, lon float64
		want     []string
	}{
		{2, 2, []string{"enclave"}},
		{6, 4, []string{"east", "west"}},
		{-30, -30, nil},
	} {
		if got := names(list.For(SquareAt(c.lat, c.lon))); !slices.Equal(got, c.want) {
			t.Errorf("%v, %v needs %v, not %v", c.lat, c.lon, got, c.want)
		}
	}
}
