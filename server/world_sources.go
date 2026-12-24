package main

// Where the picture of the world comes from. Each reader answers with
// everything its source knows about the past week, or with an error: never
// with part of it, because what is missing would vanish from the globe.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

// ---- Earthquakes -------------------------------------------------------------

func worldQuakes(client *http.Client, url string) func(context.Context, time.Time) ([]WorldEvent, error) {
	return func(ctx context.Context, now time.Time) ([]WorldEvent, error) {
		var feed struct {
			Features []quakeFeature `json:"features"`
		}
		if err := fetchFeed(ctx, client, url, &feed); err != nil {
			return nil, err
		}
		var events []WorldEvent
		for _, q := range feed.Features {
			if !q.usable() {
				continue
			}
			p, c := q.Properties, q.Geometry.Coordinates
			facts := map[string]any{"magnitude": *p.Mag}
			if len(c) > 2 && c[2] != nil {
				facts["depthKm"] = *c[2]
			}
			level := 1
			switch {
			case *p.Mag >= 7:
				level = 3
			case *p.Mag >= 5.8:
				level = 2
			}
			// USGS's own estimate of the harm: a modest one under a city can
			// matter more than a great one at sea.
			if p.Alert != nil {
				facts["alert"] = *p.Alert
				level = max(level, map[string]int{"yellow": 2, "orange": 3, "red": 3}[*p.Alert])
			}
			name := "Unknown place"
			if p.Place != nil && *p.Place != "" {
				name = *p.Place
			}
			events = append(events, WorldEvent{
				ID: usgsPrefix + q.ID, Kind: "quake", Name: name, Lat: *c[1], Lon: *c[0], Level: level,
				From: q.at().UTC(), At: time.UnixMilli(p.Updated).UTC(), Facts: facts, URL: p.URL,
			})
		}
		// The world never goes a week without one.
		if len(events) == 0 {
			return nil, errors.New("empty feed")
		}
		return events, nil
	}
}

// ---- Storms, floods, droughts and fires --------------------------------------

const (
	gdacsURL = "https://www.gdacs.org/gdacsapi/api/events/geteventlist/SEARCH"

	gdacsPage = 100 // the most it gives at once
	// Far more pages than it has ever had, so a fault there can't keep us
	// asking for ever.
	gdacsMaxPages = 30
)

// gdacsKinds are the kinds taken from GDACS, and how long each goes on after
// the last word on it. It repeats earthquakes too, and has few of the
// eruptions: those come from closer to the source.
var gdacsKinds = map[string]struct {
	kind  string
	lasts time.Duration
}{
	"TC": {"storm", 36 * time.Hour},
	"FL": {"flood", 72 * time.Hour},
	"WF": {"fire", 48 * time.Hour},
	"DR": {"drought", 20 * 24 * time.Hour}, // looked at every ten days
}

type gdacsFeature struct {
	Geometry struct {
		Coordinates []float64 `json:"coordinates"`
	} `json:"geometry"`
	Properties struct {
		Type     string `json:"eventtype"`
		ID       int64  `json:"eventid"`
		Name     string `json:"name"`
		Alert    string `json:"alertlevel"`
		Current  string `json:"iscurrent"` // "true" or "false", as text
		Country  string `json:"country"`
		From     string `json:"fromdate"`
		To       string `json:"todate"`
		Severity struct {
			Amount float64 `json:"severity"`
		} `json:"severitydata"`
		URL struct {
			Report string `json:"report"`
		} `json:"url"`
	} `json:"properties"`
}

// gdacsEvents reads everything still going on in each of the last days.
//
// One question for the whole week isn't enough: the answer comes in pages of
// a hundred, and the order changes between pages, so some events are given
// twice and others not at all. Every day asked for on its own is another
// chance to see them, and together the days have them all.
func gdacsEvents(client *http.Client, base string) func(context.Context, time.Time) ([]WorldEvent, error) {
	return func(ctx context.Context, now time.Time) ([]WorldEvent, error) {
		found := map[int64]gdacsFeature{}
		today := now.UTC().Truncate(24 * time.Hour)
		for back := 0; back <= int(worldSpan.Hours()/24); back++ {
			day := today.AddDate(0, 0, -back)
			for page := 1; ; page++ {
				if page > gdacsMaxPages {
					return nil, errors.New("gdacs: pages without end")
				}
				features, err := gdacsFetch(ctx, client, base, day, page)
				if err != nil {
					return nil, fmt.Errorf("gdacs %s, page %d: %w", day.Format(time.DateOnly), page, err)
				}
				for _, f := range features {
					if old, seen := found[f.Properties.ID]; !seen || f.Properties.To > old.Properties.To {
						found[f.Properties.ID] = f
					}
				}
				if len(features) < gdacsPage {
					break
				}
			}
		}
		// Somewhere there is always a drought.
		if len(found) == 0 {
			return nil, errors.New("gdacs: empty list")
		}
		var events []WorldEvent
		for _, f := range found {
			if e, ok := f.event(now); ok {
				events = append(events, e)
			}
		}
		return events, nil
	}
}

func gdacsFetch(ctx context.Context, client *http.Client, base string, day time.Time, page int) ([]gdacsFeature, error) {
	query := url.Values{
		"alertlevel": {"green;orange;red"},
		"eventlist":  {strings.Join(slices.Sorted(maps.Keys(gdacsKinds)), ";")},
		"fromdate":   {day.Format(time.DateOnly)}, "todate": {day.AddDate(0, 0, 1).Format(time.DateOnly)},
		"pagesize": {strconv.Itoa(gdacsPage)}, "pagenumber": {strconv.Itoa(page)},
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"?"+query.Encode(), nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "holdfast-server")
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	switch resp.StatusCode {
	case http.StatusNoContent: // past the last page
		return nil, nil
	case http.StatusOK:
	default:
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	var list struct {
		Features []gdacsFeature `json:"features"`
	}
	err = json.NewDecoder(io.LimitReader(resp.Body, maxFeedBytes)).Decode(&list)
	if errors.Is(err, io.EOF) { // nothing at all is also the end
		return nil, nil
	}
	return list.Features, err
}

func (f gdacsFeature) event(now time.Time) (WorldEvent, bool) {
	p := f.Properties
	kind, known := gdacsKinds[p.Type]
	from, err1 := time.Parse("2006-01-02T15:04:05", p.From)
	to, err2 := time.Parse("2006-01-02T15:04:05", p.To)
	if !known || err1 != nil || err2 != nil || len(f.Geometry.Coordinates) < 2 {
		return WorldEvent{}, false
	}
	e := WorldEvent{
		ID: fmt.Sprintf("gdacs:%s:%d", p.Type, p.ID), Kind: kind.kind, Name: tidyCountries(p.Country),
		Lon: f.Geometry.Coordinates[0], Lat: f.Geometry.Coordinates[1],
		Level: map[string]int{"Orange": 2, "Red": 3}[p.Alert], From: from, At: to, Facts: map[string]any{}, URL: p.URL.Report,
	}
	e.Level = max(e.Level, 1)
	if e.Lat < -90 || e.Lat > 90 || e.Lon < -180 || e.Lon > 180 {
		return WorldEvent{}, false
	}
	if ends := to.Add(kind.lasts); p.Current != "true" && !ends.After(now) {
		e.Till = &ends
	}
	switch p.Type {
	case "TC":
		e.Facts["near"] = e.Name
		e.Name = stormName(p.Name)
		e.Facts["windKmh"] = p.Severity.Amount
		if p.Severity.Amount >= 118 { // hurricane force
			e.Level = max(e.Level, 2)
		}
	case "DR":
		e.Facts["areaKm2"] = p.Severity.Amount
	case "WF":
		e.Facts["hectares"] = p.Severity.Amount
	}
	return e, true
}

// tidyCountries turns "Colombia, , Ecuador, Trinidad  and  Tobago" into what
// it was meant to be.
func tidyCountries(list string) string {
	var names []string
	for name := range strings.SplitSeq(list, ",") {
		if name = strings.Join(strings.Fields(name), " "); name != "" {
			names = append(names, name)
		}
	}
	return strings.Join(names, ", ")
}

// stormName is "Zita" for "Tropical Cyclone ZITA-26".
func stormName(name string) string {
	name = strings.TrimPrefix(name, "Tropical Cyclone ")
	name, _, _ = strings.Cut(name, "-")
	return titleCase(name)
}

func titleCase(s string) string {
	words := strings.Fields(strings.ToLower(s))
	for i, word := range words {
		r := []rune(word)
		words[i] = strings.ToUpper(string(r[0])) + string(r[1:])
	}
	return strings.Join(words, " ")
}

// ---- Eruptions -----------------------------------------------------------------

const (
	// Ash in the sky is what stops an aircraft's engines, so wherever there
	// is some, an aviation authority says so, and says it again every six
	// hours for as long as it lasts: the promptest list of erupting
	// volcanoes there is.
	sigmetURL = "https://aviationweather.gov/api/data/isigmet"

	// What the USGS says about American volcanoes, ash or no ash.
	usgsAlertsURL    = "https://volcanoes.usgs.gov/hans-public/api/volcano/getElevatedVolcanoes"
	usgsVolcanoesURL = "https://volcanoes.usgs.gov/hans-public/api/volcano/getUSVolcanoes"

	// ashStep is how long one warning holds, and so how often to look when
	// going back over the week.
	ashStep = 6 * time.Hour

	// ashQuiet is how long after its last warning an eruption is over.
	// Clouds hide a volcano for a day at a time.
	ashQuiet = 36 * time.Hour

	// ashJoin is how long without one makes the next warning another
	// eruption, and not the same one seen again.
	ashJoin = 72 * time.Hour
)

// sigmet is one warning to aircraft.
type sigmet struct {
	Hazard    string `json:"hazard"`
	Qualifier string `json:"qualifier"` // "ERUPTION MT SANGAY"
	Raw       string `json:"rawSigmet"`
	From      int64  `json:"validTimeFrom"` // seconds
	To        int64  `json:"validTimeTo"`
	Top       *int   `json:"top"` // feet
	Moves     string `json:"dir"`
}

// ashSource puts the warnings together into eruptions. The service only
// tells what holds at one moment, so the week is asked for in steps, once,
// and kept.
type ashSource struct {
	client                     *http.Client
	sigmets, alerts, volcanoes string // URLs

	eruptions map[string][]*WorldEvent // by volcano, oldest first
	missing   []time.Time              // moments of the past still to ask for
	begun     bool
	where     map[string][2]float64 // American volcanoes by number: lat, lon
}

func newAshSource(client *http.Client) *ashSource {
	return &ashSource{client: client, sigmets: sigmetURL, alerts: usgsAlertsURL, volcanoes: usgsVolcanoesURL, eruptions: map[string][]*WorldEvent{}}
}

func (a *ashSource) read(ctx context.Context, now time.Time) ([]WorldEvent, error) {
	if !a.begun {
		for back := ashStep; back <= worldSpan; back += ashStep {
			a.missing = append(a.missing, now.Add(-back))
		}
		a.begun = true
	}
	current, err := a.fetch(ctx, time.Time{})
	if err != nil {
		return nil, err
	}
	a.add(current)
	// The past fills in as it can: a moment that fails is asked for again
	// next time, and doesn't hold up the present.
	var still []time.Time
	for _, at := range a.missing {
		if now.Sub(at) > worldSpan+ashStep {
			continue
		}
		if past, err := a.fetch(ctx, at); err != nil {
			still = append(still, at)
		} else {
			a.add(past)
		}
	}
	a.missing = still

	var events []WorldEvent
	for name, list := range a.eruptions {
		list = slices.DeleteFunc(list, func(e *WorldEvent) bool { return now.Sub(e.At) > worldSpan+ashQuiet })
		if len(list) == 0 {
			delete(a.eruptions, name)
			continue
		}
		a.eruptions[name] = list
		for _, e := range list {
			shown := *e
			shown.Facts = maps.Clone(e.Facts)
			if ends := e.At.Add(ashQuiet); !ends.After(now) {
				shown.Till = &ends
			}
			events = append(events, shown)
		}
	}
	american, err := a.american(ctx)
	if err != nil {
		return nil, err
	}
	return withAlerts(events, american), nil
}

func (a *ashSource) fetch(ctx context.Context, at time.Time) ([]sigmet, error) {
	address := a.sigmets + "?format=json"
	if !at.IsZero() {
		address += "&date=" + at.UTC().Format("2006-01-02T15:04:05Z")
	}
	var list []sigmet
	err := fetchFeed(ctx, a.client, address, &list)
	return list, err
}

// add takes in what a moment's warnings say, in any order.
func (a *ashSource) add(list []sigmet) {
	for _, s := range list {
		name := volcanoName(s.Qualifier)
		lat, lon, placed := ashOrigin(s.Raw)
		if s.Hazard != "VA" || name == "" || !placed || s.From <= 0 || s.To < s.From {
			continue
		}
		from, to := time.Unix(s.From, 0).UTC(), time.Unix(s.To, 0).UTC()
		says := WorldEvent{
			ID:   fmt.Sprintf("ash:%s:%d", strings.ReplaceAll(strings.ToLower(name), " ", "-"), from.Unix()),
			Kind: "eruption", Name: name, Lat: lat, Lon: lon, Level: 1, From: from, At: to, Facts: map[string]any{},
			URL: "https://aviationweather.gov/gfa/#isigmet",
		}
		if s.Top != nil && *s.Top > 0 {
			says.Facts["ashTopM"] = float64(*s.Top) * 0.3048
			says.Level = ashLevel(*s.Top)
		}
		if s.Moves != "" && s.Moves != "-" {
			says.Facts["ashMoves"] = s.Moves
		}
		a.eruptions[name] = joinAsh(append(a.eruptions[name], &says))
	}
}

// ashLevel is how high the ash goes, as one to three: 15,000 feet is above
// the mountains, 30,000 where the airliners are.
func ashLevel(feet int) int {
	switch {
	case feet >= 30000:
		return 3
	case feet >= 15000:
		return 2
	}
	return 1
}

// joinAsh makes one eruption of warnings that follow each other closely. The
// last word is the newest warning's; how much it matters, the worst one's.
func joinAsh(list []*WorldEvent) []*WorldEvent {
	slices.SortStableFunc(list, func(x, y *WorldEvent) int { return x.From.Compare(y.From) })
	joined := list[:1]
	for _, next := range list[1:] {
		last := joined[len(joined)-1]
		if next.From.Sub(last.At) > ashJoin {
			joined = append(joined, next)
			continue
		}
		if !next.At.Before(last.At) {
			last.At, last.Facts, last.Lat, last.Lon = next.At, next.Facts, next.Lat, next.Lon
		}
		last.Level = max(last.Level, next.Level)
	}
	return joined
}

// volcanoName is "Purace" for "CLD MT VOLCAN PURACE". Warnings about ash
// from nobody knows where have no name, and no place either.
func volcanoName(qualifier string) string {
	var name []string
	for _, word := range strings.Fields(strings.ToUpper(qualifier)) {
		switch strings.Trim(word, ".,:") {
		case "ERUPTION", "CLD", "VA", "MT", "MOUNT", "VOLCAN", "VOLCANO", "VOLCANIC", "ASH", "UNKNOWN", "UNNAMED":
		default:
			name = append(name, word)
		}
	}
	return titleCase(strings.Join(name, " "))
}

var ashPosition = regexp.MustCompile(`PSN\s+([NS])(\d{2})(\d{2})?\s*([EW])(\d{3})(\d{2})?\b`)

// ashOrigin is where the volcano stands, from the warning's text: the
// numbers beside it only outline the cloud.
func ashOrigin(raw string) (lat, lon float64, ok bool) {
	m := ashPosition.FindStringSubmatch(raw)
	if m == nil {
		return 0, 0, false
	}
	degrees := func(whole, minutes, negative string) float64 {
		d, _ := strconv.ParseFloat(whole, 64)
		min, _ := strconv.ParseFloat("0"+minutes, 64)
		if d += min / 60; negative == "S" || negative == "W" {
			d = -d
		}
		return d
	}
	lat, lon = degrees(m[2], m[3], m[1]), degrees(m[5], m[6], m[4])
	return lat, lon, lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180
}

// american is every US volcano that is erupting or about to: orange or red.
func (a *ashSource) american(ctx context.Context) ([]WorldEvent, error) {
	var alerts []struct {
		Name   string `json:"volcano_name"`
		Number string `json:"vnum"`
		Colour string `json:"color_code"`
		Sent   int64  `json:"sent_unixtime"`
		URL    string `json:"notice_url"`
	}
	if err := fetchFeed(ctx, a.client, a.alerts, &alerts); err != nil {
		return nil, fmt.Errorf("volcano alerts: %w", err)
	}
	if a.where == nil {
		var list []struct {
			Number string  `json:"vnum"`
			Lat    float64 `json:"latitude"`
			Lon    float64 `json:"longitude"`
		}
		if err := fetchFeed(ctx, a.client, a.volcanoes, &list); err != nil {
			return nil, fmt.Errorf("volcanoes: %w", err)
		}
		a.where = map[string][2]float64{}
		for _, v := range list {
			a.where[v.Number] = [2]float64{v.Lat, v.Lon}
		}
	}
	var events []WorldEvent
	for _, v := range alerts {
		at, placed := a.where[v.Number]
		level := map[string]int{"ORANGE": 2, "RED": 3}[v.Colour]
		if !placed || level == 0 || v.Sent <= 0 {
			continue
		}
		sent := time.Unix(v.Sent, 0).UTC()
		events = append(events, WorldEvent{
			ID: "usgs-volcano:" + v.Number, Kind: "eruption", Name: v.Name, Lat: at[0], Lon: at[1], Level: level,
			From: sent, At: sent, Facts: map[string]any{"alert": strings.ToLower(v.Colour)}, URL: v.URL,
		})
	}
	return events, nil
}

// withAlerts adds the USGS's word to the eruptions that ash told of, and the
// volcanoes that have none in the air.
func withAlerts(ash, alerts []WorldEvent) []WorldEvent {
	for _, alert := range alerts {
		i := slices.IndexFunc(ash, func(e WorldEvent) bool { return e.Till == nil && strings.EqualFold(e.Name, alert.Name) })
		if i < 0 {
			ash = append(ash, alert)
			continue
		}
		ash[i].Facts["alert"] = alert.Facts["alert"]
		ash[i].Level = max(ash[i].Level, alert.Level)
		ash[i].URL = alert.URL
	}
	return ash
}
