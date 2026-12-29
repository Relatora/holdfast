package main

import (
	"context"
	"fmt"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// fakeWarnings is the list of the World Meteorological Organization and the
// files behind it. A file that isn't there is one it has lost.
type fakeWarnings struct {
	list  []string
	files map[string]string
	down  bool // the files, not the list
	asked map[string]int
	count func() // brings asked up to date
}

func (f *fakeWarnings) source(t *testing.T) *warningSource {
	t.Helper()
	f.asked = map[string]int{}
	asked := make(chan string, 1000)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked <- r.URL.Path
		file, ok := f.files[strings.TrimPrefix(r.URL.Path, "/files/")]
		switch {
		case r.URL.Path == "/list":
			fmt.Fprintf(w, `{"items":[%s]}`, strings.Join(f.list, ","))
		case r.URL.Path == "/issuers":
			fmt.Fprint(w, `{"sources":[{"source":{"sourceId":"es-aemet-es","metLink":"https://www.aemet.es","byLanguage":[
				{"code":"es","name":"España: AEMET"},{"code":"en","name":"Spain: State Meteorological Agency"}]}},
				{"source":{"sourceId":"ir-irimo-fa","metLink":"javascript:alert(1)","byLanguage":[]}}]}`)
		case f.down:
			http.Error(w, "busy", http.StatusServiceUnavailable)
		case !ok:
			http.NotFound(w, r)
		default:
			fmt.Fprint(w, file)
		}
	}))
	t.Cleanup(srv.Close)
	t.Cleanup(func() { close(asked) })
	s := newWarningSource(srv.Client())
	s.list, s.files, s.issuers = srv.URL+"/list", srv.URL+"/files/", srv.URL+"/issuers"
	f.count = func() {
		for len(asked) > 0 {
			f.asked[<-asked]++
		}
	}
	return s
}

func listed(url, event string, level int) string {
	return fmt.Sprintf(`{"event":%q,"s":%d,"sent":"2026-12-26 01:00:00","expires":"2026-12-26 12:00:00","areaDesc":%q,"url":%q}`, event, level, url, url)
}

// capFile is a warning in the Common Alerting Protocol.
func capFile(status, kind, event, area string) string {
	return fmt.Sprintf(`<?xml version="1.0" encoding="UTF-8"?><alert xmlns="urn:oasis:names:tc:emergency:cap:1.2"><status>%s</status><msgType>%s</msgType>
		<info><event>%s</event><expires>2026-12-26T18:00:00+02:00</expires><area>%s</area></info></alert>`, status, kind, event, area)
}

func readWarnings(t *testing.T, s *warningSource) map[string]WorldEvent {
	t.Helper()
	events, err := s.read(context.Background(), weatherNow)
	if err != nil {
		t.Fatal(err)
	}
	found := map[string]WorldEvent{}
	for _, e := range events {
		found[fmt.Sprintf("%s, %s", e.Facts["what"], e.Name)] = e
	}
	return found
}

func TestWarningsOfTheWorldGetMarksWhereTheirOutlinesAre(t *testing.T) {
	f := &fakeWarnings{
		list: []string{
			listed("es-aemet-es/1.xml", "Aviso de costeros de nivel naranja", 3),
			listed("es-aemet-es/1.xml", "Severe coastalevent warning", 3), // the same, in English
			listed("es-aemet-es/2.xml", "Aviso de vientos de nivel amarillo", 2),
			listed("fj-met-en/1.xml", "Tropical Cyclone Warning", 4),
			listed("us-noaa-nws-en/1.xml", "Blizzard Warning", 4), // read first-hand
			listed("cn-cma-xx/1.xml", "cold wave", 3),
			listed("cn-cma-xx/2.xml", "Dense fog", 3),
			listed("uk-metoffice-en/lost.xml", "Red wind warning", 4),
			listed("co-ideam-es/1.xml", "Flash flood probability watch", 4),
		},
		files: map[string]string{
			"es-aemet-es/1.xml": capFile("Actual", "Alert", "Aviso de costeros", "<polygon>43,-8 44,-8 44,-7 43,-7</polygon>"),
			"fj-met-en/1.xml":   capFile("Actual", "Update", "Cyclone", "<polygon>-17,179 -17,-179 -19,-179 -19,179</polygon>"),
			"cn-cma-xx/1.xml":   capFile("Actual", "Alert", "cold wave", "<geocode><valueName>CPEAS Geographic Code</valueName><value>652926000000</value></geocode>"),
			"co-ideam-es/1.xml": capFile("Actual", "Alert", "Flood", "<circle>4.5,-74 30</circle>"),
		},
	}
	s := f.source(t)
	got := readWarnings(t, s)
	if len(got) != 5 {
		t.Errorf("%d marks: %v", len(got), got)
	}
	for name, want := range map[string]struct {
		kind     string
		level    int
		lat, lon float64
	}{
		"High waves warning, Spain":    {"weather", 2, 43.5, -7.5},
		"Tropical storm warning, Fiji": {"weather", 3, -18, 180},
		"Cold warning, China":          {"weather", 2, 41.1, 85.3}, // the province
		"Wind warning, United Kingdom": {"weather", 2, 53, -1.6},   // the country
		"Flood watch, Colombia":        {"flood", 1, 4.5, -74},     // may come, or not
	} {
		e, ok := got[name]
		if lon := e.Lon; !ok || e.Kind != want.kind || e.Level != want.level || e.Lat != want.lat || lon != want.lon && lon != want.lon-360 {
			t.Errorf("%s: %+v", name, e)
		}
	}
	spain := got["High waves warning, Spain"]
	if spain.Source != "Spain: State Meteorological Agency, through the World Meteorological Organization" || spain.URL != "https://www.aemet.es" {
		t.Errorf("whose word: %q %q", spain.Source, spain.URL)
	}
	if until := spain.Facts["until"].(time.Time); !until.Equal(time.Date(2026, 12, 26, 16, 0, 0, 0, time.UTC)) {
		t.Errorf("until %v", until)
	}
	readWarnings(t, s)
	f.count()
	for path, n := range f.asked {
		if strings.HasPrefix(path, "/files/") && n != 1 || path == "/issuers" && n != 1 {
			t.Errorf("%s asked for %d times", path, n)
		}
	}
}

func TestTestsDrillsAndCancelledWarningsGetNoMark(t *testing.T) {
	f := &fakeWarnings{
		list: []string{listed("pl-a/1.xml", "Wind", 3), listed("pl-a/2.xml", "Snow", 3), listed("pl-a/3.xml", "Flood", 3)},
		files: map[string]string{
			"pl-a/1.xml": capFile("Test", "Alert", "Wind", ""),
			"pl-a/2.xml": capFile("Exercise", "Alert", "Snow", ""),
			"pl-a/3.xml": capFile("Actual", "Cancel", "Flood", ""),
		},
	}
	if got := readWarnings(t, f.source(t)); len(got) != 0 {
		t.Errorf("marks: %v", got)
	}
}

func TestEachCountryHasItsOwnMarks(t *testing.T) {
	f := &fakeWarnings{list: []string{listed("be-irm-en/1.xml", "Orange warning for wind ", 3), listed("nl-knmi-xx/1.xml", "Severe Wind", 3)}}
	if got := readWarnings(t, f.source(t)); len(got) != 2 {
		t.Errorf("marks: %v", got)
	}
}

// Without the files there would be a calm world, and that would be wrong.
func TestNoFilesIsNoAnswer(t *testing.T) {
	f := &fakeWarnings{list: []string{listed("pl-a/1.xml", "Wind", 3)}, down: true}
	s := f.source(t)
	if events, err := s.read(context.Background(), weatherNow); err == nil {
		t.Errorf("answered %v", events)
	}
	f.down = false
	if got := readWarnings(t, s); len(got) != 1 {
		t.Errorf("not tried again: %v", got)
	}
}

func TestAWarningWithoutAKnownWebsiteLinksToTheList(t *testing.T) {
	f := &fakeWarnings{list: []string{listed("ir-irimo-fa/1.xml", "بارش شدید برف", 3)}}
	e := readWarnings(t, f.source(t))["Snow warning, Iran"]
	if e.URL != warningsPage || !strings.HasPrefix(e.Source, "The national weather service, ") {
		t.Errorf("%+v", e)
	}
}

func TestWarningKinds(t *testing.T) {
	for name, want := range map[string]string{
		"TORMENTAS FUERTES": "thunder", "Aviso de vientos de nivel naranja": "wind", "Viento Zonda": "wind", "Vento": "wind",
		"Altas Temperaturas Extremas": "heat", "Extreme Heat": "heat", "cold wave": "cold", "ColdWave Advisory": "cold",
		"Low temperature": "cold", "violent storm gusts": "wind", "Orange Wind warning": "wind", "gale": "wind",
		"Freezing rain, icing": "ice", "Avalanches": "avalanche", "Riverine Flood": "flood", "RAIN-FLOOD": "flood",
		"Pluie/période humide": "rain", "forest fire": "fire", "Fire Weather": "fire", "Hazardous Seas": "sea",
		"tormenta tropical": "hurricane", "HURACAN": "hurricane", "Ciclone Tropical": "hurricane", "Hurricane Force Wind Warning": "wind",
		"Weather Warning: Snow Storm": "snow", "أمواج مرتفعة": "sea", "lluvia tormenta eléctrica": "thunder",
		"Dense fog": "", "Aviso de nieblas de nivel amarillo": "", "Icing": "", "Light rain": "",
	} {
		if family, _, known := warningKind(name); !known || family != want {
			t.Errorf("%s: %q, known %v", name, family, known)
		}
	}
	if _, _, known := warningKind("Other dangers"); known {
		t.Error("what the other dangers are isn't in the name")
	}
}

func TestTwoWarningsForOneProvinceAreBesideEachOther(t *testing.T) {
	state := "<geocode><valueName>AMOC-AreaCode</valueName><value>NSW_FW001</value></geocode>"
	f := &fakeWarnings{
		// Three of heat: their middle is a hair off.
		list: []string{listed("au-bom-en/1.xml", "Extreme Heat", 3), listed("au-bom-en/3.xml", "Extreme Heat", 3),
			listed("au-bom-en/4.xml", "Extreme Heat", 3), listed("au-bom-en/2.xml", "Fire Weather", 3)},
		files: map[string]string{
			"au-bom-en/1.xml": capFile("Actual", "Alert", "Heat", state),
			"au-bom-en/2.xml": capFile("Actual", "Alert", "Fire", state),
			"au-bom-en/3.xml": capFile("Actual", "Alert", "Heat", state),
			"au-bom-en/4.xml": capFile("Actual", "Alert", "Heat", state),
		},
	}
	got := readWarnings(t, f.source(t))
	heat, fire := got["Heat warning, Australia"], got["Fire weather warning, Australia"]
	if len(got) != 2 || math.Abs(heat.Lat+32.2) > 0.01 || math.Abs(heat.Lon-fire.Lon) < 1 {
		t.Errorf("heat at %v, %v and fire at %v, %v", heat.Lat, heat.Lon, fire.Lat, fire.Lon)
	}
}

func TestWarningsWithTheSameAreaAreAllCounted(t *testing.T) {
	storm := func(url string) string {
		return strings.Replace(listed(url, "Tormentas", 3), `"areaDesc":"`+url+`"`, `"areaDesc":""`, 1)
	}
	f := &fakeWarnings{
		list: []string{storm("ar-smn-es/1.xml"), storm("ar-smn-es/2.xml"), storm("ar-smn-es/3.xml")},
		files: map[string]string{
			"ar-smn-es/1.xml": capFile("Actual", "Alert", "Tormentas", "<polygon>-30,-60 -31,-61</polygon>"),
			"ar-smn-es/2.xml": capFile("Actual", "Alert", "Tormentas", "<polygon>-30,-60 -32,-62</polygon>"),
			"ar-smn-es/3.xml": capFile("Actual", "Alert", "Tormentas", "<polygon>-50,-70 -51,-71</polygon>"),
		},
	}
	events, err := f.source(t).read(context.Background(), weatherNow)
	if err != nil || len(events) != 2 || events[0].Facts["alerts"] != 2 || events[1].Facts["alerts"] != 1 {
		t.Errorf("%v %+v", err, events)
	}
}

func TestOnlyTheGravestWarningsAreAtTheHighestLevel(t *testing.T) {
	bulletin, now := listedWarning{Event: "Lluvia", Level: 4}, listedWarning{Event: "Red wind warning", Level: 4}
	if l := warningLevel(bulletin, warningFile{family: "rain"}); l != 2 {
		t.Errorf("a bulletin for the week: %d", l)
	}
	if l := warningLevel(now, warningFile{family: "wind", immediate: true}); l != 3 {
		t.Errorf("extreme, and at once: %d", l)
	}
	if l := warningLevel(listedWarning{Event: "Typhoon", Level: 3}, warningFile{family: "hurricane"}); l != 3 {
		t.Errorf("a typhoon: %d", l)
	}
}
