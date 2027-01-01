package osm

import (
	"math"
	"strconv"
	"strings"
)

// Ferries. To the app one is a slow road over water: an island without a bridge
// is otherwise a place with no way there. Its speed is what the crossing takes,
// with the wait for it, so that a way round by land is compared fairly.

// ferryOf reads a way with route=ferry. By car only where the map says that it
// takes them: sending a driver to a boat for people on foot is worse than the
// long way round.
func ferryOf(id int64, tag tagReader) (road, bool) {
	r := road{id: id, class: classRoad, flags: ferry, name: tag("name")}
	r.english = englishName(tag, r.name)
	if !no[tag("access")] {
		r.modes = foot | bike
		for _, key := range []string{"motorcar", "motor_vehicle", "vehicle"} {
			if value := tag(key); value != "" {
				if yes[value] {
					r.modes |= car
				}
				break // the narrowest word on it counts
			}
		}
	}
	for key, mode := range map[string]uint8{"foot": foot, "bicycle": bike} {
		if value := tag(key); no[value] {
			r.modes &^= mode
		} else if yes[value] {
			r.modes |= mode
		}
	}
	r.minutes = crossingTime(tag("duration"))
	return r, r.modes != 0
}

// crossingTime reads "20", "00:20", "1:05:00" and "PT1H5M"; 0 when it is none of
// them.
func crossingTime(text string) uint16 {
	total := 0.0
	if rest, iso := strings.CutPrefix(text, "PT"); iso {
		for _, unit := range []struct {
			letter  string
			minutes float64
		}{{"H", 60}, {"M", 1}, {"S", 1.0 / 60}} {
			number, after, found := strings.Cut(rest, unit.letter)
			if !found {
				continue
			}
			value, err := strconv.ParseFloat(number, 64)
			if err != nil {
				return 0
			}
			total += value * unit.minutes
			rest = after
		}
		if rest != "" {
			return 0
		}
	} else {
		parts := strings.Split(text, ":")
		if len(parts) > 3 {
			return 0
		}
		units := []float64{60, 1, 1.0 / 60}
		if len(parts) == 1 {
			units = units[1:]
		}
		for i, part := range parts {
			value, err := strconv.ParseUint(part, 10, 16)
			if err != nil {
				return 0
			}
			total += float64(value) * units[i]
		}
	}
	if total > 7*24*60 {
		return 0
	}
	return uint16(math.Ceil(total))
}

const (
	ferryWait  = 10 // minutes, until the next one leaves
	ferrySpeed = 18 // km/h, about ten knots, where nobody has written down how long it takes
	// landing is how far the lanes and car parks around a landing reach.
	landing = 1000.0
)

// timeFerries gives every ferry the speed that makes it take as long as it does.
func (n *Network) timeFerries() {
	var buffer []uint32
	for i := range n.roads {
		r := &n.roads[i]
		if r.flags&ferry == 0 {
			continue
		}
		buffer = n.nodesOf(i, buffer)
		length := 0.0
		for j := 1; j < len(buffer); j++ {
			length += n.metres(buffer[j-1], buffer[j])
		}
		minutes := float64(r.minutes)
		if minutes == 0 {
			minutes = length / 1000 / ferrySpeed * 60
		}
		r.speed = ferryPace(length / 1000 / (minutes + ferryWait) * 60)
	}
}

// ferryPace is a ferry's speed as the pack has it. With the wait for it a short
// one goes at a km/h or two, where whole numbers would double its time: up to
// 10 km/h it is in tenths, and from there on 90 more than the km/h. The app
// has the same in RoutingGraph.ferrySpeed.
func ferryPace(kmh float64) uint8 {
	if kmh < 10 {
		return uint8(max(1, math.Round(kmh*10)))
	}
	return uint8(min(255, 90+math.Round(kmh)))
}

// spots finds out quickly whether a place is within a distance of one of many.
type spots struct {
	reach float64
	cells map[[2]int32][][2]float64
}

// spotCell is in degrees.
const spotCell = 0.02

func (s *spots) cellOf(lat, lon float64) [2]int32 {
	return [2]int32{int32(math.Floor(lat / spotCell)), int32(math.Floor(lon / spotCell))}
}

func (s *spots) add(lat, lon float64) {
	up := s.reach / 111_000
	across := up / max(0.05, math.Cos(lat*math.Pi/180))
	from, to := s.cellOf(lat-up, lon-across), s.cellOf(lat+up, lon+across)
	for y := from[0]; y <= to[0]; y++ {
		for x := from[1]; x <= to[1]; x++ {
			s.cells[[2]int32{y, x}] = append(s.cells[[2]int32{y, x}], [2]float64{lat, lon})
		}
	}
}

func (s *spots) near(lat, lon float64) bool {
	for _, p := range s.cells[s.cellOf(lat, lon)] {
		if metres(lat, lon, p[0], p[1]) <= s.reach {
			return true
		}
	}
	return false
}

// landings are the places where a ferry with cars puts in. The app leaves the
// small streets out of the middle of a long trip, and those that lead onto the
// boat are nothing else.
func (n *Network) landings() *spots {
	found := &spots{reach: landing, cells: map[[2]int32][][2]float64{}}
	var buffer []uint32
	for i, r := range n.roads {
		if r.flags&ferry == 0 || r.modes&car == 0 {
			continue
		}
		if buffer = n.nodesOf(i, buffer); len(buffer) < 2 {
			continue
		}
		for _, node := range []uint32{buffer[0], buffer[len(buffer)-1]} {
			found.add(degrees(n.lat[node]), degrees(n.lon[node]))
		}
	}
	return found
}

// atLanding tells whether a stretch of road is one of those around a landing.
func (n *Network) atLanding(e edge, landings *spots) bool {
	if len(landings.cells) == 0 || n.roads[e.road].modes&car == 0 {
		return false
	}
	for _, node := range []uint32{e.nodes[0], e.nodes[len(e.nodes)-1]} {
		if landings.near(degrees(n.lat[node]), degrees(n.lon[node])) {
			return true
		}
	}
	return false
}
