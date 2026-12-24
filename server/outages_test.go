package main

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"maps"
	"math/bits"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// ---- Routing files, small enough to read ----------------------------------------

func be(parts ...any) []byte {
	var b bytes.Buffer
	for _, p := range parts {
		if text, ok := p.(string); ok {
			b.WriteString(text)
		} else {
			binary.Write(&b, binary.BigEndian, p)
		}
	}
	return b.Bytes()
}

func record(at time.Time, kind, sub int, body []byte) []byte {
	return append(be(uint32(at.Unix()), uint16(kind), uint16(sub), uint32(len(body))), body...)
}

func peerAddress(i int) []byte { return []byte{192, 0, 2, byte(i)} }

// wholeTable is a table in which each of peers has every one of routes.
func wholeTable(at time.Time, peers int, routes ...string) []byte {
	list := be(uint32(1), uint16(0), uint16(peers))
	for i := range peers {
		list = append(list, be(uint8(2), uint32(i), peerAddress(i), uint32(64500+i))...)
	}
	out := record(at, mrtTableDump, 1, list)
	for i, r := range routes {
		body := append(be(uint32(i)), wire(r)...)
		body = append(body, be(uint16(peers))...)
		for p := range peers {
			body = append(body, be(uint16(p), uint32(0), uint16(3), "\x40\x01\x00")...)
		}
		out = append(out, record(at, mrtTableDump, 2, body)...)
	}
	return out
}

// wire writes "10.1.0.0/16" as BGP does.
func wire(r string) []byte {
	var a, b, c, d, length byte
	fmt.Sscanf(r, "%d.%d.%d.%d/%d", &a, &b, &c, &d, &length)
	return append([]byte{length}, []byte{a, b, c, d}[:(int(length)+7)/8]...)
}

func wires(routes []string) (all []byte) {
	for _, r := range routes {
		all = append(all, wire(r)...)
	}
	return all
}

// change is one neighbour withdrawing some routes and announcing others.
func change(at time.Time, peer int, attributes []byte, withdrawn, announced []string) []byte {
	gone := wires(withdrawn)
	message := append(be(uint16(len(gone))), gone...)
	message = append(message, be(uint16(len(attributes)), attributes)...)
	message = append(message, wires(announced)...)
	bgp := append(bytes.Repeat([]byte{0xff}, 16), be(uint16(19+len(message)), uint8(2), message)...)
	return record(at, mrtBGP4MP, 4, append(be(uint32(64500+peer), uint32(12654), uint16(0), uint16(1), peerAddress(peer), []byte{192, 0, 2, 250}), bgp...))
}

func lineTo(at time.Time, peer int, state uint16) []byte {
	return record(at, mrtBGP4MP, 5, be(uint32(64500+peer), uint32(12654), uint16(0), uint16(1), peerAddress(peer), []byte{192, 0, 2, 250}, uint16(6), state))
}

func opener(b []byte) func() (io.ReadCloser, error) {
	return func() (io.ReadCloser, error) { return io.NopCloser(bytes.NewReader(b)), nil }
}

func testTable(t *testing.T, peers int, routes ...string) *RouteTable {
	t.Helper()
	table := NewRouteTable()
	table.whole = 1
	if _, err := table.LoadTable("rrc", opener(wholeTable(worldNow, peers, routes...)), 16); err != nil {
		t.Fatal(err)
	}
	return table
}

func always(string) bool { return true }

func reach(table *RouteTable) (n int) {
	for _, word := range table.Reachable(table.Up(always)) {
		n += bits.OnesCount64(word)
	}
	return n
}

func TestRoutesComeAndGo(t *testing.T) {
	// A /16 and a /24 inside it are 256 blocks, not 257; a way out for
	// everything is no way to anywhere; and a /25 is nobody's business.
	table := testTable(t, 4, "10.1.0.0/16", "10.1.7.0/24", "10.2.4.0/22", "0.0.0.0/0", "10.9.9.0/25")
	if n := reach(table); n != 260 {
		t.Fatalf("%d blocks, want 260", n)
	}
	apply := func(changes ...[]byte) {
		t.Helper()
		if err := table.Apply("rrc", bytes.NewReader(bytes.Join(changes, nil))); err != nil {
			t.Fatal(err)
		}
	}
	// Two of four still know the way.
	apply(change(worldNow, 0, nil, []string{"10.1.0.0/16"}, nil), change(worldNow, 1, nil, []string{"10.1.0.0/16"}, nil))
	if n := len(table.routes); n != 3 {
		t.Errorf("%d routes, want all 3", n)
	}
	up := uint64(1<<4 - 1)
	count := func() (n int) {
		for _, word := range table.Reachable(up) {
			n += bits.OnesCount64(word)
		}
		return n
	}
	if n := count(); n != 260 {
		t.Errorf("%d blocks with half the neighbours, want 260", n)
	}
	// With a third gone, only the /24 inside is left of the /16.
	apply(change(worldNow, 2, nil, []string{"10.1.0.0/16"}, nil))
	if n := count(); n != 5 {
		t.Errorf("%d blocks, want 5", n)
	}
	// Back again, one of them in the way made for IPv6.
	apply(
		change(worldNow, 0, nil, nil, []string{"10.1.0.0/16"}),
		change(worldNow, 1, append(be(uint8(0x80), uint8(14), uint8(12), uint16(1), uint8(1), uint8(4), uint32(1), uint8(0)), wire("10.1.0.0/16")...), nil, nil),
	)
	if n := count(); n != 260 {
		t.Errorf("%d blocks once announced again, want 260", n)
	}
	// And withdrawn that way too. Neighbours 0 and 3 still know it, until one
	// of them doesn't.
	apply(change(worldNow, 1, append(be(uint8(0x90), uint8(15), uint16(6), uint16(1), uint8(1)), wire("10.1.0.0/16")...), nil, nil))
	if n := count(); n != 260 {
		t.Errorf("%d blocks with two of four, want 260", n)
	}
	apply(change(worldNow, 0, nil, []string{"10.1.0.0/16"}, nil))
	if n := count(); n != 5 {
		t.Errorf("%d blocks with one of four, want 5", n)
	}
}

func TestANeighbourWithoutALineIsNotAsked(t *testing.T) {
	table := testTable(t, 5, "10.1.0.0/16")
	table.Up(always)
	if err := table.Apply("rrc", bytes.NewReader(bytes.Join([][]byte{lineTo(worldNow, 0, 1), lineTo(worldNow, 1, 1), lineTo(worldNow, 2, 1)}, nil))); err != nil {
		t.Fatal(err)
	}
	if up := bits.OnesCount64(table.Up(always)); up != 2 {
		t.Errorf("%d are up, want 2", up)
	}
	if n := reach(table); n != 256 {
		t.Errorf("%d blocks: three neighbours lost their line, not the world", n)
	}
	if up := table.Up(func(string) bool { return false }); up != 0 {
		t.Error("a collector that is behind must not be asked")
	}
}

func TestDamagedFilesAreRefused(t *testing.T) {
	whole := change(worldNow, 0, nil, []string{"10.1.0.0/16"}, []string{"10.2.0.0/16"})
	for cut := 1; cut < len(whole); cut++ {
		table := testTable(t, 1, "10.1.0.0/16")
		if table.Apply("rrc", bytes.NewReader(whole[:cut])) == nil {
			t.Errorf("cut at %d of %d: read as whole", cut, len(whole))
		}
		// The same with the length put right: a lie further in. It must not
		// panic, whatever it makes of it.
		if cut > 12 {
			lie := bytes.Clone(whole[:cut])
			binary.BigEndian.PutUint32(lie[8:], uint32(cut-12))
			table.Apply("rrc", bytes.NewReader(lie))
		}
	}
}

func addressList(extra ...string) string {
	var list strings.Builder
	list.WriteString("2|nro|20261224|1|x|x|+0000\nnro|*|ipv4|*|9|summary\n")
	for i := range 210 {
		fmt.Fprintf(&list, "ripencc|%c%c|ipv4|100.%d.0.0|4096|20120101|assigned|x|x\n", 'A'+i/26, 'A'+i%26, i)
	}
	for _, line := range extra {
		list.WriteString(line + "\n")
	}
	return list.String()
}

func TestAddressBook(t *testing.T) {
	book, err := ReadAddressBook(strings.NewReader(addressList(
		"ripencc|SY|ipv4|10.1.0.0|65536|20120427|allocated|x|x",
		"ripencc|SY|ipv6|2a00::|32|20120427|allocated|x|x",
		"apnic|ZZ|ipv4|10.2.0.0|65536||available|x|x",
	)))
	if err != nil {
		t.Fatal(err)
	}
	if by := book.Count(testTable(t, 1, "10.0.0.0/8").Reachable(1)); by["SY"] != 256 {
		t.Errorf("Syria has %d blocks, want 256", by["SY"])
	}
	if _, err := ReadAddressBook(strings.NewReader("ripencc|SY|ipv4|10.1.0.0|65536|20120427|allocated|x|x")); err == nil {
		t.Error("half a list must be refused")
	}
}

// ---- What is news ------------------------------------------------------------------

// world is a hundred countries with a thousand blocks each, but for some.
func world(but map[string]int) map[string]int {
	by := map[string]int{"TO": 36, "KP": 4}
	for _, code := range slices.Sorted(maps.Keys(countries)) {
		if len(by) < 100 && by[code] == 0 {
			by[code] = 1000
		}
	}
	by["SY"] = 1000
	for code, n := range but {
		by[code] = n
	}
	return by
}

// play lets the log judge one round after the other, from start on.
func play(l *OutageLog, start time.Time, rounds ...map[string]int) time.Time {
	for _, blocks := range rounds {
		l.Judge(start, blocks, 16)
		start = start.Add(risStep)
	}
	return start
}

func TestAnOutageBeginsAndEnds(t *testing.T) {
	l := &OutageLog{}
	at := play(l, worldNow, world(nil), world(nil))
	dark := at
	at = play(l, at, world(map[string]int{"SY": 40}))
	if len(l.Outages) != 0 {
		t.Fatal("one round is a hiccup")
	}
	at = play(l, at, world(map[string]int{"SY": 40}), world(map[string]int{"SY": 850}))
	if len(l.Outages) != 1 || !l.Outages[0].From.Equal(dark) || l.Outages[0].Till != nil || l.Outages[0].Left != 85 || l.Outages[0].Least != 4 {
		t.Fatalf("outages = %+v", l.Outages)
	}
	// A day of it doesn't make it usual.
	for range 24 * 12 {
		at = play(l, at, world(map[string]int{"SY": 40}))
	}
	back := at
	play(l, at, world(nil), world(nil))
	if o := l.Outages[0]; o.Till == nil || !o.Till.Equal(back) {
		t.Errorf("outage = %+v, want it over at %v", o, back)
	}
	e := l.Events()[0]
	if e.Name != "Syria" || e.Level != 3 || e.Kind != "outage" || e.Facts["least"] != 4 {
		t.Errorf("event = %+v", e)
	}
}

func TestWhenItSaysNothing(t *testing.T) {
	gone := map[string]int{"SY": 0}
	t.Run("on the first day of something being gone", func(t *testing.T) {
		l := &OutageLog{}
		play(l, worldNow, world(gone), world(gone), world(gone), world(nil), world(nil))
		if len(l.Outages) != 0 {
			t.Errorf("outages = %+v", l.Outages)
		}
	})
	t.Run("when most of the world is gone", func(t *testing.T) {
		l := &OutageLog{}
		at := play(l, worldNow, world(nil))
		nothing := map[string]int{}
		play(l, at, nothing, nothing, nothing)
		if len(l.Outages) != 0 || !l.Judged.Equal(worldNow) {
			t.Errorf("%d outages, judged %v", len(l.Outages), l.Judged)
		}
	})
	t.Run("when few neighbours answer", func(t *testing.T) {
		l := &OutageLog{}
		at := play(l, worldNow, world(nil))
		for i := range 3 {
			if l.Judge(at.Add(time.Duration(i)*risStep), world(gone), 4) {
				t.Error("judged by four neighbours")
			}
		}
	})
	t.Run("of a place with hardly any addresses", func(t *testing.T) {
		l := &OutageLog{}
		at := play(l, worldNow, world(nil))
		play(l, at, world(map[string]int{"KP": 0}), world(map[string]int{"KP": 0}))
		if len(l.Outages) != 0 {
			t.Errorf("outages = %+v", l.Outages)
		}
	})
}

func TestTheLogSurvivesARestart(t *testing.T) {
	l := &OutageLog{}
	gone := world(map[string]int{"SY": 0})
	at := play(l, worldNow, world(nil), gone, gone)
	path := filepath.Join(t.TempDir(), "outages.json")
	if err := l.Save(path); err != nil {
		t.Fatal(err)
	}
	again := LoadOutageLog(path)
	play(again, at, gone, world(nil), world(nil))
	if len(again.Outages) != 1 || again.Outages[0].Till == nil {
		t.Errorf("outages = %+v, want the one, over", again.Outages)
	}
	if l := LoadOutageLog(filepath.Join(t.TempDir(), "none.json")); len(l.Usual) != 0 {
		t.Error("a missing log starts afresh")
	}
}

func TestCountriesAreOnTheGlobe(t *testing.T) {
	for code, c := range countries {
		if len(code) != 2 || c.name == "" || c.lat < -60 || c.lat > 80 || c.lon < -180 || c.lon > 180 {
			t.Errorf("%s = %+v", code, c)
		}
	}
}

// ---- Keeping up with the files -----------------------------------------------------

func TestTheFeedKeepsUp(t *testing.T) {
	start := worldNow.Truncate(8 * time.Hour)
	// 08:10 to 08:30 one country is gone, and 08:20 never came from rrc16.
	routes := []string{"10.1.0.0/16", "100.0.0.0/8"}
	for i := range 40 { // so that one of them is little to a neighbour
		routes = append(routes, fmt.Sprintf("100.%d.0.0/16", i))
	}
	var tables, broken atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body []byte
		collector := strings.Split(r.URL.Path, "/")[1]
		if broken.Load() > 0 {
			http.Error(w, "busy", http.StatusBadGateway)
			return
		}
		switch name := filepath.Base(r.URL.Path); {
		case name == "addresses":
			io.WriteString(w, addressList("ripencc|SY|ipv4|10.1.0.0|65536|20120427|allocated|x|x"))
			return
		case name == "latest-bview.gz":
			w.Header().Set("ETag", `"one"`)
			if r.Header.Get("If-None-Match") == `"one"` {
				w.WriteHeader(http.StatusNotModified)
				return
			}
			tables.Add(1)
			body = wholeTable(start, 4, routes...)
		case strings.HasSuffix(name, ".0810.gz"):
			for p := range 4 {
				body = append(body, change(start, p, nil, []string{"10.1.0.0/16"}, nil)...)
			}
		case strings.HasSuffix(name, ".0820.gz") && collector == "rrc16":
			http.NotFound(w, r)
			return
		case strings.HasSuffix(name, ".0830.gz"):
			for p := range 4 {
				body = append(body, change(start, p, nil, nil, []string{"10.1.0.0/16"})...)
			}
		}
		zip := gzip.NewWriter(w)
		zip.Write(body)
		zip.Close()
	}))
	defer srv.Close()

	dir := t.TempDir()
	open := func() *OutageFeed {
		f := NewOutageFeed(dir)
		f.data, f.addresses, f.client, f.table.whole = srv.URL, srv.URL+"/addresses", srv.Client(), 1
		return f
	}
	f, ctx := open(), context.Background()
	if err := f.CatchUp(ctx, start.Add(26*time.Minute)); err != nil {
		t.Fatal(err)
	}
	events, err := f.read(ctx, start)
	if err != nil || len(events) != 1 || events[0].Name != "Syria" || events[0].Till != nil {
		t.Fatalf("%+v, %v", events, err)
	}
	if want := start.Add(15 * time.Minute); !events[0].From.Equal(want) {
		t.Errorf("began %v, want %v", events[0].From, want)
	}

	// Our own line fails: nothing is lost by it, and it is picked up again.
	broken.Store(1)
	if f.CatchUp(ctx, start.Add(50*time.Minute)) == nil {
		t.Error("a failing server is worth a word")
	}
	broken.Store(0)
	// The missing file: after a while it goes on without that collector.
	if err := f.CatchUp(ctx, start.Add(52*time.Minute)); err != nil {
		t.Fatal(err)
	}
	if events, _ = f.read(ctx, start); len(events) != 1 || events[0].Till == nil {
		t.Errorf("events = %+v, want it over", events)
	}
	if !f.collectors[2].next.IsZero() || f.collectors[0].next.IsZero() {
		t.Error("only rrc16 should be waiting for a new table")
	}

	// A restart doesn't fetch the tables again, nor forgets.
	f = open()
	if err := f.CatchUp(ctx, start.Add(53*time.Minute)); err != nil {
		t.Fatal(err)
	}
	if events, _ = f.read(ctx, start); len(events) != 1 || tables.Load() != 4 {
		t.Errorf("%d events after %d tables, want 1 after 4", len(events), tables.Load())
	}

	// Nothing for hours is nothing to go by.
	broken.Store(1)
	f.CatchUp(ctx, start.Add(3*time.Hour))
	if _, err := f.read(ctx, start); err == nil {
		t.Error("hours behind, it must not speak of now")
	}
}
