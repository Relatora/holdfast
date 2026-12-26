package main

// Solar storms on the picture of the world, from NOAA's Space Weather
// Prediction Center. It works out how much the Earth's magnetic field shook
// in every three hours and grades that itself, G1 to G5, which is what
// people hear in the news.

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"time"
)

const (
	solarURL = "https://services.swpc.noaa.gov/products/noaa-planetary-k-index-forecast.json"

	// How long one grade is for.
	solarBlock = 3 * time.Hour
	// A storm eases off and picks up again for a day or two. Quiet for less
	// than this is still the same one.
	solarLull = 12 * time.Hour
)

// The magnetic pole that the lights go round (IGRF, 2025). The app draws a
// ring around it and around the one opposite; this is only where to look.
const solarPoleLat, solarPoleLon = 80.8, -72.8

// solarStorms reads the storms of the past week. The file goes on for three
// days into the future, and those are guesses: they are left out.
func solarStorms(client *http.Client, url string) func(context.Context, time.Time) ([]WorldEvent, error) {
	return func(ctx context.Context, now time.Time) ([]WorldEvent, error) {
		var blocks []struct {
			At    string  `json:"time_tag"`
			Kp    float64 `json:"kp"`
			Is    string  `json:"observed"` // observed, estimated or predicted
			Scale *string `json:"noaa_scale"`
		}
		if err := fetchFeed(ctx, client, url, &blocks); err != nil {
			return nil, err
		}
		var events []WorldEvent
		var end, newest time.Time // of the last storm, and of what is known
		for _, b := range blocks {
			at, err := time.Parse("2006-01-02T15:04:05", b.At)
			if err != nil {
				return nil, fmt.Errorf("time %q: %w", b.At, err)
			}
			if b.Is == "predicted" || at.After(now) {
				continue
			}
			newest = at.Add(solarBlock)
			if b.Scale == nil || *b.Scale == "" {
				continue
			}
			g, err := strconv.Atoi((*b.Scale)[1:])
			if err != nil || g < 1 || g > 5 {
				return nil, fmt.Errorf("unknown grade %q", *b.Scale)
			}
			if len(events) == 0 || at.Sub(end) >= solarLull {
				events = append(events, WorldEvent{
					ID: "swpc:" + at.Format("2006-01-02T15"), Kind: "solar", Lat: solarPoleLat, Lon: solarPoleLon,
					From: at, Facts: map[string]any{"g": 0}, URL: "https://www.spaceweather.gov/",
				})
			}
			e := &events[len(events)-1]
			end = at.Add(solarBlock)
			e.At = minTime(end, now.UTC())
			e.Facts["g"] = max(g, e.Facts["g"].(int))
			// G1 is a few times a month; G4 took Quebec's power down.
			e.Level = []int{1, 1, 1, 2, 3, 3}[e.Facts["g"].(int)]
		}
		// An old file would say the storm is over, or that there is none.
		if newest.IsZero() || now.Sub(newest) > 2*solarBlock {
			return nil, errors.New("nothing recent in it")
		}
		for i := range events {
			over := events[i].At
			if i == len(events)-1 && now.Before(end) {
				break // it is going on
			}
			events[i].Till = &over
		}
		return events, nil
	}
}

func minTime(a, b time.Time) time.Time {
	if a.Before(b) {
		return a
	}
	return b
}
