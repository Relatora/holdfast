package osm

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"os"
	"slices"
	"strings"
	"testing"
)

// businessLines reads a file of businesses back as lines that say what it holds.
func businessLines(t *testing.T, pack []byte) []string {
	t.Helper()
	if string(pack[:5]) != "HFBU\x01" {
		t.Fatalf("starts with %q", pack[:5])
	}
	if mark := string(pack[len(pack)-4:]); mark != "HFOH" {
		t.Fatalf("ends with %q", mark)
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
	text := func() string {
		n := number()
		s := string(pack[:n])
		pack = pack[n:]
		return s
	}
	texts := func() []string {
		all := []string{"-"}
		for range number() {
			all = append(all, text())
		}
		return all
	}
	names, wheres := texts(), texts()
	type group struct {
		kind         string
		count, bytes uint64
	}
	groups := make([]group, number())
	for i := range groups {
		groups[i] = group{text(), number(), number()}
	}
	var out []string
	for _, g := range groups {
		left := uint64(len(pack)) - g.bytes
		var lat, lon int64
		for range g.count {
			name, other, street, town, house := names[number()], names[number()], wheres[number()], wheres[number()], text()
			lat, lon = lat+unzigzag(number()), lon+unzigzag(number())
			out = append(out, fmt.Sprintf("%s: %s (%s) %s|%s|%s at %.3f %.3f", g.kind, name, other, house, street, town, float64(lat)/1e5, float64(lon)/1e5))
		}
		if uint64(len(pack)) != left {
			t.Fatalf("%s takes another %d bytes", g.kind, uint64(len(pack))-left)
		}
	}
	if tail := binary.LittleEndian.Uint32(pack[len(pack)-8:]); int(tail) != len(pack)-8 {
		t.Errorf("%d bytes of opening hours, said to be %d", len(pack)-8, tail)
	}
	hours := texts()
	for i := range out {
		if open := hours[number()]; open != "-" {
			out[i] += " open " + open
		}
	}
	return out
}

func shop(id int64, lat, lon float64, pairs ...string) testNode {
	tags := Tags{}
	for i := 0; i < len(pairs); i += 2 {
		tags[pairs[i]] = pairs[i+1]
	}
	return testNode{id, lat, lon, tags}
}

func TestBusinesses(t *testing.T) {
	path := writeCountry(t, "a.osm.pbf", []testNode{
		shop(1, 43.001, -82.001, "amenity", "cafe", "name", "Bean There", "addr:street", "Oak Street", "addr:housenumber", "10", "addr:city", "Elmford", "opening_hours", "Mo-Fr 08:00-17:00; Sa 09:00-13:00"),
		shop(2, 43.030, -82.001, "amenity", "cafe", "name", "McDonald's Café", "brand", "McDonald's"),
		shop(3, 43.003, -82.001, "amenity", "bank", "name", "Bank of Elmford", "addr:street", "Oak Street", "opening_hours", "Mo-Fr 09:30-16:00"),
		shop(4, 43.004, -82.001, "amenity", "restaurant", "name", "Roma", "cuisine", "Pizza;italian"),
		shop(5, 43.005, -82.001, "shop", "hairdresser", "name", "Müller"),
		shop(6, 43.006, -82.001, "amenity", "cafe", "name", "スターバックス", "name:en", "Starbucks", "addr:city", "川市"),
		shop(7, 43.007, -82.001, "amenity", "place_of_worship", "religion", "muslim", "name", "Al-Noor"),
		shop(8, 43.008, -82.001, "tourism", "hotel", "name", "Hotel Astoria"),
		shop(9, 43.009, -82.001, "railway", "station", "name", "Elmford Central"),
		// Good without a name.
		shop(10, 43.010, -82.001, "amenity", "atm"),
		// These are on the places list, or no place to go.
		shop(20, 43.011, -82.001, "amenity", "pharmacy", "name", "Pill Box"),
		shop(21, 43.012, -82.001, "shop", "supermarket", "name", "Foodland"),
		shop(22, 43.013, -82.001, "amenity", "bench", "name", "Bench"),
		shop(23, 43.014, -82.001, "shop", "vacant", "name", "To Let"),
		shop(24, 43.015, -82.001, "amenity", "restaurant"),
		shop(25, 43.016, -82.001, "leisure", "park", "name", "Mine", "access", "private"),
		// The corners of a shop, and of a park around another.
		shop(30, 43.020, -82.020), shop(31, 43.020, -82.022), shop(32, 43.022, -82.022), shop(33, 43.022, -82.020),
		// The café in that shop, by the same name.
		shop(34, 43.0211, -82.0211, "shop", "books", "name", "Page One", "addr:street", "High Street", "addr:housenumber", "4", "opening_hours", "Mo-Fr 09:30-16:00"),
	}, []testWay{
		{100, []int64{30, 31, 32, 33, 30}, Tags{"building": "yes", "shop": "books", "name": "Page One"}},
		{101, []int64{30, 31, 32, 33, 30}, nil},
	}, []testRelation{
		{id: 200, members: []member{{memberWay, 101, "outer"}}, tags: Tags{"type": "multipolygon", "leisure": "park", "name": "Elm Park"}},
	})
	found, err := ReadBusinesses([]string{path, path}, 2, everywhere)
	if err != nil {
		t.Fatal(err)
	}
	// The app's own tests read this very file: test/placement/business_book_test.dart.
	const shared = "../../test/placement/elmford.businesses.bin"
	if os.Getenv("WRITE_SHARED") != "" {
		if err := os.WriteFile(shared, found.Pack(world), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if kept, err := os.ReadFile(shared); err != nil || !bytes.Equal(kept, found.Pack(world)) {
		t.Errorf("the file that the app's tests read is another (%v); if the format changed, write it again with WRITE_SHARED=1", err)
	}
	got := businessLines(t, found.Pack(world))
	slices.Sort(got)
	want := []string{
		"atm: - (-) |-|- at 43.010 -82.001",
		"bank: Bank of Elmford (-) |Oak Street|- at 43.003 -82.001 open Mo-Fr 09:30-16:00",
		"books: Page One (-) 4|High Street|- at 43.021 -82.021 open Mo-Fr 09:30-16:00",
		"cafe: Bean There (-) 10|Oak Street|Elmford at 43.001 -82.001 open Mo-Fr 08:00-17:00; Sa 09:00-13:00",
		"cafe: McDonald's Café (-) |-|- at 43.030 -82.001",
		"cafe: スターバックス (Starbucks) |-|川市 at 43.006 -82.001",
		"hairdresser: Müller (-) |-|- at 43.005 -82.001",
		"hotel: Hotel Astoria (-) |-|- at 43.008 -82.001",
		"park: Elm Park (-) |-|- at 43.021 -82.021",
		"place_of_worship/muslim: Al-Noor (-) |-|- at 43.007 -82.001",
		"restaurant/pizza;italian: Roma (-) |-|- at 43.004 -82.001",
		"station: Elmford Central (-) |-|- at 43.009 -82.001",
	}
	if !slices.Equal(got, want) {
		t.Errorf("got\n%s\nwant\n%s", strings.Join(got, "\n"), strings.Join(want, "\n"))
	}
	// Every business is in one square, and in none twice.
	here, there := SquareAt(43.001, -82.001), SquareAt(10, 10)
	parts := found.Divide([]Square{here, there})
	if n := len(businessLines(t, parts[here])); n != len(want) {
		t.Errorf("%d in their square, want %d", n, len(want))
	}
	// A square without any still has a file: that is the answer.
	if n := len(businessLines(t, parts[there])); n != 0 {
		t.Errorf("%d in the sea", n)
	}
}
