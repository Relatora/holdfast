package main

// Severe weather on the picture of the world, from the two countries whose
// weather services give every alert to anybody, free and at once: the United
// States and Canada. On a bad day there are five hundred. Kinds of weather
// near each other become one mark. The other countries are in
// world_warnings.go.
//
// These say where in the world the weather is bad. The alerts for the place
// a person is at, in full, are the app's own business (weather_service.dart).

import (
	"cmp"
	"context"
	"fmt"
	"math"
	"net/http"
	"slices"
	"strings"
	"time"
)

const (
	nwsAlertsURL    = "https://api.weather.gov/alerts/active?status=actual&severity=Extreme,Severe"
	nwsZonesURL     = "https://api.weather.gov/zones/"
	canadaAlertsURL = "https://api.weather.gc.ca/collections/weather-alerts/items?f=json&lang=en&limit=500"

	alertsSource = "U.S. National Weather Service, and Environment and Climate Change Canada"

	// How close, in degrees, alerts of a kind are to be one mark.
	alertsNear = 6.0
)

// weatherFamilies are the kinds of weather there are marks for, by a word in
// the name of the alert. The first that fits is it. What fits none is left
// out: crops, fog, ice on ships, and everything these services pass on for
// others, such as a missing child or a failed telephone exchange.
var weatherFamilies = []struct{ word, family string }{
	{"freez", ""}, // frost for crops, and spray at sea: but see "freezing rain"
	{"tornado", "tornado"},
	{"extreme wind", "tornado"},
	{"force wind", "wind"}, // "hurricane force wind", which is no hurricane
	{"surge", "flood"},
	{"hurricane", "hurricane"},
	{"typhoon", "hurricane"},
	{"tropical", "hurricane"},
	{"thunderstorm", "thunder"},
	{"flood", "flood"},
	{"rain", "rain"},
	{"blizzard", "snow"},
	{"snow", "snow"},
	{"winter storm", "snow"},
	{"ice storm", "snow"},
	{"avalanche", "snow"},
	{"cold", "cold"},
	{"heat", "heat"},
	{"red flag", "fire"},
	{"wind", "wind"},
	{"dust storm", "wind"},
	{"storm warning", "wind"}, // at sea
	{"storm watch", "wind"},
}

func weatherFamily(name string) string {
	name = strings.ToLower(name)
	if strings.Contains(name, "freezing rain") {
		return "snow"
	}
	for _, f := range weatherFamilies {
		if strings.Contains(name, f.word) {
			return f.family
		}
	}
	return ""
}

// weatherAlert is one official alert, as far as a mark needs it.
type weatherAlert struct {
	key      string // the same through all its updates
	name     string
	family   string
	level    int
	lat, lon float64
	regions  []string // states and provinces
	from     time.Time
	until    time.Time

	// For the countries that come through the World Meteorological
	// Organization: which one, as each has marks of its own, and whose word it
	// is.
	country, source, url string
}

type weatherSource struct {
	client             *http.Client
	nws, zones, canada string
	// Where zones are, by their addresses. They hardly ever change.
	places map[string][2]float64
	// When each alert was first seen: every update has a later time.
	since map[string]time.Time
}

func newWeatherSource(client *http.Client) *weatherSource {
	return &weatherSource{client: client, nws: nwsAlertsURL, zones: nwsZonesURL, canada: canadaAlertsURL,
		places: map[string][2]float64{}, since: map[string]time.Time{}}
}

func (s *weatherSource) read(ctx context.Context, now time.Time) ([]WorldEvent, error) {
	american, err := s.american(ctx, now)
	if err != nil {
		return nil, fmt.Errorf("weather.gov: %w", err)
	}
	canadian, err := s.canadian(ctx, now)
	if err != nil {
		return nil, fmt.Errorf("weather.gc.ca: %w", err)
	}
	alerts := append(american, canadian...)
	since := map[string]time.Time{}
	for i, a := range alerts {
		if first, ok := s.since[a.key]; ok && first.Before(a.from) {
			alerts[i].from = first
		}
		since[a.key] = alerts[i].from
	}
	s.since = since
	return weatherEvents(alerts, now), nil
}

// ---- The United States -----------------------------------------------------------

func (s *weatherSource) american(ctx context.Context, now time.Time) ([]weatherAlert, error) {
	var feed struct {
		Features *[]struct {
			Geometry   any `json:"geometry"`
			Properties struct {
				ID       string     `json:"id"`
				Event    string     `json:"event"`
				Severity string     `json:"severity"`
				Urgency  string     `json:"urgency"`
				Type     string     `json:"messageType"`
				Sent     time.Time  `json:"sent"`
				Expires  time.Time  `json:"expires"`
				Ends     *time.Time `json:"ends"`
				Zones    []string   `json:"affectedZones"`
				Geocode  struct {
					UGC []string `json:"UGC"`
				} `json:"geocode"`
				Parameters struct {
					VTEC []string `json:"VTEC"`
				} `json:"parameters"`
			} `json:"properties"`
		} `json:"features"`
	}
	if err := fetchFeed(ctx, s.client, s.nws, &feed); err != nil {
		return nil, err
	}
	if feed.Features == nil {
		return nil, fmt.Errorf("no list in it")
	}
	var alerts []weatherAlert
	for _, f := range *feed.Features {
		p := f.Properties
		family := weatherFamily(p.Event)
		until := p.Expires
		if p.Ends != nil {
			until = *p.Ends
		}
		if family == "" || p.Type == "Cancel" || until.Before(now) {
			continue
		}
		a := weatherAlert{key: "nws:" + p.ID, name: sentence(p.Event), family: family, from: p.Sent.UTC(), until: until.UTC()}
		// "/O.EXT.KPHI.FL.W.0013.…/": the office, the kind and the number stay
		// the same through every update; the message's own id doesn't.
		if len(p.Parameters.VTEC) > 0 {
			if code := strings.Split(p.Parameters.VTEC[0], "."); len(code) > 5 {
				a.key = "nws:" + strings.Join(code[2:6], ".")
				// One warning in several messages, each for a part of it.
				if len(p.Geocode.UGC) > 0 {
					a.key += ":" + p.Geocode.UGC[0]
				}
			}
		}
		a.level = americanLevel(p.Event, family, p.Severity, p.Urgency)
		for _, ugc := range p.Geocode.UGC {
			if len(ugc) >= 2 {
				if name := regionName(ugc[:2]); !slices.Contains(a.regions, name) {
					a.regions = append(a.regions, name)
				}
			}
		}
		at, ok := middleOf(f.Geometry)
		if !ok {
			var err error
			if at, err = s.zone(ctx, p.Zones); err != nil {
				return nil, fmt.Errorf("where %s is: %w", p.ID, err)
			}
		}
		a.lat, a.lon = at[0], at[1]
		alerts = append(alerts, a)
	}
	return alerts, nil
}

func americanLevel(event, family, severity, urgency string) int {
	switch {
	case strings.HasSuffix(event, "Watch"):
		return 1
	case family == "tornado" || family == "hurricane" && event != "Tropical Storm Warning":
		return 3
	case severity == "Extreme" && urgency == "Immediate":
		return 3
	case event == "Flood Warning" || event == "Coastal Flood Warning" || event == "Lakeshore Flood Warning":
		return 1 // a river over its banks, most of the winter
	}
	return 2
}

// zone is about where the area named by zones is. Many alerts have no outline
// and only the names of their zones, sometimes twenty of them; the one in the
// middle of the list is near enough for a mark on a globe, and any other is
// better than none.
func (s *weatherSource) zone(ctx context.Context, zones []string) ([2]float64, error) {
	err := fmt.Errorf("no zones")
	middle := len(zones) / 2
	for i := range min(len(zones), 3) {
		var at [2]float64
		if at, err = s.zoneAt(ctx, zones[(middle+i)%len(zones)]); err == nil {
			return at, nil
		}
	}
	return [2]float64{}, err
}

// zoneAt looks up one zone at the address the alert gives for it. There are
// several sorts: a tornado watch is for counties, a red flag warning for fire
// zones, and each sort has its own addresses.
func (s *weatherSource) zoneAt(ctx context.Context, url string) ([2]float64, error) {
	if at, ok := s.places[url]; ok {
		return at, nil
	}
	path, ok := strings.CutPrefix(url, nwsZonesURL)
	if !ok {
		return [2]float64{}, fmt.Errorf("%q is not a zone", url)
	}
	var zone struct {
		Geometry any `json:"geometry"`
	}
	if err := fetchFeed(ctx, s.client, s.zones+path, &zone); err != nil {
		return [2]float64{}, fmt.Errorf("zone %s: %w", path, err)
	}
	at, ok := middleOf(zone.Geometry)
	if !ok {
		return at, fmt.Errorf("zone %s has no outline", path)
	}
	s.places[url] = at
	return at, nil
}

// ---- Canada ----------------------------------------------------------------------

func (s *weatherSource) canadian(ctx context.Context, now time.Time) ([]weatherAlert, error) {
	var alerts []weatherAlert
	for start, all := 0, 1; start < all; {
		var feed struct {
			Matched  int `json:"numberMatched"`
			Features *[]struct {
				Geometry   any `json:"geometry"`
				Properties struct {
					Code     string     `json:"alert_code"`
					Type     string     `json:"alert_type"`
					Name     string     `json:"alert_name_en"`
					Colour   string     `json:"risk_colour_en"`
					Status   string     `json:"status_en"`
					Place    string     `json:"feature_id"`
					Province string     `json:"province"`
					Sent     time.Time  `json:"publication_datetime"`
					Expires  time.Time  `json:"expiration_datetime"`
					Ends     *time.Time `json:"event_end_datetime"`
				} `json:"properties"`
			} `json:"features"`
		}
		if err := fetchFeed(ctx, s.client, fmt.Sprintf("%s&offset=%d", s.canada, start), &feed); err != nil {
			return nil, err
		}
		if feed.Features == nil {
			return nil, fmt.Errorf("no list in it")
		}
		if len(*feed.Features) == 0 && feed.Matched > start {
			return nil, fmt.Errorf("%d of %d missing", feed.Matched-start, feed.Matched)
		}
		start, all = start+len(*feed.Features), feed.Matched
		for _, f := range *feed.Features {
			p := f.Properties
			family := weatherFamily(p.Name)
			until := p.Expires
			if p.Ends != nil && p.Ends.After(until) {
				until = *p.Ends
			}
			if family == "" || p.Status == "ended" || p.Type != "warning" && p.Type != "watch" || until.Before(now) {
				continue
			}
			at, ok := middleOf(f.Geometry)
			if !ok {
				return nil, fmt.Errorf("%s has no outline", p.Place)
			}
			// Yellow is the everyday warning there: most of them, all winter.
			level := map[string]int{"orange": 2, "red": 3}[p.Colour]
			if family == "tornado" && p.Type == "warning" {
				level = 3
			}
			alerts = append(alerts, weatherAlert{
				key: "canada:" + p.Code + ":" + p.Place, name: sentence(p.Name), family: family, level: max(1, level),
				lat: at[0], lon: at[1], regions: []string{regionName(p.Province)}, from: p.Sent.UTC(), until: until.UTC(),
			})
		}
	}
	return alerts, nil
}

// ---- Together ----------------------------------------------------------------------

// weatherEvents makes one mark of all alerts about a kind of weather that are
// near each other, the largest crowds first.
func weatherEvents(alerts []weatherAlert, now time.Time) []WorldEvent {
	slices.SortFunc(alerts, func(a, b weatherAlert) int { return strings.Compare(a.key, b.key) })
	near := func(a, b weatherAlert) bool {
		return a.family == b.family && a.country == b.country && math.Abs(a.lat-b.lat) < alertsNear && math.Abs(math.Remainder(a.lon-b.lon, 360)) < alertsNear
	}
	var events []WorldEvent
	for len(alerts) > 0 {
		var best []weatherAlert
		for _, a := range alerts {
			var here []weatherAlert
			for _, b := range alerts {
				if near(a, b) {
					here = append(here, b)
				}
			}
			if len(here) > len(best) {
				best = here
			}
		}
		taken := map[string]bool{}
		for _, a := range best {
			taken[a.key] = true
		}
		alerts = slices.DeleteFunc(alerts, func(a weatherAlert) bool { return taken[a.key] })
		events = append(events, weatherEvent(best, now))
	}
	return events
}

func weatherEvent(group []weatherAlert, now time.Time) WorldEvent {
	kind := "weather"
	if group[0].family == "flood" {
		kind = "flood"
	}
	e := WorldEvent{ID: "alerts:" + group[0].family + ":" + group[0].key, Kind: kind, From: group[0].from, At: now.UTC(), Source: alertsSource}
	names, regions := map[string]int{}, map[string]int{}
	var until time.Time
	var gravest weatherAlert
	for _, a := range group {
		e.Lat += a.lat / float64(len(group))
		e.Lon += math.Remainder(a.lon-group[0].lon, 360) / float64(len(group))
		if a.from.Before(e.From) {
			e.From = a.from
		}
		if a.until.After(until) {
			until = a.until
		}
		if a.level > e.Level {
			e.Level, gravest = a.level, a
			clear(names) // the mark speaks of the gravest
		}
		if a.level == e.Level {
			names[a.name]++
		}
		for _, r := range a.regions {
			regions[r]++
		}
	}
	e.Lon = math.Remainder(e.Lon+group[0].lon, 360)
	e.URL = "https://www.weather.gov/alerts"
	if strings.HasPrefix(gravest.key, "canada:") {
		e.URL = "https://weather.gc.ca/mainmenu/alert_menu_e.html"
	}
	if gravest.source != "" {
		e.URL, e.Source = gravest.url, gravest.source
	}
	e.Name = strings.Join(mostFirst(regions), ", ")
	e.Facts = map[string]any{"what": mostFirst(names)[0], "alerts": len(group), "until": until}
	return e
}

// mostFirst are the keys of counts, from the highest.
func mostFirst(counts map[string]int) []string {
	keys := make([]string, 0, len(counts))
	for k := range counts {
		keys = append(keys, k)
	}
	slices.SortFunc(keys, func(a, b string) int { return cmp.Or(counts[b]-counts[a], strings.Compare(a, b)) })
	return keys
}

// middleOf is the mean of every corner of a GeoJSON shape of any kind.
// Longitudes are counted from the first, for zones across the date line.
func middleOf(shape any) ([2]float64, bool) {
	var lat, lon, first float64
	n := 0
	var walk func(v any)
	walk = func(v any) {
		switch v := v.(type) {
		case map[string]any:
			walk(v["coordinates"])
			walk(v["geometries"])
		case []any:
			if len(v) >= 2 {
				x, isX := v[0].(float64)
				y, isY := v[1].(float64)
				if isX && isY {
					if n == 0 {
						first = x
					}
					lat, lon, n = lat+y, lon+math.Remainder(x-first, 360), n+1
					return
				}
			}
			for _, part := range v {
				walk(part)
			}
		}
	}
	walk(shape)
	if n == 0 {
		return [2]float64{}, false
	}
	return [2]float64{lat / float64(n), math.Remainder(lon/float64(n)+first, 360)}, true
}

// sentence writes "High Wind Warning" and "wind warning" alike.
func sentence(name string) string {
	name = strings.ToLower(name)
	return strings.ToUpper(name[:min(1, len(name))]) + name[min(1, len(name)):]
}

func regionName(code string) string {
	if name, ok := regionNames[code]; ok {
		return name
	}
	return "Coastal waters"
}

// regionNames are the states and provinces, and the waters that have a code
// of their own in the American alerts.
var regionNames = map[string]string{
	"AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California", "CO": "Colorado",
	"CT": "Connecticut", "DE": "Delaware", "DC": "Washington DC", "FL": "Florida", "GA": "Georgia", "HI": "Hawaii",
	"ID": "Idaho", "IL": "Illinois", "IN": "Indiana", "IA": "Iowa", "KS": "Kansas", "KY": "Kentucky",
	"LA": "Louisiana", "ME": "Maine", "MD": "Maryland", "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota",
	"MS": "Mississippi", "MO": "Missouri", "MT": "Montana", "NE": "Nebraska", "NV": "Nevada", "NH": "New Hampshire",
	"NJ": "New Jersey", "NM": "New Mexico", "NY": "New York", "NC": "North Carolina", "ND": "North Dakota",
	"OH": "Ohio", "OK": "Oklahoma", "OR": "Oregon", "PA": "Pennsylvania", "RI": "Rhode Island",
	"SC": "South Carolina", "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont",
	"VA": "Virginia", "WA": "Washington", "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming",
	"PR": "Puerto Rico", "VI": "U.S. Virgin Islands", "GU": "Guam", "AS": "American Samoa", "MP": "Northern Mariana Islands",
	"AB": "Alberta", "BC": "British Columbia", "MB": "Manitoba", "NB": "New Brunswick", "NL": "Newfoundland and Labrador",
	"NS": "Nova Scotia", "NT": "Northwest Territories", "NU": "Nunavut", "ON": "Ontario", "PE": "Prince Edward Island",
	"QC": "Quebec", "SK": "Saskatchewan", "YT": "Yukon",
	"LC": "Great Lakes", "LE": "Great Lakes", "LH": "Great Lakes", "LM": "Great Lakes", "LO": "Great Lakes",
	"LS": "Great Lakes", "AN": "Atlantic coast", "AM": "Atlantic coast", "GM": "Gulf coast",
	"PZ": "Pacific coast", "PK": "Alaskan waters", "PH": "Hawaiian waters",
}
