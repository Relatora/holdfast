package osm

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"math"
	"os"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"
)

// listed reads an address file back as lines that say what it holds.
func listed(t *testing.T, pack []byte) []string {
	t.Helper()
	if string(pack[:5]) != "HFAD\x01" {
		t.Fatalf("starts with %q", pack[:5])
	}
	pack = pack[5:]
	number := func() uint64 {
		v, n := binary.Uvarint(pack)
		if n <= 0 {
			t.Fatal("ends too early")
		}
		pack = pack[n:]
		return v
	}
	signed := func() int64 { return unzigzag(number()) }
	text := func() string {
		n := number()
		s := string(pack[:n])
		pack = pack[n:]
		return s
	}
	towns := []string{"?"}
	for range number() {
		towns = append(towns, text())
	}
	type street struct {
		name  string
		bytes uint64
	}
	streets := make([]street, number())
	for i := range streets {
		name := text()
		streets[i] = street{name + ", " + towns[number()], number()}
	}
	var out []string
	for _, s := range streets {
		left := uint64(len(pack)) - s.bytes
		var lat, lon int64
		place := func() string {
			lat, lon = lat+signed(), lon+signed()
			return fmt.Sprintf("%.3f %.3f", float64(lat)/1e5, float64(lon)/1e5)
		}
		n := int64(0)
		for range number() {
			coded := number()
			n += unzigzag(coded / 2)
			name := fmt.Sprint(n)
			if coded%2 == 1 {
				name = text()
			}
			out = append(out, fmt.Sprintf("%s: %s at %s", s.name, name, place()))
		}
		n = 0
		for range number() {
			n += signed()
			to, step := n+signed(), number()
			line := fmt.Sprintf("%s: %d to %d by %d", s.name, n, to, step)
			for range number() {
				line += " | " + place()
			}
			out = append(out, line)
		}
		if uint64(len(pack)) != left {
			t.Fatalf("%s takes another %d bytes", s.name, int64(len(pack))-int64(left))
		}
	}
	if len(pack) != 0 {
		t.Errorf("%d bytes too many", len(pack))
	}
	return out
}

func everywhere(_, _ float64) bool { return true }

var world = Box{-180, -90, 180, 90}

func house(id int64, lat, lon float64, tags ...string) testNode {
	return testNode{id, lat, lon, tagged(tags...)}
}

func tagged(pairs ...string) Tags {
	tags := Tags{}
	for i := 0; i < len(pairs); i += 2 {
		tags["addr:"+pairs[i]] = pairs[i+1]
	}
	return tags
}

func TestAddressesInEveryWayTheyAreMapped(t *testing.T) {
	path := writeCountry(t, "a.osm.pbf", []testNode{
		// On a point. The second is a shop in the same building.
		house(1, 43.001, -82.001, "housenumber", "10", "street", "Oak Street", "city", "Elmford"),
		house(2, 43.0011, -82.001, "housenumber", "10", "street", "Oak Street", "city", "Elmford"),
		house(3, 43.002, -82.001, "housenumber", "12A", "street", "Oak Street"),
		// Corners of a building.
		house(10, 43.010, -82.010), house(11, 43.010, -82.012), house(12, 43.012, -82.012), house(13, 43.012, -82.010),
		// The ends of a row, with a bend between them.
		house(20, 43.020, -82.020, "housenumber", "101", "street", "Long Road", "city", "Elmford"),
		house(21, 43.021, -82.021),
		house(22, 43.022, -82.020, "housenumber", "199", "street", "Long Road", "city", "Elmford"),
		// Ends of rows that make no sense: other streets, an odd with an even.
		house(23, 43.030, -82.020, "housenumber", "1", "street", "Long Road", "city", "Elmford"),
		house(24, 43.031, -82.020, "housenumber", "9", "street", "Short Road", "city", "Elmford"),
		house(25, 43.032, -82.020, "housenumber", "20", "street", "Short Road", "city", "Elmford"),
		// Only the line knows the street.
		house(26, 43.040, -82.020, "housenumber", "2"), house(27, 43.041, -82.020, "housenumber", "8"),
		// A relation knows the street of these.
		house(30, 43.050, -82.020, "housenumber", "5"),
		// Without streets, and by the block.
		house(40, 43.060, -82.020, "housenumber", "7", "place", "Millbrook"),
		house(41, 43.070, -82.020, "housenumber", "２号", "block_number", "7番地", "neighbourhood", "東山一丁目", "city", "川市", "suburb", "南区"),
		house(42, 43.071, -82.020, "housenumber", "3", "block_number", "9", "quarter", "東山", "neighbourhood", "2丁目", "city", "川市"),
		// Nothing to go by.
		house(50, 43.080, -82.020, "housenumber", "4", "city", "Elmford"),
	}, []testWay{
		{100, []int64{10, 11, 12, 13, 10}, tagged("housenumber", "44", "street", "Oak Street", "city", "Elmford")},
		{101, []int64{20, 21, 22}, tagged("interpolation", "odd")},
		{102, []int64{23, 24, 25}, tagged("interpolation", "odd")},
		{103, []int64{26, 27}, tagged("interpolation", "even", "street", "Side Lane")},
		{104, []int64{10, 11, 12, 13, 10}, tagged("housenumber", "6")},
		{105, []int64{10, 11, 12, 13, 10}, nil},
	}, []testRelation{
		{id: 200, members: []member{{memberNode, 30, "house"}, {memberWay, 104, "house"}}, tags: Tags{"type": "associatedStreet", "name": "Rue Neuve"}},
		{id: 201, members: []member{{memberWay, 105, "outer"}}, tags: Tags{"type": "multipolygon", "addr:housenumber": "46", "addr:street": "Oak Street"}},
	})
	found, err := ReadAddresses([]string{path}, 2, everywhere)
	if err != nil {
		t.Fatal(err)
	}
	// The app's own tests read this very file: test/placement/address_book_test.dart.
	const shared = "../../test/placement/elmford.addresses.bin"
	if os.Getenv("WRITE_SHARED") != "" {
		if err := os.WriteFile(shared, found.Pack(world), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if kept, err := os.ReadFile(shared); err != nil || !bytes.Equal(kept, found.Pack(world)) {
		t.Errorf("the file that the app's tests read is another (%v); if the format changed, write it again with WRITE_SHARED=1", err)
	}
	got := listed(t, found.Pack(world))
	want := []string{
		"Long Road, Elmford: 1 at 43.030 -82.020",
		"Long Road, Elmford: 101 to 199 by 2 | 43.020 -82.020 | 43.021 -82.021 | 43.022 -82.020",
		"Millbrook, 川市南区: 7 at 43.060 -82.020",
		"Oak Street, Elmford: 10 at 43.001 -82.001",
		"Oak Street, Elmford: 12A at 43.002 -82.001",
		"Oak Street, Elmford: 44 at 43.011 -82.011",
		"Oak Street, Elmford: 46 at 43.011 -82.011",
		"Rue Neuve, Elmford: 6 at 43.011 -82.011",
		"Rue Neuve, Elmford: 5 at 43.050 -82.020",
		"Short Road, Elmford: 9 at 43.031 -82.020",
		"Short Road, Elmford: 20 at 43.032 -82.020",
		"Side Lane, Elmford: 2 to 8 by 2 | 43.040 -82.020 | 43.041 -82.020",
		"東山2丁目, 川市: 9-3 at 43.071 -82.020",
		"東山一丁目, 川市南区: 7-2 at 43.070 -82.020",
	}
	// Those that name no town have the one around them, see the next test.
	slices.Sort(got)
	slices.Sort(want)
	for i := range max(len(got), len(want)) {
		g, w := "nothing", "nothing"
		if i < len(got) {
			g = got[i]
		}
		if i < len(want) {
			w = want[i]
		}
		if g != w {
			t.Errorf("got  %s\nwant %s", g, w)
		}
	}
}

func TestHousesWithoutATownGetTheOneAround(t *testing.T) {
	var nodes []testNode
	add := func(lat float64, town string) {
		n := house(int64(len(nodes)+1), lat, 10, "housenumber", fmt.Sprint(len(nodes)+1), "street", "High Street")
		if town != "" {
			n.tags["addr:city"] = town
		}
		nodes = append(nodes, n)
	}
	add(50.000, "North")
	add(50.001, "North")
	add(50.002, "South") // a mistake of somebody's
	add(50.003, "")      // 4: North
	add(50.012, "")      // 5: a kilometre on, still North
	add(50.100, "")      // 6: far from any
	path := writeCountry(t, "a.osm.pbf", nodes, nil, nil)
	found, err := ReadAddresses([]string{path}, 1, everywhere)
	if err != nil {
		t.Fatal(err)
	}
	got := strings.Join(listed(t, found.Pack(world)), "\n")
	for _, want := range []string{"North: 4 at", "North: 5 at", "?: 6 at"} {
		if !strings.Contains(got, want) {
			t.Errorf("no %q in\n%s", want, got)
		}
	}
}

func TestAddressesOfSquaresAndBorders(t *testing.T) {
	// The border between two squares, and each side's country has all three.
	border := -74.53125
	nodes := []testNode{
		house(1, 45.0, border-0.001, "housenumber", "1", "street", "Border Road", "city", "Twin"),
		house(2, 45.0, border+0.001, "housenumber", "9", "street", "Border Road", "city", "Twin"),
		house(3, 45.02, border+0.001, "housenumber", "30", "street", "Border Road", "city", "Twin"),
	}
	ways := []testWay{{10, []int64{1, 2}, tagged("interpolation", "odd")}}
	a, b := writeCountry(t, "a.osm.pbf", nodes, ways, nil), writeCountry(t, "b.osm.pbf", nodes, ways, nil)
	found, err := ReadAddresses([]string{a, b}, 2, everywhere)
	if err != nil {
		t.Fatal(err)
	}
	west, east, empty := SquareAt(45, border-0.01), SquareAt(45, border+0.01), SquareAt(0, 0)
	packs := found.Divide([]Square{west, east, empty})
	if got := listed(t, packs[west]); len(got) != 1 || !strings.Contains(got[0], "1 to 9 by 2") {
		t.Errorf("west has %q", got)
	}
	if got := listed(t, packs[east]); len(got) != 1 || !strings.Contains(got[0], "30 at") {
		t.Errorf("east has %q", got)
	}
	// A square without a single address still has a file: that is the answer.
	if got := packs[empty]; len(got) == 0 || len(listed(t, got)) != 0 {
		t.Errorf("the empty one has %q", got)
	}
	// Outside is left out while reading, but not the end of a row that starts inside.
	found, err = ReadAddresses([]string{a}, 1, func(_, lon float64) bool { return lon < border })
	if err != nil {
		t.Fatal(err)
	}
	if got := listed(t, found.Pack(world)); len(got) != 1 {
		t.Errorf("inside are %q", got)
	}
}

func TestPlainNumber(t *testing.T) {
	for number, want := range map[string]string{
		" 12 ": "12", "１２－３": "12-3", "7番2号": "7-2", "8番地先": "8", "100號": "100", "6а-1": "6а-1", "R # 9": "R # 9", "12–14": "12-14",
	} {
		if got := plainNumber(number); got != want {
			t.Errorf("%q became %q, not %q", number, got, want)
		}
	}
	if n := leading("99999999999999999999"); n != 999999999 {
		t.Errorf("a number too long is %d", n)
	}
}

// TestCityAddresses writes the addresses of a real city, or with a folder as
// the way out those of the squares within KM of its middle:
//
//	CITY=-76.36,45.17,-75.25,45.62 CITY_FILES=ontario.osm.pbf CITY_OUT=ottawa.addresses.bin \
//	    go test ./osm -run TestCityAddresses -v
func TestCityAddresses(t *testing.T) {
	where, files, out := os.Getenv("CITY"), os.Getenv("CITY_FILES"), os.Getenv("CITY_OUT")
	if where == "" || files == "" || out == "" {
		t.Skip("only with CITY, CITY_FILES and CITY_OUT")
	}
	var area Box
	if _, err := fmt.Sscanf(where, "%g,%g,%g,%g", &area.West, &area.South, &area.East, &area.North); err != nil {
		t.Fatal(err)
	}
	inside := func(lat, lon float64) bool {
		return lat >= area.South && lat <= area.North && lon >= area.West && lon <= area.East
	}
	var squares []Square
	if km := 0.0; os.Getenv("KM") != "" {
		fmt.Sscan(os.Getenv("KM"), &km)
		squares = SquaresAround((area.South+area.North)/2, (area.West+area.East)/2, km)
		inside = func(lat, lon float64) bool { return slices.Contains(squares, SquareAt(lat, lon)) }
	}
	started := time.Now()
	found, err := ReadAddresses(strings.Split(files, ","), runtime.GOMAXPROCS(0), inside)
	if err != nil {
		t.Fatal(err)
	}
	var memory runtime.MemStats
	runtime.ReadMemStats(&memory)
	t.Logf("read in %s, %d MB from the system; %d doors, %d rows", time.Since(started).Round(time.Second), memory.Sys>>20, len(found.doors), len(found.spans))
	packs := map[string][]byte{out: nil}
	if squares == nil {
		packs[out] = found.Pack(area)
	} else {
		clear(packs)
		for s, pack := range found.Divide(squares) {
			packs[out+"/"+s.ID()+".addresses.bin"] = pack
		}
	}
	for path, pack := range packs {
		doors, rows := 0, 0
		for _, line := range listed(t, pack) {
			if strings.Contains(line, " | ") {
				rows++
			} else {
				doors++
			}
		}
		t.Logf("%s: %.2f MB, %d doors, %d rows", path, math.Round(float64(len(pack))/1e4)/100, doors, rows)
		if err := os.WriteFile(path, pack, 0o644); err != nil {
			t.Fatal(err)
		}
	}
}
