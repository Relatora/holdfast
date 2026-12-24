package main

// Which parts of the internet can be reached, from the RIPE NCC's Routing
// Information Service: collectors all over the world that write down what
// their neighbours, large networks, say they have a route to.
//
// The files are MRT (RFC 6396). Every eight hours a collector writes its whole
// table, and every five minutes what changed. A network that drops off the
// internet is one its neighbours say they no longer have a route to.
//
// Only IPv4 is looked at. Every country has some, and one table of it is
// enough to see a country go dark.

import (
	"bufio"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math/bits"
	"time"
)

const (
	// risPeersMax is how many neighbours the table has room for: one bit each.
	risPeersMax = 64

	// risFullTable is how many routes a neighbour has to have to be asked.
	// The rest only tell of their own corner.
	risFullTable = 700_000

	// mrtMaxRecord is far above any real record: a guard against a damaged file.
	mrtMaxRecord = 1 << 22
)

// route is a block of IPv4 addresses with one way to it: the first address
// without its last byte, and how many bits of it count. Nothing longer than
// 24 bits is passed on between networks.
type route uint32

func newRoute(addr uint32, length int) route { return route(addr>>8<<5 | uint32(length)) }

// blocks are the /24s in it: the first and how many.
func (r route) blocks() (first, count int) {
	length := int(r & 31)
	count = 1 << (24 - length)
	return int(r>>5) &^ (count - 1), count
}

// risPeer is one neighbour of one collector.
type risPeer struct {
	collector string
	address   string
}

// RouteTable is who has a route to what.
type RouteTable struct {
	routes map[route]uint64 // a bit for each neighbour that has it
	peers  map[risPeer]int  // which bit
	full   [risPeersMax]int // the most routes each ever had
	whole  int              // how many make a full table: risFullTable
}

func NewRouteTable() *RouteTable {
	return &RouteTable{routes: make(map[route]uint64, 1_200_000), peers: map[risPeer]int{}, whole: risFullTable}
}

// LoadTable replaces what collector knew with the whole table that open gives.
// It is read twice: first to see which neighbours know all of the internet.
func (t *RouteTable) LoadTable(collector string, open func() (io.ReadCloser, error), share int) (time.Time, error) {
	var peers []risPeer
	var written time.Time
	read := func(each func(r route, peer int)) error {
		in, err := open()
		if err != nil {
			return err
		}
		defer in.Close()
		written, err = readTable(in, collector, &peers, each)
		return err
	}
	counts := map[int]int{}
	if err := read(func(_ route, peer int) { counts[peer]++ }); err != nil {
		return written, err
	}
	t.Forget(collector)
	bit := make([]uint64, len(peers))
	taken := 0
	for i, peer := range peers {
		if counts[i] < t.whole || taken == share {
			continue
		}
		free := t.freeBit()
		if free < 0 {
			break
		}
		t.peers[peer], bit[i] = free, 1<<free
		t.full[free] = 0
		taken++
	}
	if taken == 0 {
		return written, fmt.Errorf("%s: no neighbour with a full table", collector)
	}
	return written, read(func(r route, peer int) {
		if b := bit[peer]; b != 0 {
			t.routes[r] |= b
		}
	})
}

func (t *RouteTable) freeBit() int {
	var used uint64
	for _, b := range t.peers {
		used |= 1 << b
	}
	if used == ^uint64(0) {
		return -1
	}
	return bits.TrailingZeros64(^used)
}

// Forget drops all that collector said.
func (t *RouteTable) Forget(collector string) {
	var gone uint64
	for peer, b := range t.peers {
		if peer.collector == collector {
			gone |= 1 << b
			delete(t.peers, peer)
		}
	}
	t.drop(gone)
}

func (t *RouteTable) drop(gone uint64) {
	if gone == 0 {
		return
	}
	for r, have := range t.routes {
		if have&gone == 0 {
			continue
		}
		if have &^= gone; have == 0 {
			delete(t.routes, r)
		} else {
			t.routes[r] = have
		}
	}
}

// Apply reads one file of changes.
func (t *RouteTable) Apply(collector string, in io.Reader) error {
	return eachRecord(in, func(rec mrtRecord) error {
		body := rec.body
		switch rec.kind {
		case mrtBGP4MP:
		case mrtBGP4MPET: // the same, with microseconds
			if len(body) < 4 {
				return errMRT
			}
			body = body[4:]
		default:
			return nil
		}
		var asBytes int
		switch rec.sub {
		case 0, 1:
			asBytes = 2
		case 4, 5:
			asBytes = 4
		default:
			return nil
		}
		// Two AS numbers, an interface, the address family, two addresses.
		head := 2*asBytes + 4
		if len(body) < head {
			return errMRT
		}
		size := map[uint16]int{1: 4, 2: 16}[binary.BigEndian.Uint16(body[head-2:])]
		if size == 0 || len(body) < head+2*size {
			return errMRT
		}
		b, known := t.peers[risPeer{collector, string(body[head : head+size])}]
		if !known {
			return nil
		}
		message := body[head+2*size:]
		if rec.sub == 0 || rec.sub == 5 {
			// The line to this neighbour itself: 6 is up. When it comes back it
			// says everything again.
			if len(message) >= 4 && binary.BigEndian.Uint16(message[2:]) != 6 {
				t.drop(1 << b)
			}
			return nil
		}
		return t.update(1<<b, message)
	})
}

// update takes one BGP message (RFC 4271) of the neighbour with bit b.
func (t *RouteTable) update(b uint64, m []byte) error {
	const header, isUpdate = 19, 2
	if len(m) < header || m[18] != isUpdate {
		return nil
	}
	m = m[header:]
	withdrawn, m, ok := cut16(m)
	if !ok {
		return errMRT
	}
	attributes, announced, ok := cut16(m)
	if !ok {
		return errMRT
	}
	lose := func(r route) {
		if have := t.routes[r] &^ b; have != 0 {
			t.routes[r] = have
		} else {
			delete(t.routes, r)
		}
	}
	gain := func(r route) { t.routes[r] |= b }
	if err := eachRoute(withdrawn, lose); err != nil {
		return err
	}
	for len(attributes) >= 3 {
		flags, code := attributes[0], attributes[1]
		attributes = attributes[2:]
		var value []byte
		if flags&0x10 != 0 {
			value, attributes, ok = cut16(attributes)
		} else {
			size := int(attributes[0])
			if ok = len(attributes) > size; ok {
				value, attributes = attributes[1:1+size], attributes[1+size:]
			}
		}
		if !ok {
			return errMRT
		}
		// IPv4 can also travel in the attributes made for IPv6 (RFC 4760).
		if (code != 14 && code != 15) || len(value) < 3 || value[0] != 0 || value[1] != 1 || value[2] != 1 {
			continue
		}
		each, list := lose, value[3:]
		if code == 14 {
			if len(list) < 1 || len(list) < 2+int(list[0]) {
				return errMRT
			}
			each, list = gain, list[2+int(list[0]):]
		}
		if err := eachRoute(list, each); err != nil {
			return err
		}
	}
	return eachRoute(announced, gain)
}

// Up are the neighbours whose word counts now: those of collectors that are
// up to date, with nearly as many routes as they ever had. One that has just
// lost its line would have the whole world go dark.
func (t *RouteTable) Up(fresh func(collector string) bool) uint64 {
	var counts [risPeersMax]int
	for _, have := range t.routes {
		for ; have != 0; have &= have - 1 {
			counts[bits.TrailingZeros64(have)]++
		}
	}
	var up uint64
	for peer, b := range t.peers {
		t.full[b] = max(t.full[b], counts[b])
		if fresh(peer.collector) && counts[b]*10 >= t.full[b]*9 {
			up |= 1 << b
		}
	}
	return up
}

// Reachable marks every /24 that at least half of the neighbours in up have a
// route to.
func (t *RouteTable) Reachable(up uint64) *blockSet {
	set := new(blockSet)
	need := (bits.OnesCount64(up) + 1) / 2
	for r, have := range t.routes {
		// Nobody has more than a /8. A shorter one is a "send it all to me".
		if r&31 >= 8 && bits.OnesCount64(have&up) >= need {
			first, count := r.blocks()
			set.add(first, count)
		}
	}
	return set
}

// blockSet is a set of /24s: 2 MB, whatever is in it.
type blockSet [1 << 24 / 64]uint64

func (s *blockSet) add(first, count int) {
	if count >= 64 {
		for i := first / 64; i < (first+count)/64; i++ {
			s[i] = ^uint64(0)
		}
		return
	}
	s[first/64] |= (1<<count - 1) << (first % 64)
}

// ---- The files -----------------------------------------------------------------

const (
	mrtTableDump = 13
	mrtBGP4MP    = 16
	mrtBGP4MPET  = 17
)

var errMRT = errors.New("damaged routing file")

type mrtRecord struct {
	at        time.Time
	kind, sub uint16
	body      []byte // only until the next one
}

func eachRecord(in io.Reader, each func(mrtRecord) error) error {
	r := bufio.NewReaderSize(in, 1<<16)
	var head [12]byte
	var body []byte
	for {
		if _, err := io.ReadFull(r, head[:]); err == io.EOF {
			return nil
		} else if err != nil {
			return err
		}
		size := int(binary.BigEndian.Uint32(head[8:]))
		if size > mrtMaxRecord {
			return errMRT
		}
		if cap(body) < size {
			body = make([]byte, size)
		}
		body = body[:size]
		if _, err := io.ReadFull(r, body); err != nil {
			return err
		}
		if err := each(mrtRecord{
			at:   time.Unix(int64(binary.BigEndian.Uint32(head[:])), 0).UTC(),
			kind: binary.BigEndian.Uint16(head[4:]),
			sub:  binary.BigEndian.Uint16(head[6:]),
			body: body,
		}); err != nil {
			return err
		}
	}
}

// readTable reads a whole table: first the list of neighbours, then for each
// route which of them have it.
func readTable(in io.Reader, collector string, peers *[]risPeer, each func(r route, peer int)) (time.Time, error) {
	var written time.Time
	err := eachRecord(in, func(rec mrtRecord) error {
		if rec.kind != mrtTableDump {
			return nil
		}
		switch rec.sub {
		case 1:
			written = rec.at
			list, err := readPeers(rec.body, collector)
			*peers = list
			return err
		case 2:
			b := rec.body
			if len(b) < 5 {
				return errMRT
			}
			r, rest, ok := cutRoute(b[4:])
			if !ok || len(rest) < 2 {
				return errMRT
			}
			n := int(binary.BigEndian.Uint16(rest))
			rest = rest[2:]
			for ; n > 0; n-- {
				if len(rest) < 8 {
					return errMRT
				}
				peer, size := int(binary.BigEndian.Uint16(rest)), int(binary.BigEndian.Uint16(rest[6:]))
				if len(rest) < 8+size || peer >= len(*peers) {
					return errMRT
				}
				if r != 0 {
					each(r, peer)
				}
				rest = rest[8+size:]
			}
		}
		return nil
	})
	if err == nil && written.IsZero() {
		err = errMRT
	}
	return written, err
}

func readPeers(b []byte, collector string) ([]risPeer, error) {
	if len(b) < 8 {
		return nil, errMRT
	}
	_, b, ok := cut16(b[4:])
	if !ok || len(b) < 2 {
		return nil, errMRT
	}
	peers := make([]risPeer, binary.BigEndian.Uint16(b))
	b = b[2:]
	for i := range peers {
		if len(b) < 5 {
			return nil, errMRT
		}
		address, as := 4, 2
		if b[0]&1 != 0 {
			address = 16
		}
		if b[0]&2 != 0 {
			as = 4
		}
		if len(b) < 5+address+as {
			return nil, errMRT
		}
		peers[i] = risPeer{collector, string(b[5 : 5+address])}
		b = b[5+address+as:]
	}
	return peers, nil
}

// cut16 takes what a two-byte length says off the front of b.
func cut16(b []byte) (value, rest []byte, ok bool) {
	if len(b) < 2 {
		return nil, nil, false
	}
	size := int(binary.BigEndian.Uint16(b))
	if len(b) < 2+size {
		return nil, nil, false
	}
	return b[2 : 2+size], b[2+size:], true
}

// cutRoute takes a route off the front of b; 0 for one that is too long to
// matter.
func cutRoute(b []byte) (r route, rest []byte, ok bool) {
	if len(b) < 1 || b[0] > 32 || len(b) < 1+(int(b[0])+7)/8 {
		return 0, nil, false
	}
	length := int(b[0])
	size := (length + 7) / 8
	var address [4]byte
	copy(address[:], b[1:1+size])
	if length <= 24 && length > 0 {
		r = newRoute(binary.BigEndian.Uint32(address[:]), length)
	}
	return r, b[1+size:], true
}

func eachRoute(b []byte, each func(route)) error {
	for len(b) > 0 {
		r, rest, ok := cutRoute(b)
		if !ok {
			return errMRT
		}
		if r != 0 {
			each(r)
		}
		b = rest
	}
	return nil
}
