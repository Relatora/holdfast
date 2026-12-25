package osm

import (
	"cmp"
	"math"
	"slices"
	"strconv"
	"strings"
)

// Turns that aren't allowed. OpenStreetMap has them as relations: from this
// way, by this junction (or by this short link between two junctions), into
// that way. Some say what is forbidden, others what is the only thing allowed,
// and some only count at certain hours.
//
// A pack has all of them in one form: a row of streets that may not be driven
// one after the other. "Only straight on" is written out as the turns it
// forbids.

// turnRule is a relation as it was read.
type turnRule struct {
	id       int64
	only     bool
	side     side
	hours    hours
	from, to []int64 // ways; several where a sign is for all who come or go
	node     int64   // the junction, or
	via      []int64 // the ways in between
}

// side is where a rule's turn goes, to tell which half of a street it means
// when the street runs on past the junction.
type side uint8

const (
	anySide side = iota
	toLeft
	toRight
	straightOn
	backAgain
)

// ruleValues are the values that are about turning. Others that look alike are
// about something else: no_right_turn_on_red still lets you turn on green.
var ruleValues = map[string]struct {
	only bool
	side side
}{
	"no_left_turn": {false, toLeft}, "no_right_turn": {false, toRight},
	"no_straight_on": {false, straightOn}, "no_u_turn": {false, backAgain},
	"no_entry": {false, anySide}, "no_exit": {false, anySide},
	"only_left_turn": {true, toLeft}, "only_right_turn": {true, toRight},
	"only_straight_on": {true, straightOn}, "only_u_turn": {true, backAgain},
}

// rulesOf reads what a relation says to somebody in a car, which can be one
// thing always and another at certain hours. Its members are still to come.
func rulesOf(id int64, tag tagReader) (rules []turnRule) {
	if tag("type") != "restriction" {
		return nil
	}
	for except := range strings.SplitSeq(tag("except"), ";") {
		switch strings.TrimSpace(except) {
		case "motorcar", "motor_vehicle", "vehicle":
			return nil
		}
	}
	first := func(suffix string) string {
		return cmp.Or(tag("restriction:motorcar"+suffix), tag("restriction:motor_vehicle"+suffix),
			tag("restriction:vehicle"+suffix), tag("restriction"+suffix))
	}
	add := func(value string, h hours) {
		if v, ok := ruleValues[strings.TrimSpace(value)]; ok {
			rules = append(rules, turnRule{id: id, only: v.only, side: v.side, hours: h})
		}
	}
	add(first(""), nil)
	// "no_left_turn @ (Mo-Fr 07:00-09:00; Sa 10:00-12:00); ..." Conditions
	// that aren't hours, such as a weight, aren't about cars.
	for rest := first(":conditional"); rest != ""; {
		value, after, found := strings.Cut(rest, "@")
		if !found {
			break
		}
		after = strings.TrimSpace(after)
		var when string
		if strings.HasPrefix(after, "(") {
			when, rest, _ = strings.Cut(after[1:], ")")
			_, rest, _ = strings.Cut(rest, ";")
		} else {
			when, rest, _ = strings.Cut(after, ";")
		}
		if h, ok := hoursOf(when); ok {
			add(value, h)
		}
	}
	return rules
}

// span is a time on some days of the week, in minutes from midnight. One that
// ends before it starts runs into the next day.
type span struct {
	days     uint8 // Monday is the lowest bit
	from, to uint16
}

// hours are when a rule counts; none is always.
type hours []span

const everyDay = 1<<7 - 1

var dayNames = []string{"mo", "tu", "we", "th", "fr", "sa", "su"}

// hoursOf reads the plain part of OpenStreetMap's way of writing hours, which
// is all that signs use: "Mo-Fr 07:00-09:00,16:00-18:00; Sa 10:00-12:00".
// Not ok for anything else, as a guess could forbid a turn for good.
func hoursOf(text string) (h hours, ok bool) {
	for part := range strings.SplitSeq(strings.ToLower(text), ";") {
		part = strings.TrimSpace(part)
		if part == "" || strings.HasSuffix(part, " off") { // "PH off"
			continue
		}
		days, times := uint8(0), part
		if at := strings.IndexAny(part, "0123456789"); at != 0 {
			if at < 0 {
				at = len(part)
			}
			times = part[at:]
			if days, ok = daysOf(part[:at]); !ok {
				return nil, false
			}
		} else {
			days = everyDay
		}
		if times == "" || times == "24/7" {
			h = append(h, span{days, 0, 24 * 60})
			continue
		}
		for time := range strings.SplitSeq(times, ",") {
			from, to, _ := strings.Cut(strings.TrimSpace(time), "-")
			start, ok1 := minutesOf(from)
			end, ok2 := minutesOf(to)
			if !ok1 || !ok2 {
				return nil, false
			}
			h = append(h, span{days, start, end})
		}
	}
	return h, len(h) > 0
}

func daysOf(text string) (days uint8, ok bool) {
	for part := range strings.SplitSeq(strings.Trim(text, " :"), ",") {
		part = strings.TrimSpace(part)
		if part == "ph" || part == "sh" {
			continue // holidays, which the app doesn't know
		}
		from, to, isRange := strings.Cut(part, "-")
		first, last := slices.Index(dayNames, strings.TrimSpace(from)), 0
		if last = first; isRange {
			last = slices.Index(dayNames, strings.TrimSpace(to))
		}
		if first < 0 || last < 0 {
			return 0, false
		}
		for day := first; ; day = (day + 1) % 7 {
			days |= 1 << day
			if day == last {
				break
			}
		}
	}
	return days, days != 0
}

func minutesOf(text string) (uint16, bool) {
	hour, minute, ok := strings.Cut(strings.TrimSpace(text), ":")
	h, err1 := strconv.ParseUint(hour, 10, 8)
	m, err2 := strconv.ParseUint(minute, 10, 8)
	return uint16(h*60 + m), ok && err1 == nil && err2 == nil && h <= 24 && m < 60 && h*60+m <= 24*60
}

// withMembers gives a rule its streets; not ok when some are missing.
func (r turnRule) withMembers(members []member) (turnRule, bool) {
	for _, m := range members {
		switch {
		case m.kind == memberWay && m.role == "from":
			r.from = append(r.from, m.id)
		case m.kind == memberWay && m.role == "to":
			r.to = append(r.to, m.id)
		case m.kind == memberWay && m.role == "via":
			r.via = append(r.via, m.id)
		case m.kind == memberNode && m.role == "via":
			r.node = m.id
		}
	}
	return r, len(r.from) > 0 && len(r.to) > 0 && (r.node != 0) != (len(r.via) > 0)
}

// ---- on the network ------------------------------------------------------------

// arm is a stretch of road (an edge) at a junction a rule is about.
type arm struct {
	number   int // of the edge
	road     int
	from, to uint32
	// The bends (or the far ends) next to both ends, as the pack has them.
	afterFrom, beforeTo uint32
	oneway              bool
}

// half is an arm driven one way.
type half struct {
	arm  *arm
	back bool
}

func (h half) reverse() half { return half{h.arm, !h.back} }
func (h half) allowed() bool { return !h.back || !h.arm.oneway }

func (h half) start() uint32 {
	if h.back {
		return h.arm.to
	}
	return h.arm.from
}

func (h half) end() uint32 { return h.reverse().start() }

// next is the first point after the start. Together with the junction it says
// which arm is meant, in any pack.
func (h half) next() uint32 {
	if h.back {
		return h.arm.beforeTo
	}
	return h.arm.afterFrom
}

// turn is a row of streets that may not be driven one after the other.
type turn struct {
	halves []half
	hours  hours
}

// turnCount says what became of the rules.
type turnCount struct{ rules, used int }

// turns finds the streets that the rules are about. It gives the forbidden
// rows by the number of the edge that each begins on, in the order of edges.
func (n *Network) turns(usage []uint8) (map[int][]turn, turnCount) {
	count := turnCount{rules: len(n.rules)}
	if len(n.rules) == 0 {
		return nil, count
	}
	roadOf := map[int64]int{}
	junction := map[uint32]bool{}
	for _, r := range n.rules {
		for _, id := range slices.Concat(r.from, r.via, r.to) {
			roadOf[id] = -1
		}
		if i, ok := slices.BinarySearch(n.ids, r.node); ok {
			junction[uint32(i)] = true
		}
	}
	for i, road := range n.roads {
		if _, ok := roadOf[road.id]; ok && road.modes&car != 0 {
			roadOf[road.id] = i
		}
	}
	for _, r := range n.rules {
		for _, id := range r.via {
			if i := roadOf[id]; i >= 0 {
				for _, node := range n.refs[n.start[i]:n.start[i+1]] {
					junction[node] = true
				}
			}
		}
	}
	at := map[uint32][]half{} // the streets that leave each junction
	number := 0
	var bends []int
	n.edges(usage, func(e edge) {
		first, last := e.nodes[0], e.nodes[len(e.nodes)-1]
		if n.roads[e.road].modes&car != 0 && (junction[first] || junction[last]) {
			bends = n.simplify(e.nodes, bends[:0])
			a := &arm{number, e.road, first, last, last, first, e.flags&carOneway != 0}
			if len(bends) > 0 {
				a.afterFrom, a.beforeTo = e.nodes[bends[0]], e.nodes[bends[len(bends)-1]]
			}
			at[first] = append(at[first], half{a, false})
			at[last] = append(at[last], half{a, true})
		}
		number++
	})

	found := map[int][]turn{}
	for _, r := range n.rules {
		used := false
		for _, from := range r.from {
			for _, to := range r.to {
				for _, row := range n.rowsOf(r, roadOf, at, from, to) {
					first := row[0].arm.number
					found[first] = append(found[first], turn{row, r.hours})
					used = true
				}
			}
		}
		if used {
			count.used++
		}
	}
	return found, count
}

// rowsOf gives the rows that a rule forbids, for one way from and one way to.
// None when the streets don't meet as it says, or it can't be told which half
// of a street is meant.
func (n *Network) rowsOf(r turnRule, roadOf map[int64]int, at map[uint32][]half, from, to int64) [][]half {
	leaving := func(node uint32, way int64) (found []half) {
		road := roadOf[way]
		for _, h := range at[node] {
			if road >= 0 && h.arm.road == road && h.allowed() {
				found = append(found, h)
			}
		}
		return found
	}
	coming := func(node uint32, way int64) (found []half) {
		road := roadOf[way]
		for _, h := range at[node] {
			if road >= 0 && h.arm.road == road && h.reverse().allowed() {
				found = append(found, h.reverse())
			}
		}
		return found
	}

	var rows [][]half
	if r.node != 0 {
		i, ok := slices.BinarySearch(n.ids, r.node)
		if !ok {
			return nil
		}
		node := uint32(i)
		for _, a := range coming(node, from) {
			for _, b := range leaving(node, to) {
				rows = append(rows, []half{a, b})
			}
		}
	} else {
		for _, via := range [][]int64{r.via, reversed(r.via)} {
			if rows = n.rowsBy(via, roadOf[via[0]], leaving, coming, from, to); len(rows) > 0 || len(via) == 1 {
				break
			}
		}
	}
	if len(rows) > 1 {
		// A street that runs on past the junction, where the map should have
		// split it. Which half is meant is told by where the turn goes.
		rows = slices.DeleteFunc(rows, func(row []half) bool { return !n.goes(row, r.side) })
	}
	if len(rows) != 1 {
		return nil
	}
	if !r.only {
		return rows
	}
	row := rows[0]
	last := row[len(row)-1]
	var others [][]half
	for _, h := range at[last.start()] {
		if h.allowed() && h != last {
			others = append(others, append(slices.Clone(row[:len(row)-1]), h))
		}
	}
	return others
}

func reversed(ids []int64) []int64 {
	ids = slices.Clone(ids)
	slices.Reverse(ids)
	return ids
}

// linkLength is how many stretches of road a rule may go over in between.
const linkLength = 24

// rowsBy follows the ways in between from the one to the other.
func (n *Network) rowsBy(via []int64, road int, leaving, coming func(uint32, int64) []half, from, to int64) (rows [][]half) {
	if road < 0 {
		return nil
	}
	var follow func(row []half, k int)
	follow = func(row []half, k int) {
		here := row[len(row)-1]
		node := here.end()
		if k == len(via) {
			for _, h := range leaving(node, to) {
				if h != here.reverse() {
					rows = append(rows, append(slices.Clone(row), h))
				}
			}
			return
		}
		if len(row) > linkLength {
			return
		}
		for _, h := range leaving(node, via[k]) {
			if h == here.reverse() {
				continue
			}
			next := append(slices.Clone(row), h)
			follow(next, k)
			follow(next, k+1)
		}
	}
	// Every place where the first two meet. Both ends of the way in between
	// are junctions, so its own stretches lead there.
	seen := map[half]bool{}
	for _, node := range n.refs[n.start[road]:n.start[road+1]] {
		for _, h := range coming(node, from) {
			if !seen[h] {
				seen[h] = true
				follow([]half{h}, 0)
			}
		}
	}
	return rows
}

// goes tells whether a row turns to that side.
func (n *Network) goes(row []half, to side) bool {
	first, last := row[0], row[len(row)-1]
	turned := math.Remainder(n.bearing(last.start(), last.next())-n.bearing(first.reverse().next(), first.end()), 360)
	switch to {
	case toLeft:
		return turned > -160 && turned < -25
	case toRight:
		return turned > 25 && turned < 160
	case straightOn:
		return math.Abs(turned) < 45
	case backAgain:
		return math.Abs(turned) > 135
	}
	return false
}

// bearing is the direction from one node to another, in degrees from north.
func (n *Network) bearing(a, b uint32) float64 {
	lat := degrees(n.lat[a])
	east := (degrees(n.lon[b]) - degrees(n.lon[a])) * math.Cos(lat*math.Pi/180)
	return math.Atan2(east, degrees(n.lat[b])-lat) * 180 / math.Pi
}

// ---- in the pack -----------------------------------------------------------------

// Packs can have more parts after the one all versions know, each with a number
// and its length. Apps pass over those they don't know.
const partTurns = 1

// turnsPart writes the forbidden rows:
//
//	hours: count, then for each: how many spans, then (days, from, to)...
//	rows:  count, then for each: the junction after its first street (as the
//	       difference from the one before), hours (index + 1, 0 = always), how many
//	       streets, and for each the place next to the junction it is met at,
//	       as (zigzag dlat, zigzag dlon) from the last one, the junction first
//
// A street is named by a place and not by its number because it may be in the
// file of the next square.
func (p *pack) turnsPart(n *Network) []byte {
	if len(p.turns) == 0 {
		return nil
	}
	type row struct {
		junction uint64
		turn
	}
	var rows []row
	for _, t := range p.turns {
		rows = append(rows, row{p.vertexOf[t.halves[0].end()], t})
	}
	slices.SortStableFunc(rows, func(a, b row) int { return cmp.Compare(a.junction, b.junction) })

	var table []hours
	var w writer
	w.uint(uint64(len(rows)))
	last := uint64(0)
	for _, r := range rows {
		w.uint(r.junction - last)
		last = r.junction
		when := 0
		if len(r.hours) > 0 {
			when = slices.IndexFunc(table, func(h hours) bool { return slices.Equal(h, r.hours) }) + 1
			if when == 0 {
				table = append(table, r.hours)
				when = len(table)
			}
		}
		w.uint(uint64(when))
		w.uint(uint64(len(r.halves)))
		junction := r.halves[0].end()
		lat, lon := micro(n.lat[junction]), micro(n.lon[junction])
		for i, h := range r.halves {
			if i == 0 {
				h = h.reverse() // seen from the junction, like the others
			}
			y, x := micro(n.lat[h.next()]), micro(n.lon[h.next()])
			w.sint(y - lat)
			w.sint(x - lon)
			lat, lon = y, x
		}
	}
	var part writer
	part.uint(uint64(len(table)))
	for _, h := range table {
		part.uint(uint64(len(h)))
		for _, s := range h {
			part.uint(uint64(s.days))
			part.uint(uint64(s.from))
			part.uint(uint64(s.to))
		}
	}
	return append(part, w...)
}
