package main

// How the sea flows, as a layer of the picture of the world (see
// world_layers.go).
//
// NOAA works it out every day for the whole world from how high satellites
// find the surface of the sea to be (geostrophic currents). So it is what the
// great currents did a day or two ago. It holds no tides, nothing of what the
// wind adds at the surface, and nothing close to a coast: good for planning a
// crossing, and no help in a harbour mouth.
//
// It becomes a small picture in which the colours are numbers, as an app on a
// phone reads a picture without any help.

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"image"
	"image/color"
	"math"
	"net/http"
	"time"
)

const (
	// Every other cell of a quarter of a degree, from the one at 89.875 south
	// and 179.875 west. In one request, so that both halves are of the same day.
	currentsURL = "https://coastwatch.noaa.gov/erddap/griddap/noaacwBLENDEDNRTcurrentsDaily.dods" +
		"?u_current%5B(last)%5D%5B(-89.875):2:(89.875)%5D%5B(-179.875):2:(179.875)%5D" +
		",v_current%5B(last)%5D%5B(-89.875):2:(89.875)%5D%5B(-179.875):2:(179.875)%5D"
	currentsSource = "NOAA CoastWatch, from satellite measurements"

	currentsWide, currentsHigh = 720, 360

	// The fastest that fits in the picture, in metres a second. The Gulf Stream
	// does 2.5 at its best; what is above is drawn as this.
	fastestCurrent = 3.0
)

// seaCurrents reads the newest day there is.
type seaCurrents struct {
	client *http.Client
	url    string
	last   time.Time
}

func (s *seaCurrents) read(ctx context.Context, now time.Time) (time.Time, image.Image, error) {
	body, err := fetchBytes(ctx, s.client, s.url)
	if err != nil {
		return time.Time{}, nil, err
	}
	day, east, north, err := readCurrents(body)
	if err != nil {
		return time.Time{}, nil, err
	}
	if day.After(now.Add(24 * time.Hour)) {
		return time.Time{}, nil, fmt.Errorf("from the future: %s", day)
	}
	if day.Equal(s.last) {
		return time.Time{}, nil, nil
	}
	img := image.NewNRGBA(image.Rect(0, 0, currentsWide, currentsHigh))
	known := 0
	for i := range east {
		// The rows come from the south up.
		x, y := i%currentsWide, currentsHigh-1-i/currentsWide
		if !flows(east[i]) || !flows(north[i]) {
			img.SetNRGBA(x, y, color.NRGBA{A: 255})
			continue
		}
		known++
		img.SetNRGBA(x, y, color.NRGBA{R: flowByte(east[i]), G: flowByte(north[i]), B: 255, A: 255})
	}
	// More than half of the world is open sea.
	if known < len(east)/4 {
		return time.Time{}, nil, errors.New("hardly any sea in it")
	}
	s.last = day
	return day, img, nil
}

// flows tells a speed from what stands for land and for not knowing.
func flows(v float64) bool { return math.Abs(v) < 20 } // not a number fails it

// flowByte is a speed as a colour: 128 is still, 255 the fastest one way and 1
// the other. By its root, as most of the sea is slow and must differ too.
func flowByte(v float64) uint8 {
	part := math.Sqrt(min(math.Abs(v), fastestCurrent) / fastestCurrent)
	return uint8(math.Round(128 + math.Copysign(part, v)*127))
}

// readCurrents reads an answer in the binary form of OPeNDAP: a description
// in words, and then for each of the two the numbers, the time, the latitudes
// and the longitudes, each with its length in front twice.
func readCurrents(b []byte) (day time.Time, east, north []float64, err error) {
	start := []byte("\nData:\n")
	at := bytes.Index(b, start)
	if at < 0 {
		return day, nil, nil, errors.New("not an answer as expected")
	}
	b = b[at+len(start):]
	numbers := func(count, size int) []float64 {
		if err != nil {
			return nil
		}
		if len(b) < 8+count*size || int(binary.BigEndian.Uint32(b)) != count || int(binary.BigEndian.Uint32(b[4:])) != count {
			err = errors.New("another grid than expected")
			return nil
		}
		out := make([]float64, count)
		for i := range out {
			if size == 8 {
				out[i] = math.Float64frombits(binary.BigEndian.Uint64(b[8+i*8:]))
			} else {
				out[i] = float64(math.Float32frombits(binary.BigEndian.Uint32(b[8+i*4:])))
			}
		}
		b = b[8+count*size:]
		return out
	}
	grid := func() []float64 {
		speeds := numbers(currentsWide*currentsHigh, 8)
		when, lats, lons := numbers(1, 8), numbers(currentsHigh, 4), numbers(currentsWide, 4)
		if err != nil {
			return nil
		}
		if lats[0] > -89 || lats[currentsHigh-1] < 89 || lons[0] > -179 || lons[currentsWide-1] < 179 {
			err = errors.New("another part of the world than expected")
			return nil
		}
		day = time.Unix(int64(when[0]), 0).UTC()
		return speeds
	}
	east = grid()
	north = grid()
	return day, east, north, err
}
