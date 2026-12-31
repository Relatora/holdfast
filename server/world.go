package main

// The world in one picture: every large hazard on Earth, now and over the
// past week, for the command centre's globe and its replay.
//
// This is not the hazard log. The log goes to every phone, and warnings and
// directions are worked out from it. Here a drought across thirteen
// countries is one point, and a cyclone is where its middle was: good for
// watching the world, and wrong for deciding which road to take. So the
// picture has its own endpoint. Only its eruptions become reports as well
// (see eruptions.go): a volcano stays where it is.
//
// A picture, too, rather than a growing list: each source is read whole and
// replaces what it said before. When reading one fails, its last whole
// answer stands, with the time it was given.

import (
	"bytes"
	"cmp"
	"compress/gzip"
	"context"
	"encoding/json"
	"log"
	"net/http"
	"slices"
	"strings"
	"sync"
	"time"
)

// worldSpan is how far back the picture goes.
const worldSpan = 7 * 24 * time.Hour

// WorldEvent is one hazard somewhere on Earth.
type WorldEvent struct {
	ID    string  `json:"id"`
	Kind  string  `json:"kind"` // quake, eruption, storm, flood, drought, fire, outage, solar, tsunami, weather or iceberg
	Name  string  `json:"name"` // of the storm or volcano, or where it is
	Lat   float64 `json:"lat"`
	Lon   float64 `json:"lon"`
	Level int     `json:"level"` // 1 to 3, how much it matters

	From time.Time `json:"from"`
	// Till is when it ended; nil while it goes on. Earthquakes are over at
	// once, and have none.
	Till *time.Time `json:"till,omitempty"`
	// At is the last word on it.
	At time.Time `json:"at"`

	Facts map[string]any `json:"facts,omitempty"`
	URL   string         `json:"url,omitempty"` // for people
	// Source is whose word it is, where that isn't the main source of its kind.
	Source string `json:"source,omitempty"`
}

// worldSource is one place the picture is put together from.
type worldSource struct {
	ID    string
	Name  string
	Kinds []string
	Every time.Duration
	read  func(ctx context.Context, now time.Time) ([]WorldEvent, error)

	events []WorldEvent
	ok     time.Time // when it last answered in full
}

// World keeps the picture up to date.
type World struct {
	mu      sync.RWMutex
	sources []*worldSource
	layers  []*worldLayer
}

// NewWorld reads from the real sources. Without outages the picture has none,
// and without eruptions they aren't passed on to phones: both may be nil.
func NewWorld(outages *OutageFeed, eruptions *EruptionFeed) *World {
	client := &http.Client{Timeout: 45 * time.Second}
	slow := &http.Client{Timeout: layerPatience}
	ash := newAshSource(client).read
	if eruptions != nil {
		ash = eruptions.after(ash)
	}
	w := &World{sources: []*worldSource{
		{ID: "usgs", Name: "U.S. Geological Survey", Kinds: []string{"quake"}, Every: 5 * time.Minute, read: worldQuakes(client, quakesURL)},
		// Before the ash, so that apps take that for the main source of eruptions.
		{ID: "gvp", Name: volcanoesSource, Kinds: []string{"eruption"}, Every: time.Hour, read: standingEruptions(client, volcanoesURL)},
		{ID: "ash", Name: "Air traffic ash warnings and USGS volcano alerts", Kinds: []string{"eruption"}, Every: 15 * time.Minute, read: ash},
		{ID: "gdacs", Name: "GDACS, the UN and EU disaster alert service", Kinds: []string{"storm", "flood", "drought", "fire"}, Every: time.Hour, read: gdacsEvents(client, gdacsURL)},
		{ID: "swpc", Name: "NOAA Space Weather Prediction Center", Kinds: []string{"solar"}, Every: 10 * time.Minute, read: solarStorms(client, solarURL)},
		{ID: "tsunami", Name: "U.S. Tsunami Warning Centers", Kinds: []string{"tsunami"}, Every: 2 * time.Minute, read: newTsunamiSource(client, tsunamiURL).read},
		{ID: "nuclear", Name: nuclearSourceName, Kinds: []string{"nuclear"}, Every: 2 * time.Minute, read: newNuclearSource(client).read},
		// Floods as well, but that kind has its main source above. Each says for
		// itself whose word it is.
		{ID: "alerts", Name: alertsSource, Kinds: []string{"weather"}, Every: 10 * time.Minute, read: newWeatherSource(client).read},
		{ID: "wmo", Name: warningsSource, Kinds: []string{"weather"}, Every: 10 * time.Minute, read: newWarningSource(client).read},
		{ID: "usnic", Name: "U.S. National Ice Center", Kinds: []string{"iceberg"}, Every: time.Hour, read: icebergs(client, icebergsURL)},
	}, layers: []*worldLayer{
		{ID: "ice", Name: seaIceSource, Every: 3 * time.Hour, read: (&seaIce{client: slow, url: seaIceURL}).read},
		{ID: "currents", Name: currentsSource, Every: 3 * time.Hour, read: (&seaCurrents{client: slow, url: currentsURL}).read},
	}}
	if outages != nil {
		w.sources = append(w.sources, &worldSource{ID: "ris", Name: "RIPE NCC Routing Information Service", Kinds: []string{"outage"}, Every: 5 * time.Minute, read: outages.read})
	}
	return w
}

// Run keeps every source fresh until ctx is cancelled.
func (w *World) Run(ctx context.Context) {
	for _, l := range w.layers {
		go w.runLayer(ctx, l)
	}
	for _, s := range w.sources {
		go func() {
			for {
				wait := s.Every
				if err := w.refresh(ctx, s, time.Now()); err != nil {
					log.Printf("world %s: %v", s.ID, err)
					wait = min(wait, 10*time.Minute)
					if s.ok.IsZero() {
						wait = time.Minute // some take a while to have anything to say
					}
				}
				select {
				case <-ctx.Done():
					return
				case <-time.After(wait):
				}
			}
		}()
	}
}

func (w *World) refresh(ctx context.Context, s *worldSource, now time.Time) error {
	events, err := s.read(ctx, now)
	if err != nil {
		return err
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	s.events, s.ok = events, now
	return nil
}

// worldView is what the endpoint answers with.
type worldView struct {
	Now     time.Time    `json:"now"`
	From    time.Time    `json:"from"`
	Sources []sourceView `json:"sources"`
	Events  []WorldEvent `json:"events"`
	Layers  []layerView  `json:"layers,omitempty"`
}

type sourceView struct {
	ID    string   `json:"id"`
	Name  string   `json:"name"`
	Kinds []string `json:"kinds"`
	// OK is when it last answered; nil before it ever has.
	OK *time.Time `json:"ok"`
}

func (w *World) view(now time.Time) worldView {
	w.mu.RLock()
	defer w.mu.RUnlock()
	from := now.Add(-worldSpan)
	v := worldView{Now: now.UTC(), From: from.UTC(), Events: []WorldEvent{}}
	for _, s := range w.sources {
		view := sourceView{ID: s.ID, Name: s.Name, Kinds: s.Kinds}
		if !s.ok.IsZero() {
			ok := s.ok.UTC()
			view.OK = &ok
		}
		v.Sources = append(v.Sources, view)
		for _, e := range s.events {
			over := e.Till
			if e.Kind == "quake" {
				over = &e.From
			}
			if over == nil || over.After(from) {
				v.Events = append(v.Events, e)
			}
		}
	}
	for _, l := range w.layers {
		if l.file != nil {
			v.Layers = append(v.Layers, layerView{ID: l.ID, Name: l.Name, Day: l.day.UTC(), File: l.fileName()})
		}
	}
	v.Events = withoutDoubles(v.Events)
	slices.SortFunc(v.Events, func(a, b WorldEvent) int { return cmp.Or(a.From.Compare(b.From), strings.Compare(a.ID, b.ID)) })
	return v
}

func (s *Server) getWorld(w http.ResponseWriter, r *http.Request) {
	if s.world == nil {
		httpError(w, http.StatusNotFound, "this server has no worldwide picture")
		return
	}
	writePacked(w, r, s.world.view(time.Now().Truncate(time.Second)))
}

// writePacked answers with v as JSON, packed for whoever can unpack it: lists
// that repeat the same words get to a tenth of their size.
func writePacked(w http.ResponseWriter, r *http.Request, v any) {
	body, err := json.Marshal(v)
	if err != nil {
		httpError(w, http.StatusInternalServerError, "%v", err)
		return
	}
	h := w.Header()
	h.Set("Content-Type", "application/json")
	h.Set("Vary", "Accept-Encoding")
	if strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") {
		var packed bytes.Buffer
		zip := gzip.NewWriter(&packed)
		zip.Write(body)
		zip.Close()
		h.Set("Content-Encoding", "gzip")
		body = packed.Bytes()
	}
	w.Write(body)
}
