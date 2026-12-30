package main

// What there is around the poles, where nobody warns about anything because
// nobody lives there: the large icebergs, and the volcanoes that have been
// erupting for years. Mount Erebus on Antarctica is one of those, with a lake
// of lava since 1972, and sends up too little ash for the warnings to
// aircraft that the other eruptions come from.
//
// The ice on the sea itself is no event but a layer: see sea_ice.go.

import (
	"bytes"
	"context"
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const (
	icebergsURL  = "https://usicecenter.gov/File/DownloadCurrent?pId=134"
	icebergsPage = "https://usicecenter.gov/Products/AntarcIcebergs"

	volcanoesURL = "https://webservices.volcano.si.edu/geoserver/GVP-VOTW/ows?service=WFS&version=1.0.0&request=GetFeature" +
		"&typeName=GVP-VOTW:E3WebApp_Eruptions1960&outputFormat=application/json&CQL_FILTER=ContinuingEruption='True'"
	volcanoPage = "https://volcano.si.edu/volcano.cfm?vn="

	volcanoesSource = "Smithsonian Institution, Global Volcanism Program"

	// The table of icebergs comes out every week. One that isn't in it for
	// this long has drifted who knows where.
	icebergKept = 30 * 24 * time.Hour

	// Nobody knows from the table when an iceberg broke off. Far enough back
	// to be there in the whole picture.
	icebergSince = 60 * 24 * time.Hour

	nauticalMile = 1.852 // km
)

// fetchBytes reads the whole of a file that isn't JSON.
func fetchBytes(ctx context.Context, client *http.Client, url string) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "holdfast-server")
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxFeedBytes+1))
	if err == nil && len(body) > maxFeedBytes {
		err = errors.New("too large")
	}
	return body, err
}

// icebergs reads the U.S. National Ice Center's table. It names those of
// Antarctica that are at least 10 nautical miles long or 20 square nautical
// miles large, and no others.
func icebergs(client *http.Client, url string) func(context.Context, time.Time) ([]WorldEvent, error) {
	return func(ctx context.Context, now time.Time) ([]WorldEvent, error) {
		body, err := fetchBytes(ctx, client, url)
		if err != nil {
			return nil, err
		}
		rows, err := csv.NewReader(bytes.NewReader(bytes.TrimPrefix(body, []byte("\ufeff")))).ReadAll()
		if err != nil {
			return nil, err
		}
		if len(rows) == 0 {
			return nil, errors.New("an empty table")
		}
		column := map[string]int{}
		for i, name := range rows[0] {
			column[strings.TrimSpace(name)] = i
		}
		for _, name := range []string{"Iceberg", "Length (NM)", "Width (NM)", "Latitude", "Longitude", "Area (sqKM)", "Last Update"} {
			if _, ok := column[name]; !ok {
				return nil, fmt.Errorf("no column %q", name)
			}
		}
		var events []WorldEvent
		for _, row := range rows[1:] {
			number := func(name string) float64 {
				n, err := strconv.ParseFloat(strings.TrimSpace(row[column[name]]), 64)
				if err != nil {
					return math.NaN()
				}
				return n
			}
			name := strings.ToUpper(strings.TrimSpace(row[column["Iceberg"]]))
			lat, lon := number("Latitude"), number("Longitude")
			seen, err := time.Parse("1/2/2006", strings.TrimSpace(row[column["Last Update"]]))
			// Not a number fails both.
			if name == "" || err != nil || !(math.Abs(lat) <= 90 && math.Abs(lon) <= 180) {
				continue
			}
			if now.Sub(seen) > icebergKept || seen.After(now.Add(24*time.Hour)) {
				continue
			}
			e := WorldEvent{
				ID: "usnic:" + name, Kind: "iceberg", Name: name, Lat: lat, Lon: lon, Level: 1,
				From: seen.Add(-icebergSince), At: seen, Facts: map[string]any{}, URL: icebergsPage,
			}
			if long, wide := number("Length (NM)"), number("Width (NM)"); long > 0 && wide > 0 {
				e.Facts["longKm"], e.Facts["wideKm"] = math.Round(long*nauticalMile), math.Round(wide*nauticalMile)
			}
			if area := number("Area (sqKM)"); area > 0 {
				e.Facts["areaKm2"] = math.Round(area)
				if area >= 1000 {
					e.Level = 2
				}
			}
			events = append(events, e)
		}
		// There have always been some. None means the table has changed, or
		// has not been kept up.
		if len(events) == 0 {
			return nil, errors.New("nothing recent in it")
		}
		return events, nil
	}
}

// standingEruptions reads which volcanoes have been erupting for months or
// for years, with pauses of no more than three months. The Smithsonian goes
// through the reports by hand, some weeks behind: this is for what is always
// there, not for what is new.
//
// They are not passed on to phones as reports, as the eruptions with ash are.
// Nothing about them is news to anybody nearby.
func standingEruptions(client *http.Client, url string) func(context.Context, time.Time) ([]WorldEvent, error) {
	return func(ctx context.Context, now time.Time) ([]WorldEvent, error) {
		var list struct {
			Features []struct {
				Properties struct {
					Number int      `json:"VolcanoNumber"`
					Name   string   `json:"VolcanoName"`
					Lat    *float64 `json:"LatitudeDecimal"`
					Lon    *float64 `json:"LongitudeDecimal"`
					Year   int      `json:"StartDateYear"`
					Month  int      `json:"StartDateMonth"` // 0 for not known
					Day    int      `json:"StartDateDay"`
					Known  string   `json:"EndDate"` // the last day it is known to have gone on
				} `json:"properties"`
			} `json:"features"`
		}
		if err := fetchFeed(ctx, client, url, &list); err != nil {
			return nil, err
		}
		var events []WorldEvent
		for _, f := range list.Features {
			p := f.Properties
			known, err := time.Parse("20060102", p.Known)
			if err != nil || p.Name == "" || p.Lat == nil || p.Lon == nil || now.Sub(known) > 365*24*time.Hour {
				continue
			}
			from := time.Date(max(p.Year, 1), time.Month(max(p.Month, 1)), max(p.Day, 1), 0, 0, 0, 0, time.UTC)
			events = append(events, WorldEvent{
				ID: fmt.Sprintf("gvp:%d", p.Number), Kind: "eruption", Name: plainOrder(p.Name), Lat: *p.Lat, Lon: *p.Lon, Level: 1,
				From: from, At: known, Facts: map[string]any{"sinceYear": from.Year()},
				URL: volcanoPage + strconv.Itoa(p.Number), Source: volcanoesSource,
			})
		}
		if len(events) == 0 {
			return nil, errors.New("nothing recent in it")
		}
		return events, nil
	}
}

// plainOrder turns "Lengai, Ol Doinyo" round, as in a sentence.
func plainOrder(name string) string {
	last, first, found := strings.Cut(name, ", ")
	if !found {
		return name
	}
	return first + " " + last
}

// isStanding is whether an eruption is one of standingEruptions.
func isStanding(e WorldEvent) bool { return e.Kind == "eruption" && e.Facts["sinceYear"] != nil }

// withoutDoubles leaves out a volcano that has been erupting for years while
// there is fresher word on the same one. The two lists don't always call it
// by the same name. Where the fresher word was that it is over, the long one
// goes on from there, so that a replay of the week has one mark at a time.
func withoutDoubles(events []WorldEvent) []WorldEvent {
	const same = 0.3 // degrees
	var fresh []WorldEvent
	for _, e := range events {
		if e.Kind == "eruption" && !isStanding(e) {
			fresh = append(fresh, e)
		}
	}
	kept := events[:0]
	for _, e := range events {
		double := false
		if isStanding(e) {
			for _, f := range fresh {
				across := math.Abs(math.Mod(e.Lon-f.Lon+540, 360) - 180)
				if math.Abs(e.Lat-f.Lat) >= same || across >= same {
					continue
				}
				if f.Till == nil {
					double = true
				} else if f.Till.After(e.From) {
					e.From = *f.Till
				}
			}
		}
		if !double {
			kept = append(kept, e)
		}
	}
	return kept
}
