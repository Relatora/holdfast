package main

// Wildfires, from the agencies that fight them: Natural Resources Canada for
// Canada and the National Interagency Fire Center for the United States.
//
// Both publish every fire on their books, which is not every fire that is
// burning. Fires stay listed for months after the last crew went home, with
// "out of control" beside them since the summer, and the American list is
// mostly planned burns. A map that cries fire over those is worse than none.
// So a fire gets in only if somebody has really said something about it in
// the last week, and it is big enough and loose enough to matter.
//
// As with earthquakes, a report is made from the feed alone, and a change
// becomes one more event about the same hazard. But a fire is reported on
// every day for weeks, and every event goes to every phone: so sizes are
// rounded, and one that hasn't changed is only repeated often enough to keep
// it from expiring.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"net/http"
	"strings"
	"time"
)

const (
	// Fires that are out, or haven't been heard of this year, are left out
	// by the service itself.
	nrcanFiresURL = "https://api.cwfif.nrcan.gc.ca/reported-fire-stats/fire-list?paginate=false&active_only=true"

	// WF is a wildfire and CX a complex, several fires run as one. Not RX,
	// a planned burn.
	nifcFiresURL = "https://services3.arcgis.com/T4QMspbfLg3qTGWY/arcgis/rest/services/" +
		"WFIGS_Incident_Locations_Current/FeatureServer/0/query?f=json&outSR=4326&resultRecordCount=2000" +
		"&where=IncidentTypeCategory+IN+%28%27WF%27%2C%27CX%27%29" +
		"&outFields=UniqueFireIdentifier,IncidentName,IncidentSize,DiscoveryAcres,PercentContained,IsCpxChild," +
		"FireDiscoveryDateTime,ICS209ReportDateTime,ModifiedOnDateTime_dt,ContainmentDateTime,ControlDateTime," +
		"FireOutDateTime,POOCounty,POOState"

	nrcanDevice = "nrcan"
	nifcDevice  = "nifc"

	// fireLifetime is how long the app keeps a fire after the last word on it
	// (HazardType.fire).
	fireLifetime = 7 * 24 * time.Hour

	// fireRepeat is how much newer the last word has to be before a fire that
	// is otherwise the same is sent again. Well inside fireLifetime.
	fireRepeat = 48 * time.Hour

	// fireMinHectares leaves out the grass fires that are over before anybody
	// could read about them.
	fireMinHectares = 1.0

	// fireContained is the share of its edge, in percent, from which a fire
	// is as good as under control.
	fireContained = 90.0

	// fireMissesToRetract is how many times in a row a fire has to be missing
	// from its list before it is taken off the map.
	fireMissesToRetract = 3

	hectaresPerAcre = 0.404686
)

// fire is one wildfire, whichever agency it comes from.
type fire struct {
	id        string // the agency's
	name      string
	place     string
	lat, lon  float64
	hectares  float64
	contained *float64 // percent, when known
	held      bool     // not expected to grow
	over      bool     // out, or under control
	at        time.Time
	revision  int64 // grows with every version
}

// FireFeed copies one agency's list into the store.
type FireFeed struct {
	device string
	agency string
	link   string // for people
	url    string
	client *http.Client
	store  Store
	read   func(ctx context.Context, f *FireFeed) (fires []fire, whole bool, err error)
	known  map[string]*knownFire // by hazard id
}

// knownFire is what this run has told phones about one fire.
type knownFire struct {
	at        time.Time // the last word on it, as sent
	facts     string
	revision  int64
	misses    int
	retracted bool
}

func NewCanadianFireFeed(url string, store Store) *FireFeed {
	return newFireFeed(FireFeed{
		device: nrcanDevice, agency: "Natural Resources Canada", url: url, store: store, read: readCanadianFires,
		link: "https://cwfis.cfs.nrcan.gc.ca/en/interactive-map/?layerIds=public%3Acwfif_national_activefires",
	})
}

func NewAmericanFireFeed(url string, store Store) *FireFeed {
	return newFireFeed(FireFeed{
		device: nifcDevice, agency: "National Interagency Fire Center", url: url, store: store, read: readAmericanFires,
		link: "https://www.nifc.gov/fire-information/nfn",
	})
}

func newFireFeed(f FireFeed) *FireFeed {
	f.client = &http.Client{Timeout: 60 * time.Second}
	f.known = map[string]*knownFire{}
	return &f
}

// Run reads the list now and every interval after that, until ctx is
// cancelled. A failure is logged and tried again next time.
func (f *FireFeed) Run(ctx context.Context, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		if added, err := f.Refresh(ctx, time.Now()); err != nil {
			log.Printf("fire feed %s: %v", f.device, err)
		} else if added > 0 {
			log.Printf("fire feed %s: %d new or revised", f.device, added)
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// Refresh reads the list once and stores what is new or revised.
func (f *FireFeed) Refresh(ctx context.Context, now time.Time) (int, error) {
	fires, whole, err := f.read(ctx, f)
	if err != nil {
		return 0, err
	}
	// Neither list is ever empty, even in January: that is a fault at the
	// source, not the end of all fires.
	if len(fires) == 0 {
		return 0, errors.New("empty list")
	}

	var events []Event
	var remember []func() // applied once the events are safely stored
	listed := map[string]bool{}
	for _, x := range fires {
		hazardID := f.device + ":" + x.id
		known := f.known[hazardID]
		listed[hazardID] = true
		if x.over || x.hectares < fireMinHectares {
			if known != nil && !known.retracted {
				events = append(events, feedVote(f.device, hazardID, "clear", now))
				remember = append(remember, func() { known.retracted = true })
			}
			continue
		}
		if now.Sub(x.at) >= fireLifetime {
			continue // phones let it expire by themselves
		}
		if x.at.After(now) {
			// Neither agency says what time zone it means.
			x.at = now.UTC().Truncate(time.Hour)
		}
		if known != nil {
			x.revision = max(x.revision, known.revision+1)
		}
		event, facts, err := f.report(x, hazardID)
		if err != nil || validate(event) != nil {
			log.Printf("fire feed %s: skipped %q", f.device, x.id)
			continue
		}
		if known != nil && !known.retracted && known.facts == facts && x.at.Sub(known.at) < fireRepeat {
			remember = append(remember, func() { known.misses = 0 })
			continue
		}
		if known != nil && known.retracted {
			events = append(events, feedVote(f.device, hazardID, "confirm", now))
		}
		events = append(events, event)
		next := &knownFire{at: x.at, facts: facts, revision: x.revision}
		remember = append(remember, func() { f.known[hazardID] = next })
	}

	for hazardID, known := range f.known {
		switch {
		case now.Sub(known.at) >= fireLifetime:
			remember = append(remember, func() { delete(f.known, hazardID) })
		case listed[hazardID] || known.retracted || !whole:
		case known.misses+1 < fireMissesToRetract:
			remember = append(remember, func() { known.misses++ })
		default:
			events = append(events, feedVote(f.device, hazardID, "clear", now))
			remember = append(remember, func() { known.retracted = true })
		}
	}

	added := 0
	if len(events) > 0 {
		if added, err = f.store.Append(ctx, events); err != nil {
			return added, fmt.Errorf("store: %w", err)
		}
	}
	for _, apply := range remember {
		apply()
	}
	return added, nil
}

// severity is how much of a fire it is: by its size, and less for one that
// is held.
func (x fire) severity() string {
	levels := []string{"low", "moderate", "high", "extreme"}
	level := 1
	switch {
	case x.hectares >= 10000:
		level = 3
	case x.hectares >= 100:
		level = 2
	}
	if x.held || x.contained != nil && *x.contained >= 50 {
		level--
	}
	return levels[level]
}

// report is x as a hazard report, with the facts in it as text. The date is
// not one of them: see fireRepeat.
func (f *FireFeed) report(x fire, hazardID string) (Event, string, error) {
	details := map[string]any{"name": x.name, "place": x.place, "hectares": roughly(x.hectares)}
	// In words too, for apps from before official fires.
	words := fmt.Sprintf("%s, about %.0f ha", x.name, roughly(x.hectares))
	if x.contained != nil {
		details["contained"] = math.Round(*x.contained)
		words += fmt.Sprintf(", %.0f%% contained", *x.contained)
	}
	if x.held {
		details["held"] = true
		words += ", being held"
	}
	if x.place != "" {
		words += ": " + x.place
	}
	all := map[string]any{
		"fire":   details,
		"source": map[string]any{"name": f.agency, "url": f.link},
	}
	payload := map[string]any{
		"id":          hazardID,
		"type":        "fire",
		"severity":    x.severity(),
		"lat":         x.lat,
		"lon":         x.lon,
		"description": words,
		"reportedBy":  f.device,
		"official":    true,
		"details":     all,
	}
	facts, err := json.Marshal(payload) // keys are sorted, so equal facts are equal text
	if err != nil {
		return Event{}, "", err
	}
	payload["reportedAt"] = x.at.Format(time.RFC3339)
	all["revision"] = x.revision
	raw, err := json.Marshal(payload)
	if err != nil {
		return Event{}, "", err
	}
	return Event{
		ID:       fmt.Sprintf("%s:%d", hazardID, x.revision),
		Kind:     "report",
		HazardID: hazardID,
		DeviceID: f.device,
		At:       x.at,
		Lat:      &x.lat,
		Lon:      &x.lon,
		Payload:  raw,
	}, string(facts), nil
}

// roughly is hectares to two figures: nobody knows a fire's size better than
// that, and the third would make news of every survey.
func roughly(hectares float64) float64 {
	if hectares < 10 {
		return math.Round(hectares)
	}
	step := math.Pow(10, math.Floor(math.Log10(hectares))-1)
	return math.Round(hectares/step) * step
}

// usableID leaves room for the prefix and the revision in an event's id.
func usableID(id string) bool { return id != "" && len(id) <= 40 }

// ---- Canada ------------------------------------------------------------------

var provinces = map[string]string{
	"AB": "Alberta", "BC": "British Columbia", "MB": "Manitoba", "NB": "New Brunswick",
	"NL": "Newfoundland and Labrador", "NS": "Nova Scotia", "NT": "Northwest Territories", "NU": "Nunavut",
	"ON": "Ontario", "PC": "Parks Canada", "PE": "Prince Edward Island", "QC": "Quebec", "SK": "Saskatchewan",
	"YT": "Yukon",
}

func readCanadianFires(ctx context.Context, f *FireFeed) ([]fire, bool, error) {
	var rows []struct {
		ID         string   `json:"national_fire_id"`
		AgencyID   string   `json:"agency_fire_id"`
		Agency     string   `json:"agency_code"`
		Status     string   `json:"status_date"`
		Recorded   string   `json:"record_start"`
		Stage      string   `json:"stage_of_control"`
		Size       *float64 `json:"fire_size"`
		Prescribed int      `json:"fire_was_prescribed"` // -1 when nobody said
		Lat        *float64 `json:"latitude"`
		Lon        *float64 `json:"longitude"`
	}
	if err := fetchFeed(ctx, f.client, f.url, &rows); err != nil {
		return nil, false, err
	}
	var fires []fire
	for _, r := range rows {
		at, err := time.Parse("2006-01-02T15:04:05", r.Status)
		if err != nil || !usableID(r.ID) || r.Size == nil || r.Lat == nil || r.Lon == nil || r.Prescribed == 1 {
			continue
		}
		revision := at.Unix()
		if recorded, err := time.Parse("2006-01-02T15:04:05", r.Recorded); err == nil {
			revision = max(revision, recorded.Unix())
		}
		fires = append(fires, fire{
			// Canadian fires go by a number.
			id: r.ID, name: "Fire " + cut(fireNumber(r.AgencyID), 40), place: provinces[r.Agency],
			lat: *r.Lat, lon: *r.Lon, hectares: *r.Size,
			held: r.Stage == "being_held",
			over: r.Stage != "out_of_control" && r.Stage != "being_held",
			at:   at, revision: revision,
		})
	}
	return fires, true, nil
}

// ---- United States -----------------------------------------------------------

func readAmericanFires(ctx context.Context, f *FireFeed) ([]fire, bool, error) {
	var page struct {
		Features []struct {
			Attributes struct {
				ID          string   `json:"UniqueFireIdentifier"`
				Name        string   `json:"IncidentName"`
				Acres       *float64 `json:"IncidentSize"`
				FirstAcres  *float64 `json:"DiscoveryAcres"`
				Contained   *float64 `json:"PercentContained"`
				Child       int      `json:"IsCpxChild"` // counted in its complex
				Discovered  int64    `json:"FireDiscoveryDateTime"`
				Reported    int64    `json:"ICS209ReportDateTime"`
				Modified    int64    `json:"ModifiedOnDateTime_dt"`
				ContainedAt int64    `json:"ContainmentDateTime"`
				Controlled  int64    `json:"ControlDateTime"`
				Out         int64    `json:"FireOutDateTime"`
				County      string   `json:"POOCounty"`
				State       string   `json:"POOState"` // "US-TN"
			} `json:"attributes"`
			Geometry *struct {
				X *float64 `json:"x"`
				Y *float64 `json:"y"`
			} `json:"geometry"`
		} `json:"features"`
		More bool `json:"exceededTransferLimit"`
	}
	if err := fetchFeed(ctx, f.client, f.url, &page); err != nil {
		return nil, false, err
	}
	var fires []fire
	for _, row := range page.Features {
		a, g := row.Attributes, row.Geometry
		if !usableID(a.ID) || g == nil || g.X == nil || g.Y == nil {
			continue
		}
		acres := a.Acres
		if acres == nil {
			acres = a.FirstAcres
		}
		if acres == nil {
			continue
		}
		place := strings.TrimPrefix(a.State, "US-")
		if a.County != "" {
			place = a.County + ", " + place
		}
		fires = append(fires, fire{
			id: a.ID, name: incidentName(a.Name), place: cut(place, 60),
			lat: *g.Y, lon: *g.X, hectares: *acres * hectaresPerAcre, contained: a.Contained,
			over: a.Child == 1 || a.ContainedAt > 0 || a.Controlled > 0 || a.Out > 0 ||
				a.Contained != nil && *a.Contained >= fireContained,
			// When it was found, or the last situation report (ICS-209) on it.
			// Not when the record was modified: the systems behind it touch
			// records for months after the fire is out.
			at:       time.UnixMilli(max(a.Discovered, a.Reported)).UTC(),
			revision: max(a.Modified, a.Discovered, a.Reported) / 1000,
		})
	}
	return fires, !page.More, nil
}

// fireNumber is a Canadian fire's number as its agency gives it. Ontario's
// says "THU_FIRE_036" where people say "Thunder Bay 36".
func fireNumber(id string) string { return strings.ReplaceAll(id, "_FIRE_", " ") }

// incidentName is a fire's name the way people write it: some dispatch
// centres only have capitals.
func incidentName(name string) string {
	name = cut(strings.Join(strings.Fields(name), " "), 60)
	if name != strings.ToUpper(name) {
		return name
	}
	words := strings.Split(strings.ToLower(name), " ")
	for i, w := range words {
		if w != "" {
			r := []rune(w)
			words[i] = strings.ToUpper(string(r[0])) + string(r[1:])
		}
	}
	return strings.Join(words, " ")
}

func cut(s string, most int) string {
	if r := []rune(s); len(r) > most {
		return string(r[:most])
	}
	return s
}
