package main

// Severe weather in the rest of the world.
//
// More than a hundred national weather services publish their warnings in one
// format, the Common Alerting Protocol, and the World Meteorological
// Organization keeps a list of all that are in force. The list says what and
// how grave, but not where: that is in the file of each warning. A file never
// changes, so each is read once.
//
// They write in their own languages, and Holdfast says it in English: the kind
// of weather is recognised, and named the same everywhere. The United States
// and Canada are left out, as world_weather.go has them first-hand.

import (
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net/http"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	warningIssuersURL = "https://severeweather.wmo.int/json/sources.json"
	warningsURL       = "https://severeweather.wmo.int/json/wmo_all.json"
	warningFilesURL   = "https://severeweather.wmo.int/v2/cap-alerts/"
	warningsPage      = "https://severeweather.wmo.int/"

	warningsSource = "The world's national weather services, through the World Meteorological Organization"

	// How many files are read in one go, and how many of them at a time. There
	// are about two hundred the first time, and then a few in every round. On a
	// day with more, the gravest come first.
	warningFiles   = 400
	warningReaders = 6
)

// warningWord is a word in the name of a warning, and what it is about. Without
// a family it is about something there are no marks for.
type warningWord struct{ words, family, what string }

// warningWords are tried in this order: the first that fits is it. A space
// before a word is where a word has to begin.
var warningWords = []warningWord{
	{"geomagnetic", "", ""},
	{"force wind", "wind", "Wind warning"}, // "hurricane force wind", which is no hurricane
	{"freezing rain", "ice", "Freezing rain warning"},
	{"icing", "", ""}, // on ships and aircraft, or a slippery morning
	{"avalanche|snøskred|aludes", "avalanche", "Avalanche warning"},
	{"typhoon|hurricane|tropical storm|cyclone|huracán|huracan|tormenta tropical|ciclón|ciclon|furacão|taifun|hurrikan", "hurricane", "Tropical storm warning"},
	{"tornado", "tornado", "Tornado warning"},
	{"thunder|lightning|tormenta|orage|trovoada|gewitter|temporale|petir|رعد", "thunder", "Thunderstorm warning"},
	{"storm surge|coastal flood", "flood", "Coastal flooding warning"},
	{"coastal event|coastalevent|costero|high wave|high seas|hazardous seas|marejada|oleaje|أمواج", "sea", "High waves warning"},
	{"flood|inunda|inonda|crecida|hochwasser|banjir|فيضان|سيول", "flood", "Flood warning"},
	{"blizzard|snow|nieve|nevada| neve|neige|schnee|ثلوج|برف", "snow", "Snow warning"},
	{"heat|high temperature|high-temperature|temperaturas máximas|altas temperaturas|canicule|calor|hitze", "heat", "Heat warning"},
	{"fire|incendio|incêndio", "fire", "Fire weather warning"},
	{"light rain|light snow", "", ""},
	{"rain|lluvia|precipita|pluie|chuva|starkregen|hujan|أمطار|امطار|باران", "rain", "Heavy rain warning"},
	{"fog|niebla|nebbia|neblina|brouillard|nebel|ضباب", "", ""},
	{"dust|sandstorm|sand storm|polvo|غبار", "dust", "Dust storm warning"},
	{"cold|low temperature|low-temperature|temperaturas mínimas|bajas temperaturas|grand froid", "cold", "Cold warning"},
	{" wind| gale|near gale|storm-force|gust|viento| vento| vent |sturm| storm|رياح", "wind", "Wind warning"},
}

// warningTypes are the same by the numbers that Europe's services add.
var warningTypes = map[string]string{
	"1": "wind", "2": "snow", "3": "thunder", "5": "heat", "6": "cold", "7": "coastal event", "8": "fire",
	"9": "avalanche", "10": "rain", "12": "flood", "13": "flood",
}

// warningKind is what a warning by that name is about; known is false when no
// word in it is.
func warningKind(name string) (family, what string, known bool) {
	name = " " + strings.ToLower(name) + " "
	for _, w := range warningWords {
		for _, word := range strings.Split(w.words, "|") {
			if strings.Contains(name, word) {
				return w.family, w.what, true
			}
		}
	}
	return "", "", false
}

// capAlert is the file of one warning, as far as a mark needs it.
type capAlert struct {
	Status string `xml:"status"`
	Type   string `xml:"msgType"`
	Infos  []struct {
		Event      string `xml:"event"`
		Urgency    string `xml:"urgency"`
		Expires    string `xml:"expires"`
		Parameters []struct {
			Name  string `xml:"valueName"`
			Value string `xml:"value"`
		} `xml:"parameter"`
		Areas []struct {
			Polygons []string `xml:"polygon"`
			Circles  []string `xml:"circle"`
			Codes    []struct {
				Name  string `xml:"valueName"`
				Value string `xml:"value"`
			} `xml:"geocode"`
		} `xml:"area"`
	} `xml:"info"`
}

// warningFile is what one file said.
type warningFile struct {
	at           [2]float64
	family, what string
	immediate    bool
	until        time.Time // zero when it doesn't say
}

type warningSource struct {
	client               *http.Client
	list, files, issuers string
	// What each file in the list said, by its address.
	known map[string]warningFile
	// When each warning was first seen, by country, kind and place.
	since map[string]time.Time
	// Who issues them, by the first part of the address, and when that was read.
	names   map[string]warningIssuer
	namesAt time.Time
}

// warningIssuer is a weather service.
type warningIssuer struct{ name, url string }

func newWarningSource(client *http.Client) *warningSource {
	return &warningSource{client: client, list: warningsURL, files: warningFilesURL, issuers: warningIssuersURL, known: map[string]warningFile{}, since: map[string]time.Time{}}
}

type listedWarning struct {
	Event   string `json:"event"`
	Sent    string `json:"sent"`
	Expires string `json:"expires"`
	Area    string `json:"areaDesc"`
	Level   int    `json:"s"` // the protocol's severity: 1 minor to 4 extreme
	URL     string `json:"url"`
	CapURL  string `json:"capURL"`

	country country
	sent    time.Time
	until   time.Time
}

func (s *warningSource) read(ctx context.Context, now time.Time) ([]WorldEvent, error) {
	listed, err := s.listed(ctx, now)
	if err != nil {
		return nil, fmt.Errorf("severeweather.wmo.int: %w", err)
	}
	if err := s.readFiles(ctx, listed); err != nil {
		return nil, fmt.Errorf("severeweather.wmo.int: %w", err)
	}
	s.readIssuers(ctx, now)
	var alerts []weatherAlert
	files, since, same := map[string]warningFile{}, map[string]time.Time{}, map[string]int{}
	for _, w := range listed {
		file, ok := s.known[w.URL]
		if !ok {
			continue // with the next round
		}
		files[w.URL] = file
		if !file.until.IsZero() {
			w.until = file.until
		}
		if file.family == "" || w.until.Before(now) {
			continue
		}
		key := "wmo:" + w.country.name + ":" + file.family + ":" + w.Area
		from := w.sent
		if first, ok := s.since[key]; ok && first.Before(from) {
			from = first
		}
		if first, ok := since[key]; !ok || from.Before(first) {
			since[key] = from
		}
		// One for each day, or a new one for every thunderstorm.
		if same[key]++; same[key] > 1 {
			key = fmt.Sprintf("%s#%d", key, same[key])
		}
		issuer := s.issuer(w.URL)
		what := file.what
		if w.maybe() {
			what = strings.Replace(what, "warning", "watch", 1)
		}
		alerts = append(alerts, weatherAlert{
			key: key, name: what, family: file.family, level: warningLevel(w, file), lat: file.at[0], lon: file.at[1],
			regions: []string{w.country.name}, from: from, until: w.until,
			country: w.country.name, source: issuer.name + ", through the World Meteorological Organization", url: issuer.url,
		})
	}
	s.known, s.since = files, since
	return apart(weatherEvents(alerts, now)), nil
}

// apart moves marks that are on about the same spot, as two warnings for the
// same province are, a little to the east of each other: on top of each other
// nobody could tell there are two.
func apart(events []WorldEvent) []WorldEvent {
	for i := range events {
		e := &events[i]
		for slices.ContainsFunc(events[:i], func(o WorldEvent) bool {
			return math.Abs(o.Lat-e.Lat) < 0.5 && math.Abs(math.Remainder(o.Lon-e.Lon, 360)) < 0.5
		}) {
			e.Lon = math.Remainder(e.Lon+1.5, 360)
		}
	}
	return events
}

// warningLevel is by the same rule as in the United States. "Extreme" alone
// isn't the highest: some services say it of every bulletin.
func warningLevel(w listedWarning, f warningFile) int {
	switch {
	case w.maybe():
		return 1
	case f.family == "tornado" || f.family == "hurricane" || w.Level == 4 && f.immediate:
		return 3
	}
	return 2
}

// maybe is whether it says no more than that something could happen.
func (w listedWarning) maybe() bool {
	name := strings.ToLower(w.Event)
	return strings.Contains(name, "watch") || strings.Contains(name, "probability")
}

// listed are the warnings in force that may get a mark, the gravest first.
func (s *warningSource) listed(ctx context.Context, now time.Time) ([]listedWarning, error) {
	var feed struct {
		Items *[]listedWarning `json:"items"`
	}
	if err := fetchFeed(ctx, s.client, s.list, &feed); err != nil {
		return nil, err
	}
	if feed.Items == nil {
		return nil, fmt.Errorf("no list in it")
	}
	var listed []listedWarning
	seen := map[string]bool{}
	for _, w := range *feed.Items {
		if w.URL == "" {
			w.URL = w.CapURL
		}
		code, _, _ := strings.Cut(w.URL, "-")
		code = strings.ToUpper(code)
		if code == "UK" {
			code = "GB"
		}
		// Severe or extreme, as from the United States: the moderate ones are for
		// a windy afternoon, and there are thousands. A warning in two languages
		// is there twice.
		if w.Level < 3 || code == "US" || code == "CA" || seen[w.URL] || strings.Contains(w.URL, "..") {
			continue
		}
		seen[w.URL] = true
		if family, _, known := warningKind(w.Event); known && family == "" {
			continue
		}
		var ok bool
		if w.country, ok = countries[code]; !ok {
			continue
		}
		var err error
		if w.until, err = time.Parse(time.DateTime, w.Expires); err != nil || w.until.Before(now) {
			continue
		}
		if w.sent, err = time.Parse(time.DateTime, w.Sent); err != nil || w.sent.After(now) {
			w.sent = now.UTC().Truncate(time.Second) // some clocks are ahead
		}
		listed = append(listed, w)
	}
	slices.SortStableFunc(listed, func(a, b listedWarning) int { return b.Level - a.Level })
	return listed, nil
}

// errNoWarning is for a file that will be no better next time.
var errNoWarning = errors.New("no warning in it")

// readFiles reads the files that are new, a good number at most. One that
// couldn't be fetched is tried again with the next round. When that goes for
// most of them there is no answer: a calm world would be a wrong one.
func (s *warningSource) readFiles(ctx context.Context, listed []listedWarning) error {
	var todo []listedWarning
	for _, w := range listed {
		if _, ok := s.known[w.URL]; !ok {
			todo = append(todo, w)
		}
	}
	if len(todo) > warningFiles {
		log.Printf("world wmo: %d warnings wait for the next round", len(todo)-warningFiles)
		todo = todo[:warningFiles]
	}
	var (
		mu     sync.Mutex
		wg     sync.WaitGroup
		failed int
		last   error
	)
	next := make(chan listedWarning)
	for range min(warningReaders, len(todo)) {
		wg.Go(func() {
			for w := range next {
				file, err := s.readFile(ctx, w)
				if errors.Is(err, errNoWarning) {
					// The list has it all the same: somewhere in that country.
					file, err = capAlert{Status: "Actual"}.summary(w), nil
				}
				mu.Lock()
				if err != nil {
					failed, last = failed+1, fmt.Errorf("%s: %w", w.URL, err)
				} else {
					s.known[w.URL] = file
				}
				mu.Unlock()
			}
		})
	}
	for _, w := range todo {
		next <- w
	}
	close(next)
	wg.Wait()
	if failed > 0 {
		log.Printf("world wmo: %d of %d warnings not read, the last: %v", failed, len(todo), last)
	}
	if failed > len(listed)/2 {
		return last
	}
	return nil
}

// readIssuers gets the names of the weather services, once a day. Without
// them the marks go by the country.
func (s *warningSource) readIssuers(ctx context.Context, now time.Time) {
	if now.Sub(s.namesAt) < 24*time.Hour {
		return
	}
	var feed struct {
		Sources []struct {
			Source struct {
				ID    string `json:"sourceId"`
				Link  string `json:"metLink"`
				Names []struct {
					Code string `json:"code"`
					Name string `json:"name"`
				} `json:"byLanguage"`
			} `json:"source"`
		} `json:"sources"`
	}
	if err := fetchFeed(ctx, s.client, s.issuers, &feed); err != nil {
		log.Printf("world wmo: who issues them: %v", err)
		return
	}
	names := map[string]warningIssuer{}
	for _, f := range feed.Sources {
		var issuer warningIssuer
		for _, n := range f.Source.Names {
			if issuer.name == "" || n.Code == "en" {
				issuer.name = strings.TrimSpace(n.Name)
			}
		}
		if strings.HasPrefix(f.Source.Link, "https://") || strings.HasPrefix(f.Source.Link, "http://") {
			issuer.url = f.Source.Link
		}
		names[f.Source.ID] = issuer
	}
	s.names, s.namesAt = names, now
}

func (s *warningSource) issuer(url string) warningIssuer {
	id, _, _ := strings.Cut(url, "/")
	issuer := s.names[id]
	if issuer.name == "" {
		issuer.name = "The national weather service"
	}
	if issuer.url == "" {
		issuer.url = warningsPage
	}
	return issuer
}

func (s *warningSource) readFile(ctx context.Context, w listedWarning) (warningFile, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.files+w.URL, nil)
	if err != nil {
		return warningFile{}, err
	}
	req.Header.Set("User-Agent", "holdfast-server")
	resp, err := s.client.Do(req)
	if err != nil {
		return warningFile{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		return warningFile{}, errNoWarning
	}
	if resp.StatusCode != http.StatusOK {
		return warningFile{}, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxFeedBytes))
	if err != nil {
		return warningFile{}, err
	}
	var alert capAlert
	if xml.Unmarshal(body, &alert) != nil {
		return warningFile{}, errNoWarning
	}
	return alert.summary(w), nil
}

// summary is what the file says about where, what and until when.
func (a capAlert) summary(w listedWarning) warningFile {
	var f warningFile
	if a.Status != "Actual" || a.Type == "Cancel" {
		return f // a test, a drill, or over
	}
	// The name in the list may be in one language, and here in English as well.
	names := []string{w.Event}
	var types []string
	for _, info := range a.Infos {
		names = append(names, info.Event)
		f.immediate = f.immediate || info.Urgency == "Immediate"
		for _, p := range info.Parameters {
			if p.Name == "awareness_type" {
				number, _, _ := strings.Cut(p.Value, ";")
				types = append(types, warningTypes[strings.TrimSpace(number)])
			}
		}
		if until, err := time.Parse(time.RFC3339, strings.TrimSpace(info.Expires)); err == nil && until.After(f.until) {
			f.until = until.UTC()
		}
	}
	for _, name := range append(names, types...) {
		var known bool
		if f.family, f.what, known = warningKind(name); known {
			break
		}
	}
	f.at = a.place(w.country)
	return f
}

// place is the middle of the warning's outlines, or of the province it has the
// number of, or else of the country.
func (a capAlert) place(home country) [2]float64 {
	var corners []any
	province := ""
	for _, info := range a.Infos {
		for _, area := range info.Areas {
			for _, outline := range area.Polygons {
				for _, pair := range strings.Fields(outline) {
					if at, ok := latLon(pair); ok {
						corners = append(corners, []any{at[1], at[0]})
					}
				}
			}
			for _, circle := range area.Circles {
				if parts := strings.Fields(circle); len(parts) > 0 {
					if at, ok := latLon(parts[0]); ok {
						corners = append(corners, []any{at[1], at[0]})
					}
				}
			}
			for _, code := range area.Codes {
				if province == "" {
					province = provinceKey(code.Name, code.Value)
				}
			}
		}
	}
	if at, ok := middleOf(map[string]any{"coordinates": corners}); ok {
		return at
	}
	if at, ok := provinceMiddles[province]; ok {
		return at
	}
	return [2]float64{home.lat, home.lon}
}

var latLonPattern = regexp.MustCompile(`^(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)$`)

func latLon(pair string) ([2]float64, bool) {
	m := latLonPattern.FindStringSubmatch(pair)
	if m == nil {
		return [2]float64{}, false
	}
	lat, _ := strconv.ParseFloat(m[1], 64)
	lon, _ := strconv.ParseFloat(m[2], 64)
	return [2]float64{lat, lon}, math.Abs(lat) <= 90 && math.Abs(lon) <= 180
}

// provinceKey is for the two large countries that give no outlines: China has
// the province in the first two digits, and Australia the state in letters.
func provinceKey(name, value string) string {
	switch {
	case name == "CPEAS Geographic Code" && len(value) >= 2:
		return "CN" + value[:2]
	case strings.HasPrefix(name, "AMOC"):
		state, _, _ := strings.Cut(value, "_")
		return "AU" + state
	}
	return ""
}

// provinceMiddles are about where the middles are.
var provinceMiddles = map[string][2]float64{
	"CN11": {40.2, 116.4}, "CN12": {39.3, 117.3}, "CN13": {38.5, 115.5}, "CN14": {37.6, 112.3}, "CN15": {43.5, 113.5},
	"CN21": {41.3, 122.6}, "CN22": {43.7, 126.2}, "CN23": {47.8, 127.8}, "CN31": {31.2, 121.5}, "CN32": {33, 119.5},
	"CN33": {29.1, 120}, "CN34": {31.8, 117.2}, "CN35": {26, 118}, "CN36": {27.6, 115.7}, "CN37": {36.4, 118.3},
	"CN41": {33.9, 113.6}, "CN42": {31, 112.3}, "CN43": {27.6, 111.7}, "CN44": {23.4, 113.4}, "CN45": {23.8, 108.8},
	"CN46": {19.2, 109.8}, "CN50": {30.1, 107.9}, "CN51": {30.6, 102.7}, "CN52": {26.8, 106.9}, "CN53": {25, 101.5},
	"CN54": {31.5, 88.5}, "CN61": {35.2, 108.9}, "CN62": {37.8, 101}, "CN63": {35.7, 96}, "CN64": {37.3, 106.2},
	"CN65":  {41.1, 85.3},
	"AUNSW": {-32.2, 147}, "AUVIC": {-36.9, 144.3}, "AUQLD": {-22.6, 144.5}, "AUSA": {-30, 135.8}, "AUWA": {-25.5, 122.3},
	"AUTAS": {-42, 146.6}, "AUNT": {-19.4, 133.4}, "AUACT": {-35.5, 149},
}
