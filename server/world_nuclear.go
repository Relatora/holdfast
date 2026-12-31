package main

// Nuclear power stations in trouble, on the picture of the world.
//
// The only official word on it that is free, live and for programs to read is
// American: when the authorities around a plant warn people, the National
// Weather Service passes that on with its own alerts. The International Atomic
// Energy Agency's public list covers every country, but says itself that it is
// not for warnings: what is in it happened weeks before. So nothing here means
// "none in the United States", and the app says that.

import (
	"context"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"time"
)

const (
	// Not by severity, as the weather is asked for: whatever grade such a
	// warning is given, it belongs here.
	nuclearURL = "https://api.weather.gov/alerts/active?status=actual&event=Nuclear%20Power%20Plant%20Warning,Radiological%20Hazard%20Warning"

	nuclearSourceName = "U.S. National Weather Service, for the authorities around each plant"
)

type nuclearSource struct {
	url string
	// For where counties are.
	weather *weatherSource
	// When each was first seen: every update has a later time.
	since map[string]time.Time
}

func newNuclearSource(client *http.Client) *nuclearSource {
	return &nuclearSource{url: nuclearURL, weather: newWeatherSource(client), since: map[string]time.Time{}}
}

func (s *nuclearSource) read(ctx context.Context, now time.Time) ([]WorldEvent, error) {
	var feed struct {
		Features *[]struct {
			Geometry   any `json:"geometry"`
			Properties struct {
				ID       string     `json:"id"`
				Event    string     `json:"event"`
				Status   string     `json:"status"`
				Type     string     `json:"messageType"`
				Response string     `json:"response"`
				Area     string     `json:"areaDesc"`
				Sent     time.Time  `json:"sent"`
				Expires  time.Time  `json:"expires"`
				Ends     *time.Time `json:"ends"`
				Zones    []string   `json:"affectedZones"`
				Geocode  struct {
					UGC []string `json:"UGC"`
				} `json:"geocode"`
			} `json:"properties"`
		} `json:"features"`
	}
	if err := fetchFeed(ctx, s.weather.client, s.url, &feed); err != nil {
		return nil, err
	}
	if feed.Features == nil {
		return nil, fmt.Errorf("no list in it")
	}
	events := []WorldEvent{}
	since := map[string]time.Time{}
	for _, f := range *feed.Features {
		p := f.Properties
		until := p.Expires
		if p.Ends != nil {
			until = *p.Ends
		}
		// Plants hold drills. One must never be on anybody's globe.
		if p.Status != "Actual" || p.Type == "Cancel" || p.Response == "AllClear" || until.Before(now) {
			continue
		}
		if p.Event != "Nuclear Power Plant Warning" && p.Event != "Radiological Hazard Warning" {
			continue
		}
		at, ok := middleOf(f.Geometry)
		if !ok {
			var err error
			if at, err = s.weather.zone(ctx, p.Zones); err != nil {
				return nil, fmt.Errorf("where %s is: %w", p.ID, err)
			}
		}
		// The same through its updates, which have an id of their own each.
		codes := slices.Clone(p.Geocode.UGC)
		slices.Sort(codes)
		id := "nuclear:" + strings.ReplaceAll(strings.ToLower(p.Event), " ", "-") + ":" + strings.Join(codes, "+")
		from := p.Sent.UTC()
		if first, ok := s.since[id]; ok && first.Before(from) {
			from = first
		}
		if old := slices.IndexFunc(events, func(e WorldEvent) bool { return e.ID == id }); old >= 0 {
			if from.Before(events[old].From) {
				events[old].From, since[id] = from, from
			}
			continue
		}
		since[id] = from
		var states []string
		for _, code := range codes {
			if len(code) >= 2 {
				if name := regionName(code[:2]); !slices.Contains(states, name) {
					states = append(states, name)
				}
			}
		}
		events = append(events, WorldEvent{
			ID: id, Kind: "nuclear", Name: strings.Join(states, ", "), Lat: at[0], Lon: at[1], Level: 3,
			From: from, At: now.UTC(), URL: "https://www.weather.gov/alerts",
			Facts: map[string]any{"what": sentence(p.Event), "area": p.Area, "until": until.UTC()},
		})
	}
	s.since = since
	return events, nil
}
