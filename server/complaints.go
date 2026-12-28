package main

// What people say is wrong with somebody's report.
//
// A complaint is for whoever runs the server, and for nobody else: it isn't
// an event, no phone ever gets it, and it takes nothing off a map. Otherwise a
// few people could clear away a true warning by complaining about it.
//
// They are kept in one file, a line of JSON each, which `server complaints`
// prints with the reports most complained about first. The address a complaint
// came from is only used to count, and isn't written down.

import (
	"bufio"
	"cmp"
	"encoding/json"
	"errors"
	"fmt"
	"hash/maphash"
	"io"
	"io/fs"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode"
)

const (
	// maxComplaint is the most one may weigh, and maxSaid any part of it. The
	// app cuts what it quotes to a good deal less: the person complained about
	// wrote it, and mustn't get out of it by making it too long.
	maxComplaint = 32 << 10
	maxSaid      = 4 << 10

	// maxComplaints bounds the file, at a few hundred bytes each. When it is
	// full, or all of it has been dealt with, move the file away and start the
	// server again.
	maxComplaints = 20_000

	// complaintsPerHour is how many one address may make.
	complaintsPerHour = 20
)

// complaintReasons are the app's (lib/people/complaints.dart).
var complaintReasons = []string{"untrue", "abuse", "private", "spam", "other"}

// Complaint is what one person says about one report or reading.
type Complaint struct {
	ID     string    `json:"id"`
	About  string    `json:"about"`  // the report
	Person string    `json:"person"` // who made that
	Kind   string    `json:"kind"`   // what it says it is, as the app showed it
	Words  string    `json:"words"`  // what it says, as the app showed it
	Reason string    `json:"reason"`
	Note   string    `json:"note"`
	By     string    `json:"by"`
	At     time.Time `json:"at"`
}

func (c Complaint) valid() bool {
	for _, id := range []string{c.ID, c.About, c.Person, c.By} {
		if id == "" || len(id) > maxSaid {
			return false
		}
	}
	return len(c.Kind) <= maxSaid && len(c.Words) <= maxSaid && len(c.Note) <= maxSaid &&
		!c.At.IsZero() && slices.Contains(complaintReasons, c.Reason)
}

// voice is one person's say about one report, which counts once.
func (c Complaint) voice() string { return c.By + "\n" + c.About }

var (
	errTooMany = errors.New("that is enough for now")
	errFull    = errors.New("no room for more complaints")
)

// Complaints is the file, and what is needed to keep it small.
type Complaints struct {
	path string
	now  func() time.Time

	mu    sync.Mutex
	heard map[string]bool

	hour   time.Time
	seed   maphash.Seed
	spoken map[uint64]int
}

// NewComplaints goes on with the file at [path], or starts one.
func NewComplaints(path string) (*Complaints, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	old, err := readComplaints(path)
	if err != nil {
		return nil, err
	}
	c := &Complaints{path: path, now: time.Now, heard: map[string]bool{}}
	for _, complaint := range old {
		c.heard[complaint.voice()] = true
	}
	return c, nil
}

// Add writes down what somebody at [from] says. Saying it again is fine, and
// changes nothing: a phone that missed the answer sends it twice.
func (c *Complaints) Add(from netip.Addr, complaint Complaint) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.heard[complaint.voice()] {
		return nil
	}
	if now := c.now(); now.Sub(c.hour) >= time.Hour {
		c.hour, c.seed, c.spoken = now, maphash.MakeSeed(), map[uint64]int{}
	}
	who := maphash.Comparable(c.seed, oneVoice(from))
	if c.spoken[who] >= complaintsPerHour {
		return errTooMany
	}
	if len(c.heard) >= maxComplaints {
		return errFull
	}
	line, err := json.Marshal(complaint)
	if err != nil {
		return err
	}
	f, err := os.OpenFile(c.path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	_, err = f.Write(append(line, '\n'))
	if err := errors.Join(err, f.Close()); err != nil {
		return err
	}
	c.spoken[who]++
	c.heard[complaint.voice()] = true
	return nil
}

func (s *Server) postComplaint(w http.ResponseWriter, r *http.Request) {
	if s.complaints == nil {
		httpError(w, http.StatusNotFound, "this server takes no complaints")
		return
	}
	var complaint Complaint
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxComplaint)).Decode(&complaint); err != nil {
		httpError(w, http.StatusBadRequest, "invalid JSON: %v", err)
		return
	}
	if !complaint.valid() {
		httpError(w, http.StatusBadRequest, "id, about, person, by, at and a known reason are required")
		return
	}
	from, ok := s.caller(r)
	if !ok {
		// Not a 400, which would tell the app to drop it: this is the server's
		// own setup, and may be mended.
		httpError(w, http.StatusInternalServerError, "no telling who this is from")
		return
	}
	switch err := s.complaints.Add(from, complaint); {
	case errors.Is(err, errTooMany):
		httpError(w, http.StatusTooManyRequests, "%v", err)
	case errors.Is(err, errFull):
		httpError(w, http.StatusServiceUnavailable, "%v", err)
	case err != nil:
		httpError(w, http.StatusInternalServerError, "complaints: %v", err)
	default:
		w.WriteHeader(http.StatusNoContent)
	}
}

// readComplaints is what the file holds; none when there isn't one yet. A line
// that was cut off, as by a power cut, is passed over.
func readComplaints(path string) ([]Complaint, error) {
	f, err := os.Open(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var all []Complaint
	lines := bufio.NewScanner(f)
	// JSON can make six bytes of one, as of a quote or a control character.
	lines.Buffer(nil, 6*maxComplaint)
	for lines.Scan() {
		var c Complaint
		if json.Unmarshal(lines.Bytes(), &c) == nil && c.valid() {
			all = append(all, c)
		}
	}
	return all, lines.Err()
}

// printComplaints lists the reports people complained about, the most
// complained about first. What the report says and who made it is what the
// complaint says about that: look the report up before doing anything about it.
func printComplaints(w io.Writer, path string) error {
	all, err := readComplaints(path)
	if err != nil {
		return err
	}
	if len(all) == 0 {
		fmt.Fprintln(w, "No complaints.")
		return nil
	}
	about := map[string][]Complaint{}
	against := map[string]int{}
	for _, c := range all {
		about[c.About] = append(about[c.About], c)
		against[c.Person]++
	}
	reports := make([][]Complaint, 0, len(about))
	for _, said := range about {
		reports = append(reports, said)
	}
	slices.SortFunc(reports, func(a, b []Complaint) int {
		return cmp.Or(cmp.Compare(len(b), len(a)), b[len(b)-1].At.Compare(a[len(a)-1].At))
	})
	for _, said := range reports {
		first := said[0]
		fmt.Fprintf(w, "%s, %d complaint(s), who say about it:\n", printable(first.Kind), len(said))
		fmt.Fprintf(w, "  report %s\n", printable(first.About))
		fmt.Fprintf(w, "  by     %s, %d complaint(s) about them in all\n", printable(first.Person), against[first.Person])
		if first.Words != "" {
			fmt.Fprintf(w, "  says   %q\n", printable(first.Words))
		}
		for _, c := range said {
			fmt.Fprintf(w, "  - %s %s", c.At.UTC().Format("2006-01-02 15:04"), c.Reason)
			if c.Note != "" {
				fmt.Fprintf(w, ": %s", printable(c.Note))
			}
			fmt.Fprintln(w)
		}
		fmt.Fprintln(w)
	}
	return nil
}

// printable takes out what could steer the terminal it is shown in: the words
// are a stranger's.
func printable(s string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsPrint(r) {
			return r
		}
		return ' '
	}, s)
}
