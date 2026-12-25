package osm

import (
	"cmp"
	"math"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

// Addresses are the numbered doors of an area, for finding one without a
// connection.
//
// OpenStreetMap writes them down in several ways, and countries differ in
// which: on a point, on a building's outline, as two numbered ends of a line
// with the houses in between left to work out (most of Canada), with the
// street's name only on a relation that has the houses as members (much of
// France), after a village where streets have no names, and by the block in
// Japan.
type Addresses struct {
	names []string // of streets, and of what stands in for one
	towns []string // the first is no town
	doors []door
	spans []terrace
}

type door struct {
	street, town uint32
	number       string
	lat, lon     int32
}

// terrace is a row of houses of which only the first and the last are known.
type terrace struct {
	street, town uint32
	from, to     int
	step         int // from one house to the next: 2 on one side of a street
	line         []spot
}

type spot struct{ lat, lon int32 }

// address is what the tags of one house say.
type address struct{ street, town, number string }

// addressOf reads the tags of a house. street is its name when a relation
// says it, and may be blank.
func addressOf(tag tagReader, street string) (address, bool) {
	number := plainNumber(tag("addr:housenumber"))
	if number == "" || len(number) > 40 {
		return address{}, false
	}
	first := func(keys ...string) string {
		for _, key := range keys {
			if value := strings.TrimSpace(tag(key)); value != "" {
				return value
			}
		}
		return ""
	}
	a := address{number: number, town: first("addr:city", "addr:town", "addr:village", "addr:hamlet")}
	if a.street = first("addr:street"); a.street == "" {
		a.street = street
	}
	if a.street == "" {
		a.street = first("addr:place")
	}
	if a.street != "" {
		return a, true
	}
	// Blocks have numbers here, not streets: Kyobashi 1-chome, block 7,
	// house 2.
	quarter, part := first("addr:quarter"), first("addr:neighbourhood")
	if a.street = part; !strings.HasPrefix(part, quarter) {
		a.street = quarter + part
	}
	if block := plainNumber(tag("addr:block_number")); block != "" {
		a.number = block + "-" + number
	}
	if ward := first("addr:suburb"); ward != "" && !strings.HasSuffix(a.town, ward) {
		a.town += ward
	}
	return a, a.street != ""
}

// "7番2号" is block 7, house 2.
var betweenNumbers = regexp.MustCompile(`(\d)(?:番地の|番地|番|号)(\d)`)

var numberMarks = strings.NewReplacer("番地先", "", "番地", "", "番", "", "号", "", "號", "")

// plainNumber writes a house number the way people type it: digits as on any
// keyboard, and without the words that only say that it is a number.
func plainNumber(number string) string {
	number = strings.Map(func(r rune) rune {
		switch {
		case r >= '！' && r <= '～':
			return r - '！' + '!' // the wide forms of East Asia
		case r == '\u3000':
			return ' '
		case r == '−' || r == '‐' || r == '–':
			return '-'
		}
		return r
	}, number)
	number = betweenNumbers.ReplaceAllString(number, "$1-$2")
	return strings.TrimSpace(numberMarks.Replace(number))
}

// leading is the number that a house number starts with, 0 if it has none.
func leading(number string) int {
	end := 0
	for end < len(number) && end < 9 && number[end] >= '0' && number[end] <= '9' {
		end++
	}
	n, _ := strconv.Atoi(number[:end])
	return n
}

// plainly is a house number that is nothing but a number.
func plainly(number string) (int, bool) {
	n := leading(number)
	return n, strconv.Itoa(n) == number
}

// stepOf reads how houses count on along a line; 0 when that isn't known.
func stepOf(interpolation string) int {
	switch interpolation {
	case "odd", "even":
		return 2
	case "all":
		return 1
	}
	n, _ := strconv.Atoi(interpolation)
	return max(n, 0)
}

// ---- reading -----------------------------------------------------------------

// ReadAddresses goes through country files and keeps the addresses inside an
// area. Like Read it takes relations first, then ways, then points, so that
// only what turns out to be needed is ever in memory.
func ReadAddresses(paths []string, workers int, inside func(lat, lon float64) bool) (*Addresses, error) {
	r := addressReader{
		workers: workers,
		inside:  func(lat, lon int32) bool { return inside(degrees(lat), degrees(lon)) },
		streets: map[member]string{}, outer: map[int64]address{}, seen: map[int64]bool{},
		out: &Addresses{towns: []string{""}}, nameOf: map[string]uint32{}, townOf: map[string]uint32{"": 0}, numbers: map[string]string{},
	}
	var files []*File
	for _, path := range paths {
		f, err := Open(path)
		if err != nil {
			return nil, err
		}
		defer f.Close()
		files = append(files, f)
	}
	for _, step := range []func(*File) error{r.relations, r.ways} {
		for _, f := range files {
			if err := step(f); err != nil {
				return nil, err
			}
		}
	}
	r.collect()
	for _, f := range files {
		if err := r.nodes(f); err != nil {
			return nil, err
		}
	}
	r.addSpans()
	r.addBuildings()
	r.out.nameTowns()
	return r.out, nil
}

type addressReader struct {
	workers int
	inside  func(lat, lon int32) bool

	streets map[member]string // by house, from relations
	outer   map[int64]address // buildings with a courtyard, by a way around them
	seen    map[int64]bool    // ways, as a border has them in both files

	buildings []building
	lines     []numberedLine

	ids  []int64 // the points whose place is needed, in rising order
	at   []spot
	ends map[uint32]door // those of them with a number, that a line may end at

	out     *Addresses
	nameOf  map[string]uint32
	townOf  map[string]uint32
	numbers map[string]string
}

// building is a house with the first point of its outline, and one across.
type building struct {
	address
	a, b int64
}

type numberedLine struct {
	street, town string
	step         int
	nodes        []int64
}

func (r *addressReader) relations(f *File) error {
	type house struct {
		member
		street string
	}
	type yard struct {
		way int64
		address
	}
	type part struct {
		houses []house
		yards  []yard
	}
	return each(f, kindRelations, r.workers, func(b *block) (part, error) {
		var p part
		err := b.relations(func(id int64, tags tagSource, members func() ([]member, error)) error {
			tag := text(tags)
			kind := tag("type")
			street := ""
			if kind == "associatedStreet" || kind == "street" {
				if street = tag("addr:street"); street == "" {
					street = tag("name")
				}
			}
			own, numbered := addressOf(tag, "")
			if street == "" && !numbered {
				return nil
			}
			all, err := members()
			if err != nil {
				return err
			}
			for _, m := range all {
				if street != "" && m.role != "street" {
					p.houses = append(p.houses, house{member{kind: m.kind, id: m.id}, street})
				}
				if numbered && m.kind == memberWay && m.role != "inner" {
					p.yards = append(p.yards, yard{m.id, own})
					break
				}
			}
			return nil
		})
		return p, err
	}, func(p part) {
		for _, h := range p.houses {
			r.streets[h.member] = h.street
		}
		for _, y := range p.yards {
			r.outer[y.way] = y.address
		}
	})
}

func (r *addressReader) ways(f *File) error {
	type part struct {
		ids       []int64
		buildings []building
		lines     []numberedLine
	}
	return each(f, kindWays, r.workers, func(b *block) (part, error) {
		var p part
		err := b.ways(func(id int64, tags tagSource, refs func() ([]int64, error)) error {
			tag := text(tags)
			line := tags.get("addr:interpolation") != nil
			own, numbered := r.outer[id]
			if !numbered && !line && tags.get("addr:housenumber") != nil {
				own, numbered = addressOf(tag, r.streets[member{kind: memberWay, id: id}])
			}
			if !line && !numbered {
				return nil
			}
			nodes, err := refs()
			if err != nil || len(nodes) == 0 {
				return err
			}
			p.ids = append(p.ids, id)
			p.lines = append(p.lines, numberedLine{})
			p.buildings = append(p.buildings, building{})
			at := len(p.ids) - 1
			if line {
				p.lines[at] = numberedLine{tag("addr:street"), tag("addr:city"), stepOf(tag("addr:interpolation")), slices.Clone(nodes)}
			} else {
				p.buildings[at] = building{own, nodes[0], nodes[len(nodes)/2]}
			}
			return nil
		})
		return p, err
	}, func(p part) {
		for i, id := range p.ids {
			if r.seen[id] {
				continue
			}
			r.seen[id] = true
			if len(p.lines[i].nodes) > 0 {
				r.lines = append(r.lines, p.lines[i])
			} else {
				r.buildings = append(r.buildings, p.buildings[i])
			}
		}
	})
}

// collect lists the points whose place is needed.
func (r *addressReader) collect() {
	r.seen, r.outer = nil, nil
	for _, b := range r.buildings {
		r.ids = append(r.ids, b.a, b.b)
	}
	for _, l := range r.lines {
		r.ids = append(r.ids, l.nodes...)
	}
	slices.Sort(r.ids)
	r.ids = slices.Clone(slices.Compact(r.ids))
	r.at = make([]spot, len(r.ids))
	for i := range r.at {
		r.at[i].lat = missing
	}
	r.ends = map[uint32]door{}
}

func (r *addressReader) nodes(f *File) error {
	type found struct {
		address
		spot
		index  uint32
		needed bool
	}
	// A point that a line ends at has to be known for the line, also when it
	// is only just outside.
	return each(f, kindNodes, r.workers, func(b *block) ([]found, error) {
		var p []found
		next, started := 0, false
		err := b.nodes(func(id int64, lat, lon int32, tags tagSource) {
			if !started {
				next, _ = slices.BinarySearch(r.ids, id)
				started = true
			}
			for next < len(r.ids) && r.ids[next] < id {
				next++
			}
			needed := next < len(r.ids) && r.ids[next] == id
			if needed {
				r.at[next] = spot{lat, lon}
			}
			if len(tags.keys) == 0 || tags.get("addr:housenumber") == nil || !needed && !r.inside(lat, lon) {
				return
			}
			if a, ok := addressOf(text(tags), r.streets[member{kind: memberNode, id: id}]); ok {
				p = append(p, found{a, spot{lat, lon}, uint32(next), needed})
			} else if number := plainNumber(string(tags.get("addr:housenumber"))); needed && number != "" {
				// The line may know the street.
				p = append(p, found{address{number: number}, spot{lat, lon}, uint32(next), true})
			}
		})
		return p, err
	}, func(p []found) {
		for _, h := range p {
			d := r.door(h.address, h.spot)
			if h.needed {
				r.ends[h.index] = d
			} else {
				r.out.doors = append(r.out.doors, d)
			}
		}
	})
}

func (r *addressReader) door(a address, at spot) door {
	number, ok := r.numbers[a.number]
	if !ok {
		number = a.number
		r.numbers[number] = number
	}
	return door{r.name(a.street), r.town(a.town), number, at.lat, at.lon}
}

func (r *addressReader) name(s string) uint32 {
	i, ok := r.nameOf[s]
	if !ok {
		i = uint32(len(r.out.names))
		r.nameOf[s], r.out.names = i, append(r.out.names, s)
	}
	return i
}

func (r *addressReader) town(s string) uint32 {
	i, ok := r.townOf[s]
	if !ok {
		i = uint32(len(r.out.towns))
		r.townOf[s], r.out.towns = i, append(r.out.towns, s)
	}
	return i
}

func (r *addressReader) index(id int64) (uint32, bool) {
	i, ok := slices.BinarySearch(r.ids, id)
	return uint32(i), ok && r.at[i].lat != missing
}

// addSpans cuts lines at every point with a number: each piece is a row of
// houses. The ends of a row needn't be listed on their own as well.
func (r *addressReader) addSpans() {
	inRow := map[uint32]bool{}
	nameless := r.name("")
	for _, line := range r.lines {
		var from door
		var fromAt uint32
		var row []spot
		for _, id := range line.nodes {
			i, ok := r.index(id)
			if !ok {
				continue
			}
			row = append(row, r.at[i])
			end, numbered := r.ends[i]
			if !numbered {
				continue
			}
			if end.street == nameless && line.street != "" {
				end.street = r.name(line.street)
				if end.town == 0 {
					end.town = r.town(line.town)
				}
				r.ends[i] = end
			}
			a, plainA := plainly(from.number)
			b, plainB := plainly(end.number)
			if len(row) > 1 && plainA && plainB && a != b && line.step > 0 && (b-a)%line.step == 0 &&
				from.street == end.street && end.street != nameless && (r.inside(row[0].lat, row[0].lon) || r.inside(end.lat, end.lon)) {
				town := from.town
				if town == 0 {
					town = end.town
				}
				r.out.spans = append(r.out.spans, terrace{from.street, town, a, b, line.step, row})
				inRow[fromAt], inRow[i] = true, true
			}
			from, fromAt, row = end, i, []spot{r.at[i]}
		}
	}
	for i, end := range r.ends {
		if !inRow[i] && end.street != nameless && r.inside(end.lat, end.lon) {
			r.out.doors = append(r.out.doors, end)
		}
	}
	r.lines, r.ends = nil, nil
}

// addBuildings puts each number in the middle of its house, near enough.
func (r *addressReader) addBuildings() {
	for _, b := range r.buildings {
		i, okA := r.index(b.a)
		j, okB := r.index(b.b)
		if !okA || !okB {
			continue
		}
		at := spot{r.at[i].lat/2 + r.at[j].lat/2, r.at[i].lon/2 + r.at[j].lon/2}
		if r.inside(at.lat, at.lon) {
			r.out.doors = append(r.out.doors, r.door(b.address, at))
		}
	}
	r.buildings = nil
}

// ---- towns -------------------------------------------------------------------

// nameTowns gives a house that doesn't say its town the one that most houses
// around it are in, up to two kilometres away. Two towns can both have a Main
// Street 12.
func (a *Addresses) nameTowns() {
	const cell = 50000 // half a kilometre, in ten-millionths of a degree
	type square struct{ y, x int32 }
	of := func(lat, lon int32) square { return square{lat / cell, lon / cell} }
	votes := map[square]map[uint32]int{}
	vote := func(town uint32, lat, lon int32) {
		if town == 0 {
			return
		}
		s := of(lat, lon)
		if votes[s] == nil {
			votes[s] = map[uint32]int{}
		}
		votes[s][town]++
	}
	for _, d := range a.doors {
		vote(d.town, d.lat, d.lon)
	}
	for _, s := range a.spans {
		vote(s.town, s.line[0].lat, s.line[0].lon)
	}
	known := map[square]uint32{}
	around := func(lat, lon int32) uint32 {
		s := of(lat, lon)
		if town, ok := known[s]; ok {
			return town
		}
		var best uint32
		for ring := int32(0); ring <= 4 && best == 0; ring++ {
			sum := map[uint32]int{}
			for y := -ring; y <= ring; y++ {
				for x := -ring; x <= ring; x++ {
					if max(y, -y, x, -x) == ring {
						for town, n := range votes[square{s.y + y, s.x + x}] {
							sum[town] += n
						}
					}
				}
			}
			for town, n := range sum {
				if n > sum[best] || n == sum[best] && town < best {
					best = town
				}
			}
		}
		known[s] = best
		return best
	}
	for i, d := range a.doors {
		if d.town == 0 {
			a.doors[i].town = around(d.lat, d.lon)
		}
	}
	for i, s := range a.spans {
		if s.town == 0 {
			a.spans[i].town = around(s.line[0].lat, s.line[0].lon)
		}
	}
}

// ---- the file ----------------------------------------------------------------

// Pack writes the addresses of an area. lib/placement/address_book.dart reads
// it. Numbers are variable-length, those marked ± zigzag, and text has its
// length in front:
//
//	"HFAD", version 1
//	towns: count, then their names
//	streets: count, then for each its name, its town (from 1, 0 is unknown) and
//	         how many bytes it takes further on
//	and for each street, in that order:
//	  doors: count, then ±number×2 (+1 when it is more than that number: the
//	         text follows), ±latitude, ±longitude
//	  rows of houses: count, then ±first, ±(last-first), step, how many points,
//	         and those: ±latitude, ±longitude
//
// Every number and every place is the difference from the one before it in the
// same street, places in hundred-thousandths of a degree: about a metre. A
// search reads the names, and then only the streets it is about.
func (a *Addresses) Pack(area Box) []byte {
	return a.pack(func(lat, lon int32) bool { return area.holds(lat, lon) })
}

// Divide is Pack for squares, all in one go.
func (a *Addresses) Divide(squares []Square) map[Square][]byte {
	out := make(map[Square][]byte, len(squares))
	for _, s := range squares {
		out[s] = a.pack(func(lat, lon int32) bool { return SquareAt(degrees(lat), degrees(lon)) == s })
	}
	return out
}

func (a *Addresses) pack(inside func(lat, lon int32) bool) []byte {
	type key struct{ street, town uint32 }
	type street struct {
		key
		doors []door
		spans []terrace
	}
	found := map[key]*street{}
	at := func(k key) *street {
		if found[k] == nil {
			found[k] = &street{key: k}
		}
		return found[k]
	}
	for _, d := range a.doors {
		if inside(d.lat, d.lon) {
			s := at(key{d.street, d.town})
			s.doors = append(s.doors, d)
		}
	}
	for _, row := range a.spans {
		if inside(row.line[0].lat, row.line[0].lon) {
			s := at(key{row.street, row.town})
			s.spans = append(s.spans, row)
		}
	}
	all := make([]*street, 0, len(found))
	for _, s := range found {
		all = append(all, s)
	}
	slices.SortFunc(all, func(x, y *street) int {
		return cmp.Or(cmp.Compare(a.names[x.street], a.names[y.street]), cmp.Compare(a.towns[x.town], a.towns[y.town]))
	})

	head, body := writer("HFAD\x01"), writer{}
	towns := map[uint32]uint64{0: 0}
	var names []string
	for _, s := range all {
		if _, ok := towns[s.town]; !ok {
			names = append(names, a.towns[s.town])
			towns[s.town] = uint64(len(names))
		}
	}
	head.uint(uint64(len(names)))
	for _, name := range names {
		head.text(name)
	}
	head.uint(uint64(len(all)))
	for _, s := range all {
		start := len(body)
		var last place5
		body.doors(once(s.doors), &last)
		body.spans(s.spans, &last)
		head.text(a.names[s.street])
		head.uint(towns[s.town])
		head.uint(uint64(len(body) - start))
	}
	return append(head, body...)
}

// once sorts doors, and leaves out those that are there already: a building
// and the shop in it, or a border that two files have.
func once(doors []door) []door {
	slices.SortFunc(doors, func(x, y door) int {
		return cmp.Or(cmp.Compare(leading(x.number), leading(y.number)), cmp.Compare(x.number, y.number), cmp.Compare(x.lat, y.lat), cmp.Compare(x.lon, y.lon))
	})
	var out []door
	for _, d := range doors {
		again := false
		for i := len(out) - 1; i >= 0 && out[i].number == d.number && !again; i-- {
			again = metres(degrees(d.lat), degrees(d.lon), degrees(out[i].lat), degrees(out[i].lon)) < 100
		}
		if !again {
			out = append(out, d)
		}
	}
	return out
}

// place5 is a place in hundred-thousandths of a degree.
type place5 struct{ lat, lon int64 }

func (w *writer) place(p spot, last *place5) {
	now := place5{int64(math.Round(degrees(p.lat) * 1e5)), int64(math.Round(degrees(p.lon) * 1e5))}
	w.sint(now.lat - last.lat)
	w.sint(now.lon - last.lon)
	*last = now
}

func (w *writer) doors(doors []door, last *place5) {
	w.uint(uint64(len(doors)))
	before := 0
	for _, d := range doors {
		n, plain := plainly(d.number)
		step := int64(n - before)
		coded := uint64(step<<1) ^ uint64(step>>63)
		if plain {
			w.uint(coded * 2)
		} else {
			w.uint(coded*2 + 1)
			w.text(d.number)
		}
		w.place(spot{d.lat, d.lon}, last)
		before = n
	}
}

func (w *writer) spans(rows []terrace, last *place5) {
	slices.SortFunc(rows, func(x, y terrace) int {
		return cmp.Or(cmp.Compare(x.from, y.from), cmp.Compare(x.to, y.to), cmp.Compare(x.line[0].lat, y.line[0].lat))
	})
	w.uint(uint64(len(rows)))
	before := 0
	for _, row := range rows {
		w.sint(int64(row.from - before))
		w.sint(int64(row.to - row.from))
		w.uint(uint64(row.step))
		w.uint(uint64(len(row.line)))
		for _, p := range row.line {
			w.place(p, last)
		}
		before = row.from
	}
}
