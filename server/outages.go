package main

// Countries that drop off the internet.
//
// ris.go knows which blocks of addresses the large networks can reach, and
// addresses.go which country each belongs to. This file knows how many a
// country usually has, and when it has so many fewer that it is news.
//
// The mistake to avoid is calling a country down when it isn't, and the usual
// cause of that would be this server: a file that didn't come, a neighbour
// that lost its own line, a first day without anything to compare with. In
// each of those it says nothing.
//
// The data is the RIPE NCC's (https://www.ripe.net/ris), which allows
// commercial use as long as it is credited and until it says otherwise. So
// nothing else may come to depend on this.

import (
	"cmp"
	"encoding/json"
	"fmt"
	"math/bits"
	"os"
	"slices"
	"time"
)

const (
	// An outage begins under outageBegins percent of what is usual, and ends
	// at outageEnds. In between it stays what it was.
	outageBegins = 75
	outageEnds   = 90

	// outageRounds is how many times in a row, five minutes apart, it has to
	// be so.
	outageRounds = 2

	// outageMinBlocks leaves out the places with so few addresses that one
	// office moving house looks like a blackout.
	outageMinBlocks = 8

	// outageMinPeers is how many neighbours have to answer.
	outageMinPeers = 5

	// usualSpan is how far back "usual" looks, once an hour; outageForgotten
	// after how long an outage is what is usual now.
	usualSpan       = 7 * 24
	outageForgotten = 30 * 24 * time.Hour
)

// Outage is one country offline, or mostly.
type Outage struct {
	Country string     `json:"country"`
	From    time.Time  `json:"from"`
	Till    *time.Time `json:"till,omitempty"`
	At      time.Time  `json:"at"`
	// Left is the percentage that can still be reached, now or when it ended,
	// and Least the lowest it came to.
	Left  int `json:"left"`
	Least int `json:"least"`
}

// OutageLog is what is usual, and what isn't. It is kept on disk: a server
// that starts again in the middle of an outage still knows what is missing.
type OutageLog struct {
	Judged  time.Time        `json:"judged"`
	Sampled time.Time        `json:"sampled"`
	Usual   map[string][]int `json:"usual"` // once an hour, the oldest first
	Outages []*Outage        `json:"outages"`

	low, high map[string]int // rounds in a row
	since     map[string]time.Time
}

func (l *OutageLog) open(country string) *Outage {
	for _, o := range l.Outages {
		if o.Country == country && o.Till == nil {
			return o
		}
	}
	return nil
}

// Judge takes in how many blocks of each country could be reached at a
// moment, as peers neighbours saw it. It says whether it could tell.
func (l *OutageLog) Judge(at time.Time, blocks map[string]int, peers int) bool {
	if !at.After(l.Judged) || peers < outageMinPeers {
		return false
	}
	if l.low == nil {
		l.low, l.high, l.since = map[string]int{}, map[string]int{}, map[string]time.Time{}
	}
	if l.Usual == nil {
		l.Usual = map[string][]int{}
	}
	share := map[string]int{}
	down := 0
	for code, history := range l.Usual {
		usual := median(history)
		if usual < outageMinBlocks {
			continue
		}
		share[code] = blocks[code] * 100 / usual
		if share[code] < outageBegins && l.open(code) == nil {
			down++
		}
	}
	// The world doesn't end in five minutes: that is our own line.
	if down*4 > len(share) {
		return false
	}

	l.Judged = at
	for code, left := range share {
		o := l.open(code)
		switch {
		case o == nil && left < outageBegins:
			if l.low[code]++; l.low[code] == 1 {
				l.since[code] = at
			}
			if l.low[code] >= outageRounds {
				l.Outages = append(l.Outages, &Outage{Country: code, From: l.since[code], At: at, Left: left, Least: left})
				l.low[code] = 0
			}
		case o == nil:
			l.low[code] = 0
		default:
			o.At, o.Left, o.Least = at, left, min(o.Least, left)
			if left < outageEnds {
				l.high[code] = 0
			} else if l.high[code]++; l.high[code] == 1 {
				l.since[code] = at
			}
			if l.high[code] >= outageRounds {
				ended := l.since[code]
				o.Till = &ended
				l.high[code] = 0
			}
		}
	}
	// So long that it is how things are now.
	for _, o := range l.Outages {
		if o.Till == nil && at.Sub(o.From) > outageForgotten {
			o.Till = &at
			delete(l.Usual, o.Country)
		}
	}
	l.Outages = slices.DeleteFunc(l.Outages, func(o *Outage) bool { return o.Till != nil && at.Sub(*o.Till) > worldSpan })

	if at.Sub(l.Sampled) >= time.Hour {
		l.Sampled = at
		for code, n := range blocks {
			// What is missing now is not what is usual.
			if l.open(code) != nil || l.low[code] > 0 {
				continue
			}
			history := append(l.Usual[code], n)
			l.Usual[code] = history[max(0, len(history)-usualSpan):]
		}
	}
	return true
}

func median(list []int) int {
	if len(list) == 0 {
		return 0
	}
	sorted := slices.Sorted(slices.Values(list))
	return sorted[len(sorted)/2]
}

// Events are the outages as the worldwide picture has them.
func (l *OutageLog) Events() []WorldEvent {
	events := []WorldEvent{}
	for _, o := range l.Outages {
		place, known := countries[o.Country]
		if !known {
			continue
		}
		level := 1
		if o.Least < 25 {
			level = 3
		} else if o.Least < 50 {
			level = 2
		}
		events = append(events, WorldEvent{
			ID: fmt.Sprintf("ris:%s:%d", o.Country, o.From.Unix()), Kind: "outage", Name: place.name,
			Lat: place.lat, Lon: place.lon, Level: level, From: o.From, Till: o.Till, At: o.At,
			Facts: map[string]any{"left": o.Left, "least": o.Least}, URL: risURL,
		})
	}
	slices.SortFunc(events, func(a, b WorldEvent) int { return cmp.Compare(a.ID, b.ID) })
	return events
}

// Save writes the log so that a crash can't leave half of it.
func (l *OutageLog) Save(path string) error {
	raw, err := json.Marshal(l)
	if err != nil {
		return err
	}
	if err := os.WriteFile(path+".new", raw, 0o644); err != nil {
		return err
	}
	return os.Rename(path+".new", path)
}

// LoadOutageLog reads it back; a missing or damaged one starts afresh.
func LoadOutageLog(path string) *OutageLog {
	l := &OutageLog{}
	if raw, err := os.ReadFile(path); err != nil || json.Unmarshal(raw, l) != nil {
		return &OutageLog{}
	}
	return l
}

// look counts what can be reached now.
func look(table *RouteTable, book *AddressBook, fresh func(string) bool) (blocks map[string]int, peers int) {
	up := table.Up(fresh)
	return book.Count(table.Reachable(up)), bits.OnesCount64(up)
}
