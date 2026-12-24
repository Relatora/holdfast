package main

// What the official feeds have in common: how they are read, how one takes
// back what it said, and how nobody else gets to speak in its name.

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

const maxFeedBytes = 16 << 20

// feedDevices are the names the feeds report under. Every id a feed makes
// starts with its name and a colon.
var feedDevices = []string{usgsDevice, nrcanDevice, nifcDevice, volcanoDevice}

// fetchFeed reads the JSON at url into v.
func fetchFeed(ctx context.Context, client *http.Client, url string, v any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "holdfast-server")
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return json.NewDecoder(io.LimitReader(resp.Body, maxFeedBytes)).Decode(v)
}

// feedVote is a feed's own word on a report of its own: "clear" takes it
// back, "confirm" puts it on the map again.
func feedVote(device, hazardID, kind string, now time.Time) Event {
	at := now.UTC().Truncate(time.Second)
	raw, _ := json.Marshal(map[string]string{"deviceId": device, "kind": kind, "at": at.Format(time.RFC3339)})
	return Event{
		ID:       fmt.Sprintf("%s:%s:%d", hazardID, kind, at.Unix()),
		Kind:     "vote",
		HazardID: hazardID,
		DeviceID: device,
		At:       at,
		Payload:  raw,
	}
}

// ---- Keeping "official" official ---------------------------------------------

// fromPublic is what a phone may add to the log. "Official" is this server's
// word to give, so it is taken off uploaded reports, and events that pass
// themselves off as a feed's, or vote on its reports, are left out.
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
			// A signed report says so or is left out before this (see speaksFor).
			if _, claimed := hazard["official"]; claimed && e.Signed == "" {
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

// reserved says whether id is a feed's name, or an id that a feed makes.
func reserved(id string) bool {
	for _, device := range feedDevices {
		if id == device || strings.HasPrefix(id, device+":") {
			return true
		}
	}
	return false
}

func reservedJSON(raw json.RawMessage) bool {
	var id string
	return json.Unmarshal(raw, &id) == nil && reserved(id)
}
