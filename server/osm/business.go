package osm

import (
	"cmp"
	"encoding/binary"
	"slices"
	"strings"
)

// Businesses are the places people go to by name or by kind: "Tim Hortons",
// "a bank", "the museum". What people live on in an emergency is on the places
// list already (place.go) and isn't repeated here, but for hotels: people look
// those up by their street and by their name in Latin letters too, which only
// this has. A city has far more of these than of those, so they are a file of
// their own, which is only read when somebody searches.
type Businesses struct {
	texts []string // names, streets and towns; the first is blank
	kinds []string
	all   []business
}

type business struct {
	kind uint32
	// name is what it calls itself, and other what else people may type: its
	// name in Latin letters, or its brand.
	name, other  uint32
	street, town uint32
	number       string
	hours        uint32 // when it is open, as the map says it
	lat, lon     int32
}

// Kinds that are somewhere to go. Of shops, offices, crafts and health care it
// is all of them, so these are only the keys that have much else in them.
var (
	businessAmenities = setOf(
		"arts_centre", "atm", "bank", "bar", "biergarten", "boat_rental", "bicycle_rental", "bureau_de_change",
		"bus_station", "cafe", "car_rental", "car_wash", "casino", "charging_station", "childcare", "cinema",
		"college", "conference_centre", "courthouse", "crematorium", "dentist", "driving_school", "embassy",
		"events_venue", "exhibition_centre", "fast_food", "ferry_terminal", "food_court", "funeral_hall",
		"grave_yard", "ice_cream", "internet_cafe", "kindergarten", "language_school", "library", "marketplace",
		"money_transfer", "monastery", "music_school", "nightclub", "nursing_home", "payment_centre",
		"place_of_worship", "planetarium", "post_office", "prep_school", "prison", "pub", "public_bath",
		"recycling", "research_institute", "restaurant", "school", "social_centre", "studio", "theatre",
		"toilets", "townhall", "university", "vehicle_inspection", "animal_shelter", "coworking_space",
	)
	businessTourism = setOf(
		"alpine_hut", "apartment", "aquarium", "attraction", "camp_site", "caravan_site", "chalet", "gallery",
		"guest_house", "hostel", "hotel", "motel", "museum", "theme_park", "viewpoint", "zoo",
	)
	businessLeisure = setOf(
		"adult_gaming_centre", "amusement_arcade", "beach_resort", "bowling_alley", "dance", "dog_park",
		"escape_game", "fitness_centre", "garden", "golf_course", "horse_riding", "ice_rink", "indoor_play",
		"marina", "miniature_golf", "nature_reserve", "park", "sauna", "sports_centre", "sports_hall", "stadium",
		"swimming_pool", "trampoline_park", "water_park",
	)
	// Worth finding without a name: one is as good as another.
	namelessBusinesses = setOf("atm", "charging_station", "toilets")
	// Says nothing of what is there.
	noKind = setOf("", "no", "vacant", "disused", "empty")
	// Kinds that are only a yes: the key says it.
	plainKind = setOf("yes", "company", "other", "user defined")
)

// businessKind is what sort of business the tags make it, with what a kitchen
// cooks or who prays there behind a slash: "restaurant/pizza;italian",
// "place_of_worship/muslim". Blank is none.
func businessKind(tag tagReader) string {
	for _, k := range []struct {
		key  string
		only map[string]bool
	}{
		{"amenity", businessAmenities}, {"shop", nil}, {"tourism", businessTourism}, {"leisure", businessLeisure},
		{"healthcare", nil}, {"office", nil}, {"craft", nil},
	} {
		value, _, _ := strings.Cut(tag(k.key), ";")
		value = strings.TrimSpace(value)
		if noKind[value] || k.only != nil && !k.only[value] || len(value) > 40 {
			continue
		}
		if plainKind[value] {
			return k.key
		}
		detail := "cuisine"
		if value == "place_of_worship" {
			detail = "religion"
		} else if k.key != "amenity" {
			return value
		}
		if more := strings.ToLower(strings.TrimSpace(tag(detail))); more != "" && len(more) <= 40 {
			return value + "/" + more
		}
		return value
	}
	if kind := tag("railway"); kind == "station" || kind == "halt" {
		return "station"
	}
	return ""
}

// businessTags is what is kept of one, before its texts are counted.
type businessTags struct{ kind, name, other, street, town, number, hours string }

func businessOf(tag tagReader) (businessTags, bool) {
	kind := businessKind(tag)
	onPlacesList := roleOf(tag) != noRole && !lodgings[tag("tourism")]
	if kind == "" || onPlacesList || tag("access") == "private" {
		return businessTags{}, false
	}
	first := func(keys ...string) string {
		for _, key := range keys {
			if value := strings.TrimSpace(tag(key)); value != "" && len(value) <= 120 {
				return value
			}
		}
		return ""
	}
	b := businessTags{kind: kind, name: first("name", "brand", "operator")}
	// Longer than most texts, and cut short they would say something else.
	if hours := strings.TrimSpace(tag("opening_hours")); len(hours) <= 255 {
		b.hours = hours
	}
	if b.name == "" && !namelessBusinesses[kind] {
		return b, false
	}
	for _, other := range []string{first("name:en", "int_name", "brand:en"), first("brand"), first("official_name")} {
		if other != "" && !strings.Contains(strings.ToLower(b.name), strings.ToLower(other)) {
			b.other = other
			break
		}
	}
	if a, ok := addressOf(tag, ""); ok {
		b.street, b.town, b.number = a.street, a.town, a.number
	} else {
		b.street, b.town = first("addr:street"), first("addr:city")
	}
	return b, true
}

// ---- reading -----------------------------------------------------------------

// ReadBusinesses goes through country files and keeps the businesses inside an
// area: relations first, then ways, then points, as ReadAddresses does.
func ReadBusinesses(paths []string, workers int, inside func(lat, lon float64) bool) (*Businesses, error) {
	r := businessReader{
		workers: workers,
		inside:  func(lat, lon int32) bool { return inside(degrees(lat), degrees(lon)) },
		outer:   map[int64]businessTags{}, seen: map[int64]bool{},
		out: &Businesses{texts: []string{""}}, textOf: map[string]uint32{"": 0}, kindOf: map[string]uint32{},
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
	r.addOutlines()
	return r.out, nil
}

type businessReader struct {
	workers int
	inside  func(lat, lon int32) bool

	outer    map[int64]businessTags // grounds in several parts, by a way around them
	seen     map[int64]bool         // ways, as a border has them in both files
	outlines []grounds

	ids []int64 // the points whose place is needed, in rising order
	at  []spot

	out    *Businesses
	textOf map[string]uint32
	kindOf map[string]uint32
}

// grounds is a business with the first point of its outline, and one across.
type grounds struct {
	businessTags
	a, b int64
}

func (r *businessReader) relations(f *File) error {
	type yard struct {
		way int64
		businessTags
	}
	return each(f, kindRelations, r.workers, func(b *block) ([]yard, error) {
		var p []yard
		err := b.relations(func(id int64, tags tagSource, members func() ([]member, error)) error {
			own, ok := businessOf(text(tags))
			if !ok {
				return nil
			}
			all, err := members()
			if err != nil {
				return err
			}
			for _, m := range all {
				if m.kind == memberWay && m.role != "inner" {
					p = append(p, yard{m.id, own})
					break
				}
			}
			return nil
		})
		return p, err
	}, func(p []yard) {
		for _, y := range p {
			r.outer[y.way] = y.businessTags
		}
	})
}

func (r *businessReader) ways(f *File) error {
	type found struct {
		id int64
		grounds
	}
	return each(f, kindWays, r.workers, func(b *block) ([]found, error) {
		var p []found
		err := b.ways(func(id int64, tags tagSource, refs func() ([]int64, error)) error {
			own, ok := businessOf(text(tags))
			whole, around := r.outer[id]
			if !ok && !around {
				return nil
			}
			nodes, err := refs()
			if err != nil || len(nodes) == 0 {
				return err
			}
			if ok {
				p = append(p, found{id, grounds{own, nodes[0], nodes[len(nodes)/2]}})
			}
			if around {
				p = append(p, found{-id, grounds{whole, nodes[0], nodes[len(nodes)/2]}})
			}
			return nil
		})
		return p, err
	}, func(p []found) {
		for _, w := range p {
			if !r.seen[w.id] {
				r.seen[w.id] = true
				r.outlines = append(r.outlines, w.grounds)
			}
		}
	})
}

// collect lists the points whose place is needed.
func (r *businessReader) collect() {
	r.seen, r.outer = nil, nil
	for _, o := range r.outlines {
		r.ids = append(r.ids, o.a, o.b)
	}
	slices.Sort(r.ids)
	r.ids = slices.Clone(slices.Compact(r.ids))
	r.at = make([]spot, len(r.ids))
	for i := range r.at {
		r.at[i].lat = missing
	}
}

func (r *businessReader) nodes(f *File) error {
	type found struct {
		businessTags
		spot
	}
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
			if next < len(r.ids) && r.ids[next] == id {
				r.at[next] = spot{lat, lon}
			}
			if len(tags.keys) == 0 || !r.inside(lat, lon) {
				return
			}
			if own, ok := businessOf(text(tags)); ok {
				p = append(p, found{own, spot{lat, lon}})
			}
		})
		return p, err
	}, func(p []found) {
		for _, b := range p {
			r.add(b.businessTags, b.spot)
		}
	})
}

// addOutlines puts each of them in the middle of its walls, near enough.
func (r *businessReader) addOutlines() {
	for _, o := range r.outlines {
		i, okA := slices.BinarySearch(r.ids, o.a)
		j, okB := slices.BinarySearch(r.ids, o.b)
		if !okA || !okB || r.at[i].lat == missing || r.at[j].lat == missing {
			continue
		}
		at := spot{r.at[i].lat/2 + r.at[j].lat/2, r.at[i].lon/2 + r.at[j].lon/2}
		if r.inside(at.lat, at.lon) {
			r.add(o.businessTags, at)
		}
	}
	r.outlines = nil
}

func (r *businessReader) add(b businessTags, at spot) {
	kind, ok := r.kindOf[b.kind]
	if !ok {
		kind = uint32(len(r.out.kinds))
		r.kindOf[b.kind], r.out.kinds = kind, append(r.out.kinds, b.kind)
	}
	r.out.all = append(r.out.all, business{
		kind: kind, name: r.text(b.name), other: r.text(b.other),
		street: r.text(b.street), town: r.text(b.town), number: b.number, lat: at.lat, lon: at.lon,
		hours: r.text(b.hours),
	})
}

func (r *businessReader) text(s string) uint32 {
	i, ok := r.textOf[s]
	if !ok {
		i = uint32(len(r.out.texts))
		r.textOf[s], r.out.texts = i, append(r.out.texts, s)
	}
	return i
}

// ---- the file ----------------------------------------------------------------

// Pack writes the businesses of an area. lib/placement/business_book.dart reads it.
// Numbers are variable-length, those marked ± zigzag, and text has its length
// in front:
//
//	"HFBU", version 1
//	names: count, then the texts
//	streets and towns: count, then the texts
//	kinds: count, then for each its text, how many of it there are, and how many
//	       bytes they take further on
//	and for each kind, in that order, its businesses:
//	  name, other name, street, town: which of the texts, from 1; 0 is none
//	  house number: a text
//	  ±latitude, ±longitude: the difference from the one before it of the same
//	  kind, in hundred-thousandths of a degree
//
// Opening hours came later, and stand where a reader that doesn't know of them
// never looks:
//
//	hours: count, then the texts
//	for each business, in the order above: which of them, from 1; 0 is none
//	how many bytes that is, in four bytes, the lowest first, and "HFOH"
//
// A search goes through the names and the kinds first, and most of the time
// that is all it has to read.
func (b *Businesses) Pack(area Box) []byte {
	return b.pack(func(lat, lon int32) bool { return area.holds(lat, lon) })
}

// Divide is Pack for squares, all in one go.
func (b *Businesses) Divide(squares []Square) map[Square][]byte {
	out := make(map[Square][]byte, len(squares))
	for _, s := range squares {
		out[s] = b.pack(func(lat, lon int32) bool { return SquareAt(degrees(lat), degrees(lon)) == s })
	}
	return out
}

func (b *Businesses) pack(inside func(lat, lon int32) bool) []byte {
	groups := map[uint32][]business{}
	for _, one := range b.all {
		if inside(one.lat, one.lon) {
			groups[one.kind] = append(groups[one.kind], one)
		}
	}
	kinds := make([]uint32, 0, len(groups))
	for kind := range groups {
		kinds = append(kinds, kind)
	}
	slices.SortFunc(kinds, func(x, y uint32) int { return cmp.Compare(b.kinds[x], b.kinds[y]) })

	// The texts are counted in the order they come up, so that those of
	// neighbours have low numbers and take one byte or two.
	numbered := func() (func(uint32) uint64, *[]string) {
		seen, texts := map[uint32]uint64{0: 0}, []string{}
		return func(i uint32) uint64 {
			n, ok := seen[i]
			if !ok {
				texts = append(texts, b.texts[i])
				n = uint64(len(texts))
				seen[i] = n
			}
			return n
		}, &texts
	}
	name, names := numbered()
	where, wheres := numbered()
	open, hours := numbered()

	index, body, times := writer{}, writer{}, writer{}
	index.uint(uint64(len(kinds)))
	for _, kind := range kinds {
		start, last := len(body), place5{}
		group := b.apart(groups[kind])
		for _, one := range group {
			body.uint(name(one.name))
			body.uint(name(one.other))
			body.uint(where(one.street))
			body.uint(where(one.town))
			body.text(one.number)
			body.place(spot{one.lat, one.lon}, &last)
			times.uint(open(one.hours))
		}
		index.text(b.kinds[kind])
		index.uint(uint64(len(group)))
		index.uint(uint64(len(body) - start))
	}
	head := writer("HFBU\x01")
	for _, texts := range []*[]string{names, wheres} {
		head.uint(uint64(len(*texts)))
		for _, t := range *texts {
			head.text(t)
		}
	}
	tail := writer{}
	tail.uint(uint64(len(*hours)))
	for _, t := range *hours {
		tail.text(t)
	}
	tail = append(tail, times...)
	tail = binary.LittleEndian.AppendUint32(tail, uint32(len(tail)))
	return slices.Concat(head, index, body, tail, []byte("HFOH"))
}

// apart sorts businesses of one kind so that neighbours follow each other, and
// leaves out those that are there twice: as a building and as the shop in it,
// or on a border that two files have.
func (b *Businesses) apart(group []business) []business {
	const row = 100_000 // about a kilometre, in ten-millionths of a degree
	slices.SortFunc(group, func(x, y business) int {
		return cmp.Or(cmp.Compare(x.lat/row, y.lat/row), cmp.Compare(x.lon, y.lon), cmp.Compare(x.lat, y.lat),
			cmp.Compare(b.texts[x.name], b.texts[y.name]), cmp.Compare(x.number, y.number))
	})
	type key struct {
		name uint32
		y, x int32
	}
	seen := map[key][]int{}
	var out []business
	for _, one := range group {
		again := -1
		for y := one.lat/row - 1; y <= one.lat/row+1 && again < 0; y++ {
			for x := one.lon/row - 1; x <= one.lon/row+1 && again < 0; x++ {
				for _, i := range seen[key{one.name, y, x}] {
					if metres(degrees(one.lat), degrees(one.lon), degrees(out[i].lat), degrees(out[i].lon)) < 60 {
						again = i
						break
					}
				}
			}
		}
		if again >= 0 {
			// Of the two, what only one of them says.
			if out[again].number == "" && one.number != "" {
				out[again].number, out[again].street, out[again].town = one.number, one.street, one.town
			}
			if out[again].hours == 0 {
				out[again].hours = one.hours
			}
			continue
		}
		k := key{one.name, one.lat / row, one.lon / row}
		seen[k] = append(seen[k], len(out))
		out = append(out, one)
	}
	return out
}
