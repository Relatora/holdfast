package main

// Tsunami warnings on the picture of the world, from the two centres of the
// U.S. Tsunami Warning System: the National one in Alaska, for the coasts of
// North America, and the Pacific one in Hawaii, for the Pacific and the
// Caribbean. The Pacific centre writes to other countries' authorities, and
// they decide what their coasts are told.
//
// Each centre also has a file with its latest message. That file is no good
// for this: on 18 December 2026 a threat for Japan was in it for less than
// two minutes, before a statement that Samoa had nothing to fear. So the
// start is their list of the last forty messages, and the messages it names.

import (
	"cmp"
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"html"
	"io"
	"log"
	"math"
	"net/http"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"
)

const (
	tsunamiURL = "https://www.tsunami.gov"

	// Both centres repeat a message at least every hour or two for as long as
	// it holds. After this long without a word, nobody can say that it does.
	tsunamiSilence = 6 * time.Hour

	// Both centres write about the same earthquake, and correct it later.
	sameQuakeTime    = 4 * time.Minute
	sameQuakeDegrees = 3.0
)

// tsunamiState is what a message says there is.
type tsunamiState string

const (
	tsunamiWarning  tsunamiState = "warning"
	tsunamiThreat   tsunamiState = "threat"
	tsunamiAdvisory tsunamiState = "advisory"
	tsunamiWatch    tsunamiState = "watch"
	tsunamiOpen     tsunamiState = "open" // still being looked into
	tsunamiNone     tsunamiState = ""     // no danger, for these coasts

	// What ends one.
	tsunamiCancelled tsunamiState = "cancelled"
	tsunamiPassed    tsunamiState = "passed"
)

// grave is how much each matters, 0 for no danger.
var grave = map[tsunamiState]int{tsunamiWarning: 5, tsunamiThreat: 4, tsunamiAdvisory: 3, tsunamiWatch: 2, tsunamiOpen: 1}

// tsunamiLevels are the three steps of the picture.
var tsunamiLevels = map[tsunamiState]int{tsunamiWarning: 3, tsunamiThreat: 3, tsunamiAdvisory: 2, tsunamiWatch: 2, tsunamiOpen: 2}

// tsunamiMessage is one message of one centre, for some of its coasts.
type tsunamiMessage struct {
	path string // PHEB/2026/12/18/26352001/2/WEPA40
	// series is the path without its number: later messages of a series
	// replace earlier ones. The other series of the same earthquake are for
	// other coasts, and say nothing about these.
	series   string
	sent     time.Time
	quake    time.Time
	mag      float64
	lat, lon float64
	place    string
	informs  bool // the list itself calls it informational

	state tsunamiState
	says  string // the centre's sentence, or the coasts it is for
}

type tsunamiSource struct {
	client *http.Client
	base   string
	// What was read before: a message never changes, and the list forgets
	// them after forty.
	known map[string]tsunamiMessage
}

func newTsunamiSource(client *http.Client, base string) *tsunamiSource {
	return &tsunamiSource{client: client, base: base, known: map[string]tsunamiMessage{}}
}

func (s *tsunamiSource) read(ctx context.Context, now time.Time) ([]WorldEvent, error) {
	page, err := s.get(ctx, "/php/esri.php?e=t")
	if err != nil {
		return nil, err
	}
	listed, err := tsunamiList(page)
	if err != nil {
		return nil, err
	}
	for _, m := range listed {
		if _, ok := s.known[m.path]; ok || now.Sub(m.sent) > worldSpan {
			continue
		}
		if !m.informs {
			body, err := s.get(ctx, "/events/"+m.path+"/"+strings.SplitN(m.path, "/", 2)[0]+"CAP.xml")
			if err == nil {
				m.state, m.says, err = readTsunamiCAP(body)
			}
			if err != nil {
				// The list has it as more than information, and that is worth
				// more than the details. Asked again next time.
				log.Printf("world tsunami %s: %v", m.path, err)
				m.state = tsunamiThreat
				if strings.HasPrefix(m.path, "PAAQ") {
					m.state = tsunamiWarning
				}
				s.known[m.path] = m
				defer delete(s.known, m.path)
				continue
			}
		}
		s.known[m.path] = m
	}
	var all []tsunamiMessage
	for path, m := range s.known {
		if now.Sub(m.sent) > worldSpan+24*time.Hour {
			delete(s.known, path)
			continue
		}
		all = append(all, m)
	}
	return tsunamiEvents(all, now), nil
}

func (s *tsunamiSource) get(ctx context.Context, path string) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.base+path, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "holdfast-server")
	resp, err := s.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return io.ReadAll(io.LimitReader(resp.Body, 4<<20))
}

// ---- The list ------------------------------------------------------------------

var (
	tsunamiPath = regexp.MustCompile(`\?p=((PHEB|PAAQ)/\d{4}/\d{2}/\d{2}/\w+)/(\d+)/(\w+)"`)
	tsunamiCell = regexp.MustCompile(`(?is)<td[^>]*>(.*?)</td>`)
	htmlTag     = regexp.MustCompile(`(?s)<!--.*?-->|<[^>]*>`)
)

// tsunamiList reads the page with the last messages: when it was sent, when
// the earthquake was, how strong, how deep, where, and what it is about.
func tsunamiList(page []byte) ([]tsunamiMessage, error) {
	var messages []tsunamiMessage
	for _, row := range strings.Split(string(page), "<tr")[1:] {
		path := tsunamiPath.FindStringSubmatch(row)
		if path == nil {
			continue // the heading
		}
		var cells []string
		for _, c := range tsunamiCell.FindAllStringSubmatch(row, -1) {
			text := html.UnescapeString(htmlTag.ReplaceAllString(c[1], " "))
			cells = append(cells, strings.Join(strings.Fields(text), " "))
		}
		m := tsunamiMessage{path: path[1] + "/" + path[3] + "/" + path[4], series: path[1] + "/" + path[4]}
		if len(cells) < 8 {
			return nil, fmt.Errorf("list: %s has %d cells", m.path, len(cells))
		}
		var errs [5]error
		m.sent, errs[0] = time.Parse("01-02-2006 15:04:05", cells[0])
		m.quake, errs[1] = time.Parse("01-02-2006 15:04:05", cells[1])
		m.mag, errs[2] = strconv.ParseFloat(cells[2], 64)
		m.lat, errs[3] = halfDegrees(cells[4], "N", "S")
		m.lon, errs[4] = halfDegrees(cells[5], "E", "W")
		if err := errors.Join(errs[:]...); err != nil {
			return nil, fmt.Errorf("list: %s: %w", m.path, err)
		}
		m.place = placeInWords(cells[6])
		m.informs = strings.Contains(cells[7], "Informational")
		messages = append(messages, m)
	}
	// There are always forty. None would mean that the page has changed, and
	// not that there are no tsunamis.
	if len(messages) == 0 {
		return nil, errors.New("list: no messages in it")
	}
	return messages, nil
}

// halfDegrees reads "147.7° W".
func halfDegrees(text, plus, minus string) (float64, error) {
	number, side, _ := strings.Cut(text, "°")
	n, err := strconv.ParseFloat(strings.TrimSpace(number), 64)
	switch strings.TrimSpace(side) {
	case plus:
	case minus:
		n = -n
	default:
		return 0, fmt.Errorf("%q is not a place", text)
	}
	return n, err
}

// placeInWords turns the Pacific centre's "KURIL ISLANDS" into "Kuril
// Islands". The other centre writes like everybody else.
func placeInWords(text string) string {
	text = strings.Join(strings.Fields(text), " ")
	if text != strings.ToUpper(text) {
		return text
	}
	words := strings.Fields(strings.ToLower(text))
	for i, w := range words {
		if i > 0 && slices.Contains([]string{"of", "the", "and", "miles", "north", "south", "east", "west", "near", "coast"}, w) {
			continue
		}
		r := []rune(w)
		r[0] = unicode.ToUpper(r[0])
		words[i] = string(r)
	}
	return strings.Join(words, " ")
}

// ---- The messages --------------------------------------------------------------

// readTsunamiCAP gives what a message says there is, the gravest part of it
// first, and in what words.
func readTsunamiCAP(body []byte) (tsunamiState, string, error) {
	var alert struct {
		XMLName xml.Name `xml:"alert"`
		Status  string   `xml:"status"`
		Type    string   `xml:"msgType"`
		Info    []struct {
			Event    string   `xml:"event"`
			Headline string   `xml:"headline"`
			Areas    []string `xml:"area>areaDesc"`
		} `xml:"info"`
	}
	if err := xml.Unmarshal(body, &alert); err != nil {
		return "", "", err
	}
	if alert.Status != "Actual" {
		return tsunamiNone, "", nil // the monthly test
	}
	if len(alert.Info) == 0 {
		// How the Pacific centre says that a threat has passed: an update
		// with nothing in it.
		if alert.Type == "Update" || alert.Type == "Cancel" {
			return tsunamiPassed, "", nil
		}
		return "", "", errors.New("nothing in it")
	}
	state, says := tsunamiNone, ""
	for _, info := range alert.Info {
		event := strings.ToLower(info.Event)
		var s tsunamiState
		switch {
		case strings.Contains(event, "cancel"):
			s = tsunamiCancelled
		case strings.Contains(event, "information"):
			s = tsunamiNone
		case strings.Contains(event, "warning"):
			s = tsunamiWarning
		case strings.Contains(event, "advisory"):
			s = tsunamiAdvisory
		case strings.Contains(event, "watch"):
			s = tsunamiWatch
		case strings.Contains(event, "undetermined"):
			s = tsunamiOpen
		case strings.Contains(event, "threat"):
			s = tsunamiThreat
		default:
			return "", "", fmt.Errorf("unknown event %q", info.Event)
		}
		if grave[s] > grave[state] || (state == tsunamiNone && s != tsunamiNone) {
			state, says = s, tsunamiSays(info.Headline, info.Areas)
		}
	}
	return state, says, nil
}

var tsunamiCoasts = regexp.MustCompile(`^[A-Z][A-Z .,'()-]*[A-Z)]\.?$`)

// tsunamiSays is the centre's own sentence, or else the coasts it names.
// Empty when it has neither: some headlines are only a title in capitals.
func tsunamiSays(headline string, areas []string) string {
	headline = strings.Join(strings.Fields(headline), " ")
	if headline != strings.ToUpper(headline) && strings.HasSuffix(headline, ".") {
		return headline
	}
	var coasts []string
	for _, a := range areas {
		a = strings.Join(strings.Fields(a), " ")
		// "JAPAN.", and not " except Alaska".
		if tsunamiCoasts.MatchString(a) {
			coasts = append(coasts, placeInWords(strings.TrimSuffix(a, ".")))
		}
	}
	if len(coasts) == 0 {
		return ""
	}
	return "Coasts named: " + strings.Join(coasts, ", ") + "."
}

// ---- Together -------------------------------------------------------------------

// tsunamiEvents makes one event of all the messages about an earthquake that
// were more than information at some point: at the gravest level that still
// holds anywhere, or over once none does.
func tsunamiEvents(messages []tsunamiMessage, now time.Time) []WorldEvent {
	slices.SortFunc(messages, func(a, b tsunamiMessage) int {
		return cmp.Or(a.sent.Compare(b.sent), strings.Compare(a.path, b.path))
	})
	var quakes [][]tsunamiMessage
	for _, m := range messages {
		i := slices.IndexFunc(quakes, func(q []tsunamiMessage) bool {
			return q[0].quake.Sub(m.quake).Abs() <= sameQuakeTime &&
				math.Abs(q[0].lat-m.lat) <= sameQuakeDegrees && math.Abs(math.Remainder(q[0].lon-m.lon, 360)) <= sameQuakeDegrees
		})
		if i < 0 {
			quakes = append(quakes, []tsunamiMessage{m})
		} else {
			quakes[i] = append(quakes[i], m)
		}
	}
	var events []WorldEvent
	for _, about := range quakes {
		if e, ok := tsunamiEvent(about, now); ok {
			events = append(events, e)
		}
	}
	return events
}

func tsunamiEvent(messages []tsunamiMessage, now time.Time) (WorldEvent, bool) {
	var first *tsunamiMessage // that said more than "no danger"
	var worst tsunamiMessage  // of all time
	latest := map[string]tsunamiMessage{}
	for i, m := range messages {
		if grave[m.state] > 0 && first == nil {
			first = &messages[i]
		}
		if grave[m.state] > grave[worst.state] {
			worst = m
		}
		// Only what was in danger can be over.
		if _, on := latest[m.series]; on || grave[m.state] > 0 {
			latest[m.series] = m
		}
	}
	if first == nil {
		return WorldEvent{}, false
	}
	// The gravest that still holds, and the last word on those that don't.
	var on, last tsunamiMessage
	var over time.Time
	ended := ""
	for _, m := range latest {
		if m.sent.After(last.sent) {
			last = m
		}
		silent := now.Sub(m.sent) > tsunamiSilence
		switch {
		case grave[m.state] > 0 && !silent:
			if grave[m.state] > grave[on.state] || (m.state == on.state && m.sent.After(on.sent)) {
				on = m
			}
		default:
			end, how := m.sent, string(m.state)
			if m.state == tsunamiNone {
				how = string(tsunamiPassed)
			}
			if grave[m.state] > 0 {
				end, how = m.sent.Add(tsunamiSilence), "silent"
			}
			if end.After(over) {
				over, ended = end, how
			}
		}
	}
	quake := messages[len(messages)-1] // the best numbers
	e := WorldEvent{
		ID: "tsunami:" + messages[0].quake.UTC().Format("20060102T1504"), Kind: "tsunami",
		Name: last.place, Lat: quake.lat, Lon: quake.lon,
		From: first.sent, At: last.sent,
		Facts: map[string]any{"magnitude": quake.mag},
		URL:   tsunamiURL + "/?p=" + last.path,
	}
	if grave[on.state] > 0 {
		e.Facts["state"], e.Level, e.Name = string(on.state), tsunamiLevels[on.state], on.place
		e.URL = tsunamiURL + "/?p=" + on.path
		if on.says != "" {
			e.Facts["says"] = on.says
		}
		return e, true
	}
	e.Till, e.Level = &over, tsunamiLevels[worst.state]
	e.Facts["state"], e.Facts["ended"] = string(worst.state), ended
	return e, true
}
