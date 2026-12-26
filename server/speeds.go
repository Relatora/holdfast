package main

// How fast the traffic moves, from drivers who share it.
//
// A phone tells how a stretch of road of some hundred metres went: which one,
// which way, and how much of its usual speed was left. When a few different
// people say the same within some minutes, everybody else's road is coloured
// by it.
//
// It is made so that nobody's trip can be read here:
//
//   - A phone sends no name, number or time with it, and each stretch by
//     itself.
//   - To count people and not messages, the address a message came from is
//     needed for a moment. What is kept is a number worked out from it with a
//     secret that belongs to that one stretch and that nobody is told. The
//     same person has another number on every stretch, so the stretches can't
//     be strung together.
//   - It is all in memory, never on a disk or in the log, and forgotten after
//     a quarter of an hour.
//
// And so that making it up is hardly worth it: one address is one voice on a
// stretch however often it speaks, it takes at least two that agree, and what
// comes of it is a colour and some minutes. No route is changed by it.

import (
	"encoding/json"
	"hash/maphash"
	"math"
	"net"
	"net/http"
	"net/netip"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"
)

const (
	// speedLasts is how long what one driver saw counts.
	speedLasts = 15 * time.Minute

	// speedDrivers is how many people have to have been there.
	speedDrivers = 2

	// maxSpeedRoads bounds what is kept, about 100 MB when full. When it is,
	// new stretches wait until old ones have run out.
	maxSpeedRoads = 200_000

	// maxSpeedVoices bounds what is kept of one stretch: more people than that
	// don't change the answer.
	maxSpeedVoices = 50

	// speedsPerMinute is how many stretches one address may report. At
	// motorway speed a driver passes four; the rest of a family, or of a phone
	// company behind the same address, gets some too.
	speedsPerMinute = 40

	// maxPace is the most a stretch can have been faster than usual before it
	// is not believed.
	maxPace = 3

	// slowerThan leaves out what nobody has to be told.
	slowerThan = 0.7
)

var (
	// A square of one degree, by its south-west corner: "43,-83".
	speedSquare = regexp.MustCompile(`^-?\d{1,2},-?\d{1,3}\z`)
	// Which stretch in it, as the app names them (lib/traffic/road_cells.dart).
	speedRoad = regexp.MustCompile(`^[0-9a-z./-]{1,40}\z`)
)

// Speeds is what drivers have said in the last minutes.
type Speeds struct {
	drivers int
	now     func() time.Time

	mu      sync.Mutex
	squares map[string]map[string]*speedStretch
	roads   int
	swept   time.Time

	minute time.Time
	seed   maphash.Seed
	spoken map[uint64]int
}

type speedStretch struct {
	seed   maphash.Seed
	voices []speedVoice
}

type speedVoice struct {
	who  uint64
	pace float64
	at   time.Time
}

// NewSpeeds counts what at least [drivers] different people agree on.
func NewSpeeds(drivers int) *Speeds {
	return &Speeds{drivers: drivers, now: time.Now, squares: map[string]map[string]*speedStretch{}}
}

// Drove is one stretch of road, as somebody just drove it.
type Drove struct {
	In   string  `json:"in"`
	Road string  `json:"road"`
	Pace float64 `json:"pace"` // the speed as a share of the usual one
}

func (d Drove) valid() bool {
	return speedSquare.MatchString(d.In) && speedRoad.MatchString(d.Road) && d.Pace >= 0 && d.Pace <= maxPace
}

// Add takes what somebody at [from] says. False when that address has said
// enough for now, or there is no more room.
func (s *Speeds) Add(from netip.Addr, d Drove) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	s.sweep(now)
	if now.Sub(s.minute) >= time.Minute {
		s.minute, s.seed, s.spoken = now, maphash.MakeSeed(), map[uint64]int{}
	}
	network := oneVoice(from)
	who := maphash.Comparable(s.seed, network)
	if s.spoken[who] >= speedsPerMinute {
		return false
	}
	s.spoken[who]++

	stretch := s.squares[d.In][d.Road]
	if stretch == nil {
		if s.roads >= maxSpeedRoads {
			return false
		}
		if s.squares[d.In] == nil {
			s.squares[d.In] = map[string]*speedStretch{}
		}
		stretch = &speedStretch{seed: maphash.MakeSeed()}
		s.squares[d.In][d.Road] = stretch
		s.roads++
	}
	voice := speedVoice{who: maphash.Comparable(stretch.seed, network), pace: d.Pace, at: now}
	stretch.voices = slices.DeleteFunc(stretch.voices, func(v speedVoice) bool {
		return v.who == voice.who || now.Sub(v.at) >= speedLasts
	})
	if len(stretch.voices) >= maxSpeedVoices {
		stretch.voices = stretch.voices[1:]
	}
	stretch.voices = append(stretch.voices, voice)
	return true
}

// Slow is the stretches of [square] where enough people were slow.
func (s *Speeds) Slow(square string) map[string]float64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	now, slow := s.now(), map[string]float64{}
	for road, stretch := range s.squares[square] {
		var paces []float64
		for _, v := range stretch.voices {
			if now.Sub(v.at) < speedLasts {
				paces = append(paces, v.pace)
			}
		}
		if len(paces) < s.drivers {
			continue
		}
		slices.Sort(paces)
		// The one in the middle, and of two the faster: a single car that
		// stood there proves nothing.
		if pace := paces[len(paces)/2]; pace < slowerThan {
			slow[road] = math.Round(pace*100) / 100
		}
	}
	return slow
}

// sweep forgets what has run out, once a minute.
func (s *Speeds) sweep(now time.Time) {
	if now.Sub(s.swept) < time.Minute {
		return
	}
	s.swept = now
	for square, roads := range s.squares {
		for road, stretch := range roads {
			if last := stretch.voices[len(stretch.voices)-1]; now.Sub(last.at) >= speedLasts {
				delete(roads, road)
				s.roads--
			}
		}
		if len(roads) == 0 {
			delete(s.squares, square)
		}
	}
}

// Run sweeps also when nobody speaks: what has run out is gone, not only
// passed over.
func (s *Speeds) Run(done <-chan struct{}) {
	tick := time.NewTicker(time.Minute)
	defer tick.Stop()
	for {
		select {
		case <-done:
			return
		case <-tick.C:
			s.mu.Lock()
			s.sweep(s.now())
			s.mu.Unlock()
		}
	}
}

// oneVoice is the part of an address that one household or phone has to
// itself. Of the newer kind each has billions, and could be as many people.
func oneVoice(a netip.Addr) netip.Prefix {
	a = a.Unmap()
	bits := 32
	if a.Is6() {
		bits = 64
	}
	p, _ := a.WithZone("").Prefix(bits)
	return p
}

// caller is who a request comes from. Behind a proxy every request comes from
// that, and only then may a header say who asked: anybody can write one.
func (s *Server) caller(r *http.Request) (netip.Addr, bool) {
	from := r.RemoteAddr
	if s.callerHeader != "" {
		from = strings.TrimSpace(r.Header.Get(s.callerHeader))
	} else if host, _, err := net.SplitHostPort(from); err == nil {
		from = host
	}
	a, err := netip.ParseAddr(from)
	return a, err == nil
}

func (s *Server) postSpeeds(w http.ResponseWriter, r *http.Request) {
	if s.speeds == nil {
		httpError(w, http.StatusNotFound, "this server takes no speeds")
		return
	}
	var drove Drove
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&drove); err != nil {
		httpError(w, http.StatusBadRequest, "invalid JSON: %v", err)
		return
	}
	if !drove.valid() {
		httpError(w, http.StatusBadRequest, "in, road and pace are required")
		return
	}
	from, ok := s.caller(r)
	if !ok {
		httpError(w, http.StatusBadRequest, "no telling who this is from")
		return
	}
	if !s.speeds.Add(from, drove) {
		httpError(w, http.StatusTooManyRequests, "that is enough for now")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// maxTrafficSquares is a drive of a day, in squares of one degree.
const maxTrafficSquares = 24

// getTraffic answers for whole squares of one degree, so that asking doesn't
// say which road you are on.
func (s *Server) getTraffic(w http.ResponseWriter, r *http.Request) {
	squares, ok := askedSquares(w, r)
	if !ok {
		return
	}
	slow := map[string]map[string]float64{}
	for _, square := range squares {
		if s.speeds == nil {
			continue
		}
		if roads := s.speeds.Slow(square); len(roads) > 0 {
			slow[square] = roads
		}
	}
	writePacked(w, r, map[string]any{"slow": slow})
}

// askedSquares are those a request names. When it doesn't, the answer has been
// given.
func askedSquares(w http.ResponseWriter, r *http.Request) ([]string, bool) {
	squares := strings.Split(r.URL.Query().Get("in"), "_")
	if len(squares) > maxTrafficSquares {
		httpError(w, http.StatusBadRequest, "at most %d squares", maxTrafficSquares)
		return nil, false
	}
	for _, square := range squares {
		if !speedSquare.MatchString(square) {
			httpError(w, http.StatusBadRequest, "in must be squares such as 43,-83_43,-82")
			return nil, false
		}
	}
	return squares, true
}
