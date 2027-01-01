package osm

import (
	"bytes"
	"cmp"
	"encoding/json"
	"math"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Which places matter in an emergency, and what is kept of them. The same rules
// as in tool/import_pois.py, whose format lib/pois/poi_index.dart reads.

// PlacesFormat is the version of the places list this package writes. It goes
// up together with FORMAT in tool/import_pois.py.
const PlacesFormat = 3

const (
	attribution = "© OpenStreetMap contributors, ODbL 1.0"
	airport     = "airport"
)

// placeRules sort places into categories. The first that fits counts.
var placeRules = []struct {
	category, key string
	values        map[string]bool
}{
	{"bigbox", "shop", setOf("department_store", "wholesale", "general", "variety_store")},
	{"grocery", "shop", setOf("supermarket", "convenience", "greengrocer", "farm")},
	{"hardware", "shop", setOf("hardware", "doityourself", "trade", "agrarian")},
	{"outdoor", "shop", setOf("outdoor", "sports", "hunting", "fishing")},
	{"medical", "amenity", setOf("pharmacy", "hospital", "clinic", "doctors", "veterinary")},
	{"medical", "shop", setOf("chemist", "medical_supply")},
	{"water", "amenity", setOf("drinking_water", "water_point")},
	{"water", "natural", setOf("spring")},
	{"water", "man_made", setOf("water_well")},
	{"fuel", "amenity", setOf("fuel")},
	{"fuel", "shop", setOf("gas")}, // propane and other bottled gas
	{"shelter", "amenity", setOf("shelter", "community_centre", "fire_station", "police")},
	{"shelter", "emergency", setOf("assembly_point")},
	{"shelter", "social_facility", setOf("shelter")},
	// Where airlifts, medical flights and supply drops land when the roads
	// are cut.
	{airport, "aeroway", setOf("aerodrome")},
	// A bed for the night, when home is out of reach.
	{"lodging", "tourism", lodgings},
}

var lodgings = setOf("hotel", "motel", "hostel", "guest_house")

// bigBoxBrands stock food, water and tools under one roof, however they are
// tagged.
var bigBoxBrands = []string{
	"walmart", "costco", "canadian tire", "real canadian superstore",
	"giant tiger", "target", "meijer", "sam's club", "fred meyer",
}

// keptTags is what the app shows of a place.
var keptTags = []string{
	"amenity", "brand", "opening_hours", "phone", "addr:street", "addr:housenumber",
	"addr:city", "website", "generator:source", "drinking_water", "tourism",
}

// Parking that isn't for everyone, and the kinds that are only a few spaces
// along a street or behind a house.
var (
	closedParking = setOf("private", "no", "permit", "residents", "employees", "delivery", "official", "military")
	smallParking  = setOf("street_side", "lane", "on_kerb", "half_on_kerb", "shoulder", "garage_boxes", "carports", "sheds")
)

// What is known of a parking lot, added up. lib/pois/parking.dart reads them.
const (
	parkingFree = 1 << iota
	parkingPaid
	parkingCustomers
	parkingGarage
	parkingUnderground
)

// role is what an element is to the places list.
type role uint8

const (
	noRole role = iota
	placeRole
	parkingRole
	terminalRole
)

// roleOf tells whether an element belongs in the list, from as few tags as
// possible: nearly all don't.
func roleOf(tag tagReader) role {
	if tag("amenity") == "parking" {
		// Even the one named after the supermarket is only parking.
		if closedParking[tag("access")] || smallParking[tag("parking")] {
			return noRole
		}
		return parkingRole
	}
	for _, rule := range placeRules {
		if rule.values[tag(rule.key)] {
			return placeRole
		}
	}
	if tag("aeroway") == "terminal" {
		return terminalRole
	}
	return noRole
}

func categoryOf(tags Tags) string {
	brand := tags["brand"]
	if brand == "" {
		brand = tags["name"]
	}
	brand = strings.ToLower(brand)
	for _, b := range bigBoxBrands {
		if strings.Contains(brand, b) {
			return "bigbox"
		}
	}
	for _, rule := range placeRules {
		if rule.values[tags[rule.key]] {
			return rule.category
		}
	}
	return ""
}

// element is something found for the places list, with the middle of it.
type element struct {
	kind     byte // 'n', 'w' or 'r'
	id       int64
	role     role
	tags     Tags
	lat, lon float64
}

// place is one entry of the list.
type place struct {
	ID   string      `json:"id"`
	Cat  string      `json:"cat"`
	Name string      `json:"name"`
	Lat  float64     `json:"lat"`
	Lon  float64     `json:"lon"`
	Tags Tags        `json:"tags,omitempty"`
	Door *[2]float64 `json:"door,omitempty"`

	doorMetres float64
}

func rounded(v float64, digits int) float64 {
	out, _ := strconv.ParseFloat(strconv.FormatFloat(v, 'f', digits, 64), 64)
	return out
}

func placeOf(e element) (place, bool) {
	p := place{Cat: categoryOf(e.tags), Lat: rounded(e.lat, 6), Lon: rounded(e.lon, 6)}
	if p.Cat == "" {
		return p, false
	}
	p.ID = string(e.kind) + strconv.FormatInt(e.id, 10)
	if p.Name = e.tags["name"]; p.Name == "" {
		p.Name = e.tags["brand"]
	}
	for _, key := range keptTags {
		if value, ok := e.tags[key]; ok {
			if p.Tags == nil {
				p.Tags = Tags{}
			}
			p.Tags[key] = value
		}
	}
	tag := func(key string) string { return e.tags[key] }
	if english := englishName(tag, p.Name); english != "" {
		if p.Tags == nil {
			p.Tags = Tags{}
		}
		p.Tags["name:en"] = english
	}
	return p, true
}

// lot is a place to park: [lat, lon, flags, spaces, name, price], with what is
// blank at the end left out. There are more of them than of all other places together,
// so they are kept as short as they get.
type lot struct {
	lat, lon float64
	flags    int
	spaces   int
	name     string
	// price is what somebody wrote, in any form: "4 CAD/hour", "昼 200円/30分".
	price string
}

func (l lot) MarshalJSON() ([]byte, error) {
	row := []any{l.lat, l.lon, l.flags, l.spaces, l.name, l.price}
	switch {
	case l.price != "":
	case l.name != "":
		row = row[:5]
	case l.spaces != 0:
		row = row[:4]
	case l.flags != 0:
		row = row[:3]
	default:
		row = row[:2]
	}
	return plainJSON(row)
}

func lotOf(e element) lot {
	l := lot{lat: rounded(e.lat, 5), lon: rounded(e.lon, 5), name: e.tags["name"]}
	switch e.tags["fee"] {
	case "":
	case "no":
		l.flags |= parkingFree
	default: // "yes", or the hours in which it costs something
		l.flags |= parkingPaid
	}
	if e.tags["access"] == "customers" {
		l.flags |= parkingCustomers
	}
	switch e.tags["parking"] {
	case "multi-storey":
		l.flags |= parkingGarage
	case "underground":
		l.flags |= parkingUnderground
	}
	if n, err := strconv.ParseUint(e.tags["capacity"], 10, 31); err == nil {
		l.spaces = int(n)
	}
	if e.tags["fee"] != "no" {
		if l.price = priceOf(e.tags["charge"]); l.price != "" {
			l.flags |= parkingPaid
		}
	}
	return l
}

// maxPrice is about three lines on a phone. What is longer is a table of rates.
const maxPrice = 120

// priceOf is a charge as it can be shown: not a link to where it is told, and
// not "0".
func priceOf(charge string) string {
	charge = strings.Join(strings.Fields(charge), " ")
	if utf8.RuneCountInString(charge) > maxPrice || strings.Contains(charge, "://") || !strings.ContainsAny(charge, "123456789１２３４５６７８９") {
		return ""
	}
	return charge
}

// maxDoorMetres is the furthest a terminal may be from the middle of its
// airport. The largest airports are about 10 km across.
const maxDoorMetres = 5000

// addDoors gives each airport with a passenger terminal a way in: its own
// point is on the runways. A terminal belongs to the nearest airport, and of
// several the one nearest the middle counts.
func addDoors(places []place, elements []element) {
	var airports []*place
	for i := range places {
		if places[i].Cat == airport {
			airports = append(airports, &places[i])
		}
	}
	for _, e := range elements {
		if e.role != terminalRole {
			continue
		}
		var nearest *place
		away := math.Inf(1)
		for _, a := range airports {
			across := (a.Lon - e.lon) * math.Cos(e.lat*math.Pi/180)
			if m := 111_320 * math.Hypot(a.Lat-e.lat, across); m < away {
				nearest, away = a, m
			}
		}
		if away < maxDoorMetres && (nearest.Door == nil || away < nearest.doorMetres) {
			nearest.Door, nearest.doorMetres = &[2]float64{rounded(e.lat, 6), rounded(e.lon, 6)}, away
		}
	}
}

// PlacesPack is one places list.
type PlacesPack struct {
	Format      int     `json:"format"`
	Region      string  `json:"region"`
	Generated   string  `json:"generated"`
	Attribution string  `json:"attribution"`
	Pois        []place `json:"pois"`
	Parking     []lot   `json:"parking"`
}

// Places is what was found for the places lists, before it is divided.
type Places []element

// Divide sorts the places into lists: each into the one that listOf names, or
// into none for "". Every name in lists gets one, also when it stays empty.
func (found Places) Divide(lists []string, generated string, listOf func(lat, lon float64) string) map[string]*PlacesPack {
	packs := make(map[string]*PlacesPack, len(lists))
	for _, name := range lists {
		packs[name] = &PlacesPack{
			Format: PlacesFormat, Region: name, Generated: generated, Attribution: attribution,
			Pois: []place{}, Parking: []lot{},
		}
	}
	var places []place
	for _, e := range found {
		switch e.role {
		case placeRole:
			if p, ok := placeOf(e); ok {
				places = append(places, p)
			}
		case parkingRole:
			if pack := packs[listOf(e.lat, e.lon)]; pack != nil {
				pack.Parking = append(pack.Parking, lotOf(e))
			}
		}
	}
	// Before dividing, for the terminal just across an edge.
	addDoors(places, found)
	for _, p := range places {
		if pack := packs[listOf(p.Lat, p.Lon)]; pack != nil {
			pack.Pois = append(pack.Pois, p)
		}
	}
	for _, pack := range packs {
		slices.SortFunc(pack.Pois, func(a, b place) int {
			return cmp.Or(cmp.Compare(a.Cat, b.Cat), cmp.Compare(a.Name, b.Name), cmp.Compare(a.ID, b.ID))
		})
		slices.SortFunc(pack.Parking, func(a, b lot) int {
			return cmp.Or(cmp.Compare(a.lat, b.lat), cmp.Compare(a.lon, b.lon), cmp.Compare(a.flags, b.flags),
				cmp.Compare(a.spaces, b.spaces), cmp.Compare(a.name, b.name), cmp.Compare(a.price, b.price))
		})
	}
	return packs
}

// Encode writes the list as the app reads it.
func (p *PlacesPack) Encode() ([]byte, error) { return plainJSON(p) }

// plainJSON leaves <, > and & as they are; Go would escape them for web pages.
func plainJSON(v any) ([]byte, error) {
	var out bytes.Buffer
	encoder := json.NewEncoder(&out)
	encoder.SetEscapeHTML(false)
	err := encoder.Encode(v)
	return bytes.TrimSuffix(out.Bytes(), []byte("\n")), err
}
