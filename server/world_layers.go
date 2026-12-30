package main

// What covers a part of the world and has no one place: a layer, laid over
// the globe under everything that is going on.
//
// A layer is a picture of the whole world, made once a day or so. It doesn't
// go with the events, which every phone asks for every five minutes. Those
// only say which file is the newest, and a phone gets each file once.

import (
	"bytes"
	"context"
	"image"
	"image/png"
	"log"
	"net/http"
	"time"
)

// worldLayer is one of them, and where it comes from.
type worldLayer struct {
	ID, Name string
	Every    time.Duration
	// read makes the newest there is, and the day it is of. No picture means
	// there is nothing newer than last time.
	read func(ctx context.Context, now time.Time) (time.Time, image.Image, error)

	day  time.Time
	file []byte
}

type layerView struct {
	ID   string `json:"id"`
	Name string `json:"name"` // whose word it is
	// Day is what it shows, which is a day or two ago.
	Day time.Time `json:"day"`
	// File is what to ask for under /v1/world/layers/. It never changes.
	File string `json:"file"`
}

func (l *worldLayer) fileName() string {
	return l.ID + "-" + l.day.UTC().Format("20060102-15") + ".png"
}

// runLayer keeps one layer fresh until ctx is cancelled.
func (w *World) runLayer(ctx context.Context, l *worldLayer) {
	for {
		wait := l.Every
		if err := w.refreshLayer(ctx, l, time.Now()); err != nil {
			log.Printf("world %s: %v", l.ID, err)
			wait = l.retryAfter()
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(wait):
		}
	}
}

// layerPatience is how long a layer's file may take. NOAA's four megabytes of
// currents come in ten seconds or in two minutes, and nobody waits for them.
const layerPatience = 5 * time.Minute

// retryAfter is how long to wait after a layer couldn't be read: not long
// while there is nothing to show at all.
func (l *worldLayer) retryAfter() time.Duration {
	if l.file == nil {
		return min(l.Every, 2*time.Minute)
	}
	return min(l.Every, 20*time.Minute)
}

func (w *World) refreshLayer(ctx context.Context, l *worldLayer, now time.Time) error {
	day, img, err := l.read(ctx, now)
	if err != nil || img == nil {
		return err
	}
	var file bytes.Buffer
	if err := (&png.Encoder{CompressionLevel: png.BestCompression}).Encode(&file, img); err != nil {
		return err
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	l.day, l.file = day, file.Bytes()
	return nil
}

func (s *Server) getWorldLayer(w http.ResponseWriter, r *http.Request) {
	if s.world != nil {
		if file := s.world.layerFile(r.PathValue("file")); file != nil {
			w.Header().Set("Content-Type", "image/png")
			w.Header().Set("Cache-Control", "public, max-age=604800, immutable")
			w.Write(file)
			return
		}
	}
	httpError(w, http.StatusNotFound, "no such layer")
}

// layerFile is the newest file of a layer, by its name, or nil.
func (w *World) layerFile(name string) []byte {
	w.mu.RLock()
	defer w.mu.RUnlock()
	for _, l := range w.layers {
		if l.file != nil && l.fileName() == name {
			return l.file
		}
	}
	return nil
}
