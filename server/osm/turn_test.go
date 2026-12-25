package osm

import (
	"fmt"
	"math"
	"os"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"
)

// A crossing at node 1, with a street from each side; a main street that runs
// past a side street at node 2 without being split; and a road with separate
// lanes for both directions and a link between them.
//
//	        31                 71              84 <- 83
//	        |                  |                     |
//	11 ---- 1 ---- 21   61 --- 2 --- 62     81 -> 82 -> 85
//	        |
//	        41
var (
	turnNodes = []testNode{
		{1, 45, -75, nil}, {2, 45, -74.9, nil},
		{11, 45, -75.01, nil}, {12, 45.001, -75.005, nil}, // a bend on the way to 11
		{21, 45, -74.99, nil}, {31, 45.01, -75, nil}, {41, 44.99, -75, nil},
		{61, 45, -74.91, nil}, {62, 45, -74.89, nil}, {71, 45.01, -74.9, nil},
		{81, 45, -74.81, nil}, {82, 45, -74.8, nil}, {83, 45.0002, -74.8, nil}, {84, 45.0002, -74.81, nil}, {85, 45, -74.79, nil},
	}
	turnWays = []testWay{
		{10, []int64{11, 12, 1}, Tags{"highway": "primary"}},
		{20, []int64{1, 21}, Tags{"highway": "primary"}},
		{30, []int64{1, 31}, Tags{"highway": "residential"}},
		{40, []int64{41, 1}, Tags{"highway": "residential"}},
		{60, []int64{61, 2, 62}, Tags{"highway": "primary"}},
		{70, []int64{71, 2}, Tags{"highway": "residential"}},
		{80, []int64{81, 82}, Tags{"highway": "primary", "oneway": "yes"}},
		{81, []int64{82, 85}, Tags{"highway": "primary", "oneway": "yes"}},
		{90, []int64{82, 83}, Tags{"highway": "primary_link"}},
		{100, []int64{83, 84}, Tags{"highway": "primary", "oneway": "yes"}},
	}
)

func turnRelation(value string, from, via, to int64, tags Tags) testRelation {
	r := testRelation{id: 1, tags: Tags{"type": "restriction"}, members: []member{
		{memberWay, from, "from"}, {memberNode, via, "via"}, {memberWay, to, "to"},
	}}
	if via > 50 {
		r.members[1].kind = memberWay
	}
	if value != "" {
		r.tags["restriction"] = value
	}
	for k, v := range tags {
		r.tags[k] = v
	}
	return r
}

func TestForbiddenTurns(t *testing.T) {
	const always = ""
	for _, c := range []struct {
		name     string
		relation testRelation
		want     []string // the ends of the streets, in the order driven
		hours    string
	}{
		{"no left", turnRelation("no_left_turn", 10, 1, 30, nil), []string{"11 1 31"}, always},
		{"only straight on forbids the rest", turnRelation("only_straight_on", 10, 1, 20, nil), []string{"11 1 11", "11 1 31", "11 1 41"}, always},
		{"no turning back", turnRelation("no_u_turn", 10, 1, 10, nil), []string{"11 1 11"}, always},
		{"left off a street that runs on", turnRelation("no_left_turn", 60, 2, 70, nil), []string{"61 2 71"}, always},
		{"right off it", turnRelation("no_right_turn", 60, 2, 70, nil), []string{"62 2 71"}, always},
		{"left onto it", turnRelation("no_left_turn", 70, 2, 60, nil), []string{"71 2 62"}, always},
		{"over a link", turnRelation("no_u_turn", 80, 90, 100, nil), []string{"81 82 83 84"}, always},
		{"at certain hours", turnRelation("", 10, 1, 30, Tags{"restriction:conditional": "no_left_turn @ (Mo-Fr 07:00-09:00,16:00-18:00; Sa 10:00-12:00)"}),
			[]string{"11 1 31"}, "[{31 420 540} {31 960 1080} {32 600 720}]"},
		{"for cars", turnRelation("", 10, 1, 30, Tags{"restriction:motor_vehicle": "no_left_turn"}), []string{"11 1 31"}, always},

		{"not for cars", turnRelation("no_left_turn", 10, 1, 30, Tags{"except": "bus; motorcar"}), nil, always},
		{"for lorries", turnRelation("", 10, 1, 30, Tags{"restriction:hgv": "no_left_turn"}), nil, always},
		{"by weight", turnRelation("", 10, 1, 30, Tags{"restriction:conditional": "no_left_turn @ (weight > 5)"}), nil, always},
		{"on red only", turnRelation("no_right_turn_on_red", 10, 1, 40, nil), nil, always},
		{"nobody can come that way", turnRelation("no_left_turn", 100, 90, 80, nil), nil, always},
		{"streets that don't meet", turnRelation("no_left_turn", 10, 1, 70, nil), nil, always},
		{"a street that isn't there", turnRelation("no_left_turn", 10, 1, 99, nil), nil, always},
	} {
		data, err := Read([]string{writeCountry(t, "a.osm.pbf", turnNodes, turnWays, []testRelation{c.relation})}, 2)
		if err != nil {
			t.Fatal(err)
		}
		n := data.Network
		turns, _ := n.turns(n.junctions())
		var got []string
		when := always
		for _, list := range turns {
			for _, turn := range list {
				ends := []string{fmt.Sprint(n.ids[turn.halves[0].start()])}
				for _, h := range turn.halves {
					ends = append(ends, fmt.Sprint(n.ids[h.end()]))
				}
				got = append(got, strings.Join(ends, " "))
				if turn.hours != nil {
					when = fmt.Sprint(turn.hours)
				}
			}
		}
		slices.Sort(got)
		if !slices.Equal(got, c.want) || when != c.hours {
			t.Errorf("%s: %q %s, not %q %s", c.name, got, when, c.want, c.hours)
		}
	}
}

// The streets are named by the bend next to the junction, also where the
// street belongs to another square.
func TestTurnsInThePack(t *testing.T) {
	relations := []testRelation{turnRelation("no_left_turn", 10, 1, 30, Tags{"restriction:conditional": "no_u_turn @ (Mo-Su 22:00-06:00)"})}
	data, err := Read([]string{writeCountry(t, "a.osm.pbf", turnNodes, turnWays, relations)}, 2)
	if err != nil {
		t.Fatal(err)
	}
	place := func(lat, lon float64) [2]int64 { return [2]int64{int64(math.Round(lat * 1e6)), int64(math.Round(lon * 1e6))} }
	want := [][2]int64{place(45, -75), place(45.001, -75.005), place(45.01, -75)}
	d := decode(t, data.Network.Whole())
	night := hours{{everyDay, 22 * 60, 6 * 60}}
	if len(d.turns) != 2 || !slices.Equal(d.turns[0].places, want) || !slices.Equal(d.turns[1].places, want) ||
		d.turns[0].hours != nil || !slices.Equal(d.turns[1].hours, night) {
		t.Errorf("%v, not %v always and %v", d.turns, want, night)
	}
	var found int
	for _, pack := range data.Network.Routes([]Square{SquareAt(45, -75), SquareAt(45.01, -75.01), SquareAt(45, -74.8)}) {
		found += len(decode(t, pack).turns)
	}
	if found != 2 {
		t.Errorf("%d turns in the squares, not 2", found)
	}
	// A city map has what is in its own area only.
	if d := decode(t, data.Network.Within(Box{-74.95, 44.9, -74.85, 45.1})); len(d.edges) != 3 || len(d.turns) != 0 {
		t.Errorf("%d streets and %d turns in the area, not 3 and 0", len(d.edges), len(d.turns))
	}
}

func TestHours(t *testing.T) {
	for text, want := range map[string]string{
		"Mo-Fr 07:00-09:00":                  "[{31 420 540}]",
		"07:30-08:30":                        "[{127 450 510}]",
		"Mo-Sa 08:00-20:00; Su,PH off":       "[{63 480 1200}]",
		"Fr-Mo 22:00-06:00":                  "[{113 1320 360}]",
		"Mo,We 09:00-10:00, 11:00-12:00":     "[{5 540 600} {5 660 720}]",
		"Sa,Su":                              "[{96 0 1440}]",
		"24/7":                               "[{127 0 1440}]",
		"sunrise-sunset":                     "",
		"weight>5":                           "",
		"Mo-Fr 07:00-09:00 AND length > 7 m": "",
		"Mar-Oct Mo-Fr 07:00-09:00":          "",
		"":                                   "",
	} {
		got := ""
		if h, ok := hoursOf(text); ok {
			got = fmt.Sprint([]span(h))
		}
		if got != want {
			t.Errorf("%q: %s, not %s", text, got, want)
		}
	}
}

// TestCityTurns makes a real city's streets, and says how many of the rules
// around it could be used:
//
//	CITY=-76.36,45.17,-75.25,45.62 CITY_FILES=ontario.osm.pbf CITY_OUT=ottawa.routing.bin \
//	    go test ./osm -run TestCityTurns -v
func TestCityTurns(t *testing.T) {
	where, files, out := os.Getenv("CITY"), os.Getenv("CITY_FILES"), os.Getenv("CITY_OUT")
	if where == "" || files == "" || out == "" {
		t.Skip("only with CITY, CITY_FILES and CITY_OUT")
	}
	var area Box
	if _, err := fmt.Sscanf(where, "%g,%g,%g,%g", &area.West, &area.South, &area.East, &area.North); err != nil {
		t.Fatal(err)
	}
	started := time.Now()
	data, err := Read(strings.Split(files, ","), runtime.GOMAXPROCS(0))
	if err != nil {
		t.Fatal(err)
	}
	read := time.Since(started)
	_, count := data.Network.turns(data.Network.junctions())
	pack := data.Network.Within(area)
	d := decode(t, pack)
	t.Logf("read in %s; %d of %d rules used; the city: %.1f MB, %d streets, %d forbidden rows",
		read.Round(time.Second), count.used, count.rules, float64(len(pack))/1e6, len(d.edges), len(d.turns))
	if err := os.WriteFile(out, pack, 0o644); err != nil {
		t.Fatal(err)
	}
}
