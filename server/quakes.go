package main

// Earthquakes, from the U.S. Geological Survey's public feed.
//
// The feed is a snapshot of the last week that changes all the time: first
// numbers are automatic, seismologists revise them for hours, and now and
// then an earthquake turns out not to have been one. The hazard log only
// ever grows. So each change becomes one more event about the same hazard,
// and phones keep the latest (foldHazardEvents in the app). Everything in a
// report comes from the feed itself, never from the clock, so a server that
// lost its memory builds the same reports again.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"strings"
	"time"
)

const (
	// Magnitude 4.5 and up, worldwide: about what can do damage.
	quakesURL = "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/4.5_week.geojson"

	// usgsDevice reports the feed's earthquakes, and usgsPrefix starts every
	// id it makes. Both are refused from anybody else: see fromPublic.
	usgsDevice = "usgs"
	usgsPrefix = "usgs:"

	// quakeLifetime is how long the app keeps an earthquake on the map
	// (HazardType.earthquake). Older ones would arrive expired.
	quakeLifetime = 72 * time.Hour

	// quakeMissesToRetract is how many times in a row an earthquake has to
	// be missing from the feed before it is taken off the map.
	quakeMissesToRetract = 3

	maxFeedBytes = 8 << 20
)

// QuakeFeed copies the feed into the store.
type QuakeFeed struct {
	url    string
	client *http.Client
	store  Store
	known  map[string]*knownQuake // by hazard id
}

// knownQuake is what this run has told phones about one earthquake.
type knownQuake struct {
	ids       map[string]bool // every id the networks have given it
	at        time.Time
	facts     string // what the last report said
	misses    int
	retracted bool
}

func NewQuakeFeed(url string, store Store) *QuakeFeed {
	return &QuakeFeed{url: url, client: &http.Client{Timeout: 30 * time.Second}, store: store, known: map[string]*knownQuake{}}
}

// Run reads the feed now and every interval after that, until ctx is
// cancelled. A failure is logged and tried again next time.
func (f *QuakeFeed) Run(ctx context.Context, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		if added, err := f.Refresh(ctx, time.Now()); err != nil {
			log.Printf("earthquake feed: %v", err)
		} else if added > 0 {
			log.Printf("earthquake feed: %d new or revised", added)
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// quakeFeature is one earthquake as the feed gives it. Pointers are for
// what may be null.
type quakeFeature struct {
	ID         string `json:"id"`
	Properties struct {
		Mag     *float64 `json:"mag"`
		Place   *string  `json:"place"`
		Time    int64    `json:"time"`    // ms
		Updated int64    `json:"updated"` // ms
		URL     string   `json:"url"`
		Alert   *string  `json:"alert"`
		Tsunami int      `json:"tsunami"`
		Type    string   `json:"type"`
		IDs     string   `json:"ids"` // ",us7000abcd,ci12345,"
	} `json:"properties"`
	Geometry struct {
		Coordinates []*float64 `json:"coordinates"` // lon, lat, depth in km
	} `json:"geometry"`
}

// Refresh reads the feed once and stores what is new or revised.
func (f *QuakeFeed) Refresh(ctx context.Context, now time.Time) (int, error) {
	features, err := f.fetch(ctx)
	if err != nil {
		return 0, err
	}
	// The world never goes a week without one, so an empty list is a fault
	// at the source, not a reason to clear the map.
	if len(features) == 0 {
		return 0, errors.New("empty feed")
	}

	var events []Event
	var remember []func() // applied once the events are safely stored
	listed := map[string]bool{}
	for _, q := range features {
		if !q.usable() || now.Sub(q.at()) >= quakeLifetime {
			continue
		}
		hazardID, known := f.find(q)
		listed[hazardID] = true
		event, facts, err := q.report(hazardID)
		if err != nil || validate(event) != nil {
			log.Printf("earthquake feed: skipped %q", q.ID)
			continue
		}
		if known != nil && known.retracted {
			events = append(events, quakeVote(hazardID, "confirm", now))
		}
		if known == nil || known.facts != facts {
			events = append(events, event)
		}
		next := &knownQuake{ids: q.ids(), at: q.at(), facts: facts}
		if known != nil {
			for id := range known.ids {
				next.ids[id] = true
			}
		}
		remember = append(remember, func() { f.known[hazardID] = next })
	}

	for hazardID, known := range f.known {
		switch {
		case now.Sub(known.at) >= quakeLifetime:
			remember = append(remember, func() { delete(f.known, hazardID) })
		case listed[hazardID] || known.retracted:
		case known.misses+1 < quakeMissesToRetract:
			remember = append(remember, func() { known.misses++ })
		default:
			// The feed takes its own report back, as a person would.
			events = append(events, quakeVote(hazardID, "clear", now))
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

func (f *QuakeFeed) fetch(ctx context.Context) ([]quakeFeature, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, f.url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "holdfast-server")
	resp, err := f.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	var feed struct {
		Features []quakeFeature `json:"features"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxFeedBytes)).Decode(&feed); err != nil {
		return nil, err
	}
	return feed.Features, nil
}

// find returns the hazard id for q, and what is known of it. Several
// networks measure the same earthquake and the feed can switch from one's id
// to another's, so any id it has had will do.
func (f *QuakeFeed) find(q quakeFeature) (string, *knownQuake) {
	ids := q.ids()
	for hazardID, known := range f.known {
		for id := range ids {
			if known.ids[id] {
				return hazardID, known
			}
		}
	}
	return usgsPrefix + q.ID, nil
}

// usable leaves out quarry blasts and explosions, and anything without the
// numbers that matter.
func (q quakeFeature) usable() bool {
	c := q.Geometry.Coordinates
	return q.ID != "" && len(q.ID) <= 32 && q.Properties.Type == "earthquake" && q.Properties.Mag != nil &&
		q.Properties.Time > 0 && len(c) >= 2 && c[0] != nil && c[1] != nil
}

func (q quakeFeature) at() time.Time { return time.UnixMilli(q.Properties.Time).UTC() }

func (q quakeFeature) depthKm() float64 {
	if c := q.Geometry.Coordinates; len(c) > 2 && c[2] != nil {
		return *c[2]
	}
	return 10 // what seismologists assume when they can't tell
}

func (q quakeFeature) ids() map[string]bool {
	ids := map[string]bool{q.ID: true}
	for _, id := range strings.Split(q.Properties.IDs, ",") {
		if id != "" {
			ids[id] = true
		}
	}
	return ids
}

// severity is how bad it is likely to be: from its size, less for a deep
// one, and never less than the USGS's own estimate of the harm done.
func (q quakeFeature) severity() string {
	levels := []string{"low", "moderate", "high", "extreme"}
	level := 0
	switch mag := *q.Properties.Mag; {
	case mag >= 7:
		level = 3
	case mag >= 6:
		level = 2
	case mag >= 5:
		level = 1
	}
	if q.depthKm() >= 70 && level > 0 {
		level--
	}
	if q.Properties.Alert != nil {
		switch *q.Properties.Alert {
		case "yellow":
			level = max(level, 1)
		case "orange":
			level = max(level, 2)
		case "red":
			level = 3
		}
	}
	return levels[level]
}

// report is q as a hazard report, with the facts in it as text, to tell a
// revision that changes something from one that only counts more people who
// felt it.
func (q quakeFeature) report(hazardID string) (Event, string, error) {
	lon, lat := *q.Geometry.Coordinates[0], *q.Geometry.Coordinates[1]
	mag, depth := *q.Properties.Mag, q.depthKm()
	place := ""
	if q.Properties.Place != nil {
		place = *q.Properties.Place
		if runes := []rune(place); len(runes) > 120 {
			place = string(runes[:120])
		}
	}
	quake := map[string]any{"mag": mag, "depthKm": depth, "place": place}
	if q.Properties.Tsunami == 1 {
		quake["tsunami"] = true
	}
	details := map[string]any{"quake": quake}
	if strings.HasPrefix(q.Properties.URL, "https://earthquake.usgs.gov/") {
		details["source"] = map[string]any{"name": "U.S. Geological Survey", "url": q.Properties.URL}
	}
	// In words too, for apps from before earthquakes: they show "Other
	// hazard" and this.
	description := fmt.Sprintf("Magnitude %.1f earthquake, %.0f km deep", mag, depth)
	if place != "" {
		description += ": " + place
	}
	payload := map[string]any{
		"id":          hazardID,
		"type":        "earthquake",
		"severity":    q.severity(),
		"lat":         lat,
		"lon":         lon,
		"description": description,
		"reportedBy":  usgsDevice,
		"reportedAt":  q.at().Format(time.RFC3339),
		"official":    true,
		"details":     details,
	}
	facts, err := json.Marshal(payload) // keys are sorted, so equal facts are equal text
	if err != nil {
		return Event{}, "", err
	}
	details["revision"] = q.Properties.Updated
	raw, err := json.Marshal(payload)
	if err != nil {
		return Event{}, "", err
	}
	return Event{
		ID:       fmt.Sprintf("%s:%d", hazardID, q.Properties.Updated),
		Kind:     "report",
		HazardID: hazardID,
		DeviceID: usgsDevice,
		At:       q.at(),
		Lat:      &lat,
		Lon:      &lon,
		Payload:  raw,
	}, string(facts), nil
}

// quakeVote is the feed's own word on a report of its own: "clear" takes it
// back, "confirm" puts it on the map again.
func quakeVote(hazardID, kind string, now time.Time) Event {
	at := now.UTC().Truncate(time.Second)
	raw, _ := json.Marshal(map[string]string{"deviceId": usgsDevice, "kind": kind, "at": at.Format(time.RFC3339)})
	return Event{
		ID:       fmt.Sprintf("%s:%s:%d", hazardID, kind, at.Unix()),
		Kind:     "vote",
		HazardID: hazardID,
		DeviceID: usgsDevice,
		At:       at,
		Payload:  raw,
	}
}

// ---- Keeping "official" official ---------------------------------------------

// fromPublic is what a phone may add to the log. "Official" is this server's
// word to give, so it is taken off uploaded reports, and events that pass
// themselves off as a feed's, or vote on its earthquakes, are left out.
//
// Left out and not refused: a refused upload is sent again and again, with
// everything queued behind it, and an app from before earthquakes votes on
// them in good faith.
func fromPublic(events []Event) ([]Event, error) {
	kept := make([]Event, 0, len(events))
	for _, e := range events {
		if reserved(e.ID) || reserved(e.HazardID) || reserved(e.DeviceID) {
			continue
		}
		if e.Kind == "report" {
			var hazard map[string]json.RawMessage
			if err := json.Unmarshal(e.Payload, &hazard); err != nil || hazard == nil {
				return nil, fmt.Errorf("%w: a report's payload must be an object", errInvalid)
			}
			if reservedJSON(hazard["id"]) || reservedJSON(hazard["reportedBy"]) {
				continue
			}
			if _, claimed := hazard["official"]; claimed {
				hazard["official"] = json.RawMessage("false")
				raw, err := json.Marshal(hazard)
				if err != nil {
					return nil, err
				}
				e.Payload = raw
			}
		}
		kept = append(kept, e)
	}
	return kept, nil
}

func reserved(id string) bool { return id == usgsDevice || strings.HasPrefix(id, usgsPrefix) }

func reservedJSON(raw json.RawMessage) bool {
	var id string
	return json.Unmarshal(raw, &id) == nil && reserved(id)
}
