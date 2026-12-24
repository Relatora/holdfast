package main

// Eruptions, from the world's picture to every phone.
//
// The picture (see world_sources.go) already knows which volcanoes are
// throwing up ash and which American ones are about to. This makes official
// reports of them, so that somebody who lives below one is told without
// looking at a globe.
//
// A volcano is one report for as long as it goes on, under its own name and
// not the date it began: the picture only goes back a week, so where it
// says an eruption began moves with every restart of this server.
//
// Ash in the sky isn't ash on the ground. The warnings are written for
// aircraft, about ash that mostly comes down as a dusting or not at all. So
// a report says how high it goes and which way, and never how the wind
// blows: from a wind, the app would work out an hour at which the ash
// arrives in a town that will never see any.

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"math"
	"strings"
	"time"
)

const (
	volcanoDevice = "volcano"

	// eruptionLifetime is how long the app keeps an eruption after the last
	// word on it (HazardType.volcanicEruption), and eruptionRepeat how much
	// newer the last word has to be before one that is otherwise the same is
	// sent again.
	eruptionLifetime = 7 * 24 * time.Hour
	eruptionRepeat   = 48 * time.Hour

	// eruptionMisses is how many times in a row a volcano has to be missing
	// from the picture before it is taken off the map.
	eruptionMisses = 3
)

// EruptionFeed copies the picture's eruptions into the store.
type EruptionFeed struct {
	store Store
	known map[string]*knownEruption // by hazard id
}

// knownEruption is what this run has told phones about one volcano.
type knownEruption struct {
	at        time.Time // the last word on it, as sent
	facts     string
	revision  int64
	misses    int
	retracted bool
}

func NewEruptionFeed(store Store) *EruptionFeed {
	return &EruptionFeed{store: store, known: map[string]*knownEruption{}}
}

// after wraps a source of the picture, and passes on what it reads. A
// failure to do so is logged and tried again next time: the picture is no
// less right for it.
func (f *EruptionFeed) after(read func(context.Context, time.Time) ([]WorldEvent, error)) func(context.Context, time.Time) ([]WorldEvent, error) {
	return func(ctx context.Context, now time.Time) ([]WorldEvent, error) {
		events, err := read(ctx, now)
		if err != nil {
			return nil, err
		}
		if added, err := f.Publish(ctx, events, now); err != nil {
			log.Printf("eruption feed: %v", err)
		} else if added > 0 {
			log.Printf("eruption feed: %d new or revised", added)
		}
		return events, nil
	}
}

// Publish stores what is new or has changed in list, which is every eruption
// there is.
func (f *EruptionFeed) Publish(ctx context.Context, list []WorldEvent, now time.Time) (int, error) {
	// One for each volcano: what it is doing now, over what it did before.
	volcanoes := map[string]WorldEvent{}
	for _, e := range list {
		id := volcanoDevice + ":" + strings.ReplaceAll(strings.ToLower(e.Name), " ", "-")
		if e.Kind != "eruption" || e.Name == "" || !usableID(id) {
			continue
		}
		had, seen := volcanoes[id]
		if !seen || had.Till != nil && (e.Till == nil || e.Till.After(*had.Till)) {
			volcanoes[id] = e
		}
	}

	var events []Event
	var remember []func() // applied once the events are safely stored
	for id, e := range volcanoes {
		known := f.known[id]
		if e.Till != nil {
			// Also when this run never spoke of it: the last one may have.
			// The time is the eruption's own, so saying it twice is no news.
			if known == nil || !known.retracted {
				over := *e.Till
				if known != nil {
					over = now
				}
				events = append(events, feedVote(volcanoDevice, id, "clear", over))
				remember = append(remember, func() { f.known[id] = &knownEruption{at: e.At, retracted: true, revision: revisionOf(known)} })
			}
			continue
		}
		at := lastWord(e, now)
		revision := max(at.Unix(), revisionOf(known)+1)
		event, facts, err := eruptionReport(e, id, at, revision)
		if err != nil || validate(event) != nil {
			log.Printf("eruption feed: skipped %q", e.ID)
			continue
		}
		if known != nil && !known.retracted && known.facts == facts && at.Sub(known.at) < eruptionRepeat {
			remember = append(remember, func() { known.misses = 0 })
			continue
		}
		if known == nil || known.retracted {
			// In case it was taken back, by this run or the last.
			events = append(events, feedVote(volcanoDevice, id, "confirm", at))
		}
		events = append(events, event)
		remember = append(remember, func() { f.known[id] = &knownEruption{at: at, facts: facts, revision: revision} })
	}

	for id, known := range f.known {
		_, listed := volcanoes[id]
		switch {
		case listed:
		case now.Sub(known.at) >= eruptionLifetime:
			remember = append(remember, func() { delete(f.known, id) })
		case known.retracted:
		case known.misses+1 < eruptionMisses:
			remember = append(remember, func() { known.misses++ })
		default:
			events = append(events, feedVote(volcanoDevice, id, "clear", now))
			remember = append(remember, func() { known.retracted = true })
		}
	}

	added := 0
	if len(events) > 0 {
		var err error
		if added, err = f.store.Append(ctx, events); err != nil {
			return added, fmt.Errorf("store: %w", err)
		}
	}
	for _, apply := range remember {
		apply()
	}
	return added, nil
}

func revisionOf(known *knownEruption) int64 {
	if known == nil {
		return 0
	}
	return known.revision
}

// lastWord is when e was last spoken of. A warning to aircraft holds for the
// hours to come, so its end may be ahead of now. An alert is sent once, and
// stands until it is changed: it is as good as today's.
func lastWord(e WorldEvent, now time.Time) time.Time {
	at := e.At.UTC()
	if _, ash := e.Facts["ashTopM"]; !ash && e.Facts["alert"] != nil {
		if today := now.UTC().Truncate(24 * time.Hour); today.After(at) {
			at = today
		}
	}
	if at.After(now) {
		at = now.UTC().Truncate(time.Second)
	}
	return at
}

// eruptionReport is e as a hazard report, with the facts in it as text.
func eruptionReport(e WorldEvent, id string, at time.Time, revision int64) (Event, string, error) {
	details := map[string]any{"name": e.Name}
	// In words too, for apps from before official eruptions.
	words := e.Name + " volcano"
	if top, ok := e.Facts["ashTopM"].(float64); ok {
		top = math.Round(top/100) * 100
		details["ashTopM"] = top
		words += fmt.Sprintf(", ash up to %.0f m", top)
		if moves, ok := e.Facts["ashMoves"].(string); ok {
			details["ashMoves"] = moves
			words += " moving " + moves
		}
	}
	if alert, ok := e.Facts["alert"].(string); ok {
		details["alert"] = alert
		words += ", USGS alert " + alert
	}
	agency := "Volcanic ash warnings to aircraft"
	if strings.Contains(e.URL, "usgs.gov") {
		agency = "U.S. Geological Survey"
	}
	all := map[string]any{"eruption": details, "source": map[string]any{"name": agency, "url": e.URL}}
	payload := map[string]any{
		"id":          id,
		"type":        "volcanicEruption",
		"severity":    []string{"moderate", "high", "extreme"}[min(max(e.Level, 1), 3)-1],
		"lat":         e.Lat,
		"lon":         e.Lon,
		"description": words,
		"reportedBy":  volcanoDevice,
		"official":    true,
		"details":     all,
	}
	facts, err := json.Marshal(payload) // keys are sorted, so equal facts are equal text
	if err != nil {
		return Event{}, "", err
	}
	payload["reportedAt"] = at.Format(time.RFC3339)
	all["revision"] = revision
	raw, err := json.Marshal(payload)
	if err != nil {
		return Event{}, "", err
	}
	return Event{
		ID:       fmt.Sprintf("%s:%d", id, revision),
		Kind:     "report",
		HazardID: id,
		DeviceID: volcanoDevice,
		At:       at,
		Lat:      &e.Lat,
		Lon:      &e.Lon,
		Payload:  raw,
	}, string(facts), nil
}
