package main

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

var weatherNow = time.Date(2026, 12, 26, 3, 0, 0, 0, time.UTC)

// nwsAlert is an alert as weather.gov writes it: with an outline around lat,
// lon, or with only the name of a zone.
func nwsAlert(id, event, severity, ugc, sent string, lat, lon float64, zone string) string {
	shape := fmt.Sprintf(`{"type":"Polygon","coordinates":[[[%v,%v],[%v,%v],[%v,%v]]]}`, lon-1, lat, lon+1, lat, lon, lat)
	zones := ""
	if zone != "" {
		shape, zones = "null", fmt.Sprintf(`"https://api.weather.gov/zones/%s"`, zone)
	}
	return fmt.Sprintf(`{"geometry":%s,"properties":{"id":"urn:%s:%s","event":%q,"severity":%q,"urgency":"Expected","messageType":"Update",
		"sent":%q,"expires":"2026-12-26T12:00:00Z","ends":null,"affectedZones":[%s],"geocode":{"UGC":[%q]},
		"parameters":{"VTEC":["/O.CON.KXXX.%s.W.0001.000000T0000Z-000000T0000Z/"]}}}`,
		shape, id, sent, event, severity, sent, zones, ugc, id)
}

func canadaAlert(place, kind, name, colour, status, province string, lat, lon float64) string {
	return fmt.Sprintf(`{"geometry":{"type":"Polygon","coordinates":[[[%v,%v]]]},"properties":{"alert_code":"X","alert_type":%q,"alert_name_en":%q,
		"risk_colour_en":%q,"status_en":%q,"feature_id":%q,"province":%q,"publication_datetime":"2026-12-26T01:00:00Z",
		"expiration_datetime":"2026-12-26T12:00:00Z","event_end_datetime":"2026-12-27T00:00:00Z"}}`, lon, lat, kind, name, colour, status, place, province)
}

type fakeWeather struct {
	american, canadian []string
	zones              map[string]string
	zoneAsked          int
	page               int // how many Canada gives at once
}

func (f *fakeWeather) source(t *testing.T) *weatherSource {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/alerts":
			fmt.Fprintf(w, `{"features":[%s]}`, strings.Join(f.american, ","))
		case r.URL.Path == "/canada":
			var start int
			fmt.Sscan(r.URL.Query().Get("offset"), &start)
			end := len(f.canadian)
			if f.page > 0 {
				end = min(end, start+f.page)
			}
			fmt.Fprintf(w, `{"numberMatched":%d,"features":[%s]}`, len(f.canadian), strings.Join(f.canadian[start:end], ","))
		default:
			f.zoneAsked++
			shape, ok := f.zones[strings.TrimPrefix(r.URL.Path, "/zones/")]
			if !ok {
				http.NotFound(w, r)
				return
			}
			fmt.Fprintf(w, `{"geometry":%s}`, shape)
		}
	}))
	t.Cleanup(srv.Close)
	s := newWeatherSource(srv.Client())
	s.nws, s.zones, s.canada = srv.URL+"/alerts", srv.URL+"/zones/", srv.URL+"/canada?f=json"
	return s
}

func TestWeatherNearEachOtherIsOneMarkAcrossTheBorder(t *testing.T) {
	f := &fakeWeather{
		american: []string{
			nwsAlert("HW", "High Wind Warning", "Severe", "NYZ001", "2026-12-26T02:00:00Z", 44, -76, ""),
			nwsAlert("FL", "Flood Warning", "Severe", "NYC001", "2026-12-26T02:00:00Z", 44, -76, ""),
			nwsAlert("FZ", "Freeze Warning", "Severe", "FLZ001", "2026-12-26T02:00:00Z", 28, -82, ""),
			nwsAlert("CA", "Child Abduction Emergency", "Severe", "NYC001", "2026-12-26T02:00:00Z", 44, -76, ""),
		},
		canadian: []string{
			canadaAlert("a", "warning", "wind warning", "yellow", "issued", "ON", 45, -77),
			canadaAlert("b", "warning", "wind warning", "yellow", "ended", "ON", 45, -77),
			canadaAlert("c", "statement", "special weather statement", "None", "issued", "ON", 45, -77),
			canadaAlert("d", "warning", "wind warning", "yellow", "issued", "BC", 53, -132),
			canadaAlert("e", "warning", "blizzard warning", "red", "issued", "NU", 64, -83),
		},
	}
	events, err := f.source(t).read(context.Background(), weatherNow)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]WorldEvent{}
	for _, e := range events {
		got[fmt.Sprintf("%s/%s", e.Kind, e.Name)] = e
	}
	if len(events) != 4 {
		t.Errorf("got %d marks, want 4: %+v", len(events), events)
	}
	both := got["weather/New York, Ontario"]
	if both.Level != 2 || both.Facts["what"] != "High wind warning" || both.Facts["alerts"] != 2 || both.Lat != 44.5 || both.Lon != -76.5 {
		t.Errorf("wind = %+v, want both sides of the border at the graver level", both)
	}
	if e := got["flood/New York"]; e.Level != 1 || e.Source != alertsSource {
		t.Errorf("flood = %+v, want it among the floods, with its own source", e)
	}
	if e := got["weather/Nunavut"]; e.Level != 3 || !strings.Contains(e.URL, "weather.gc.ca") {
		t.Errorf("a red alert = %+v, want level 3", e)
	}
}

func TestWeatherZonesAreLookedUpOnce(t *testing.T) {
	f := &fakeWeather{
		american: []string{nwsAlert("SR", "Storm Warning", "Severe", "PKZ1", "2026-12-26T02:00:00Z", 0, 0, "forecast/PKZ1")},
		// Across the date line, and in a shape of shapes.
		zones: map[string]string{"forecast/PKZ1": `{"type":"GeometryCollection","geometries":[{"type":"Polygon","coordinates":[[[179,52],[-179,52],[-177,52]]]}]}`},
	}
	s := f.source(t)
	for range 2 {
		events, err := s.read(context.Background(), weatherNow)
		if err != nil || len(events) != 1 {
			t.Fatalf("got %+v, %v", events, err)
		}
		if e := events[0]; e.Name != "Alaskan waters" || e.Lat != 52 || e.Lon != -179 {
			t.Errorf("mark = %+v, want it on the date line", e)
		}
	}
	if f.zoneAsked != 1 {
		t.Errorf("asked %d times, want once", f.zoneAsked)
	}
	f.american[0] = strings.ReplaceAll(f.american[0], "PKZ1", "PKZ2")
	if events, err := s.read(context.Background(), weatherNow); err == nil {
		t.Errorf("got %+v, want an error: a warning can't just be left out", events)
	}
}

// In December every alert without an outline is for forecast zones. In spring
// and summer they aren't.
func TestWeatherAlertsForCountiesAndFireZonesAreFound(t *testing.T) {
	square := func(lat, lon float64) string {
		return fmt.Sprintf(`{"type":"Polygon","coordinates":[[[%v,%v]]]}`, lon, lat)
	}
	f := &fakeWeather{
		american: []string{
			nwsAlert("TO", "Tornado Watch", "Extreme", "OKC109", "2026-12-26T02:00:00Z", 0, 0, "county/OKC109"),
			nwsAlert("FW", "Red Flag Warning", "Severe", "TXZ001", "2026-12-26T02:00:00Z", 0, 0, "fire/TXZ001"),
			// The second of these is the middle one, and isn't there.
			nwsAlert("SV", "Severe Thunderstorm Watch", "Severe", "KSC001", "2026-12-26T02:00:00Z", 0, 0,
				`county/KSC001","https://api.weather.gov/zones/county/KSC999`),
		},
		zones: map[string]string{"county/OKC109": square(35, -97), "fire/TXZ001": square(36, -102), "county/KSC001": square(38, -95)},
	}
	events, err := f.source(t).read(context.Background(), weatherNow)
	if err != nil || len(events) != 3 {
		t.Fatalf("got %+v, %v, want all three", events, err)
	}
	got := map[string]float64{}
	for _, e := range events {
		got[e.Name] = e.Lat
	}
	if got["Oklahoma"] != 35 || got["Texas"] != 36 || got["Kansas"] != 38 {
		t.Errorf("got %v", got)
	}
}

func TestAWeatherAlertBeganWhenItWasFirstSeen(t *testing.T) {
	f := &fakeWeather{american: []string{nwsAlert("HW", "High Wind Warning", "Severe", "NYZ001", "2026-12-26T01:00:00Z", 44, -76, "")}}
	s := f.source(t)
	first, _ := s.read(context.Background(), weatherNow)
	f.american[0] = nwsAlert("HW", "High Wind Warning", "Severe", "NYZ001", "2026-12-26T02:30:00Z", 44, -76, "")
	then, err := s.read(context.Background(), weatherNow)
	if err != nil || then[0].ID != first[0].ID || !then[0].From.Equal(time.Date(2026, 12, 26, 1, 0, 0, 0, time.UTC)) {
		t.Errorf("got %+v, %v, want the same mark since 01:00", then, err)
	}
}

func TestCanadasAlertsAreReadToTheLastPage(t *testing.T) {
	f := &fakeWeather{page: 2}
	for i := range 5 {
		f.canadian = append(f.canadian, canadaAlert(fmt.Sprint(i), "warning", "blizzard warning", "orange", "issued", "NU", 60, -90+float64(i)*10))
	}
	events, err := f.source(t).read(context.Background(), weatherNow)
	if err != nil || len(events) != 5 {
		t.Errorf("got %d marks, %v, want 5", len(events), err)
	}
}

func TestWeatherWithoutBothCountriesIsNoAnswer(t *testing.T) {
	for _, gone := range []string{"/alerts", "/canada"} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path == gone {
				fmt.Fprint(w, `{"title":"Service unavailable"}`)
				return
			}
			fmt.Fprint(w, `{"numberMatched":0,"features":[]}`)
		}))
		s := newWeatherSource(srv.Client())
		s.nws, s.canada = srv.URL+"/alerts", srv.URL+"/canada?f=json"
		if events, err := s.read(context.Background(), weatherNow); err == nil {
			t.Errorf("without %s: got %+v, want an error", gone, events)
		}
		srv.Close()
	}
}

func TestWeatherFamilies(t *testing.T) {
	for name, want := range map[string]string{
		"Tornado Watch": "tornado", "Hurricane Force Wind Warning": "wind", "Hurricane Warning": "hurricane",
		"Severe Thunderstorm Warning": "thunder", "Storm Surge Warning": "flood", "Flash Flood Warning": "flood",
		"freezing rain warning": "snow", "Heavy Freezing Spray Warning": "", "Freeze Watch": "", "snow squall warning": "snow",
		"Extreme Heat Warning": "heat", "Extreme Cold Warning": "cold", "Red Flag Warning": "fire", "Storm Warning": "wind",
		"Tsunami Warning": "", "911 Telephone Outage": "", "Law Enforcement Warning": "", "fog advisory": "", "rainfall warning": "rain",
	} {
		if got := weatherFamily(name); got != want {
			t.Errorf("%s is %q, want %q", name, got, want)
		}
	}
}
