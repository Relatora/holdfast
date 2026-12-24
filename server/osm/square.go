package osm

import (
	"fmt"
	"math"
)

// The world is divided into the squares of web map zoom 9: 78 km across at the
// equator, 64 km at Tokyo, 49 km at London. Each is prepared once and is then
// the same file for everybody who asks for an area that touches it.
const (
	SquareZoom = 9
	squares    = 1 << SquareZoom // from west to east, and from north to south
)

// Square is one of them, counted from the north-west corner of the web map.
type Square struct{ X, Y uint16 }

// ID names the square and its files: "9-454-201".
func (s Square) ID() string { return fmt.Sprintf("%d-%d-%d", SquareZoom, s.X, s.Y) }

// ParseSquare reads an ID.
func ParseSquare(id string) (Square, error) {
	var zoom, x, y int
	if _, err := fmt.Sscanf(id, "%d-%d-%d", &zoom, &x, &y); err != nil ||
		zoom != SquareZoom || x < 0 || x >= squares || y < 0 || y >= squares {
		return Square{}, fmt.Errorf("%q is not a square", id)
	}
	s := Square{uint16(x), uint16(y)}
	if s.ID() != id {
		return Square{}, fmt.Errorf("%q is not a square", id)
	}
	return s, nil
}

// SquareAt is the square a point lies in. Beyond 85° north and south, where
// web maps end, it is the nearest one.
func SquareAt(lat, lon float64) Square {
	clamp := func(v float64) uint16 { return uint16(max(0, min(squares-1, math.Floor(v)))) }
	r := lat * math.Pi / 180
	return Square{
		clamp((lon + 180) / 360 * squares),
		clamp((1 - math.Asinh(math.Tan(r))/math.Pi) / 2 * squares),
	}
}

// Bounds are the square's edges in degrees.
func (s Square) Bounds() (west, south, east, north float64) {
	lat := func(y int) float64 {
		return math.Atan(math.Sinh(math.Pi*(1-2*float64(y)/squares))) * 180 / math.Pi
	}
	x, y := int(s.X), int(s.Y)
	return float64(x)/squares*360 - 180, lat(y + 1), float64(x+1)/squares*360 - 180, lat(y)
}

// SquaresAround are the squares that a circle touches, from west to east and
// north to south. Across the date line it goes on at the other side.
func SquaresAround(lat, lon, km float64) []Square {
	const kmPerDegree = 111.2
	top, bottom := SquareAt(min(85, lat+km/kmPerDegree), lon).Y, SquareAt(max(-85, lat-km/kmPerDegree), lon).Y
	middle := int(SquareAt(lat, lon).X)
	var found []Square
	for y := top; y <= bottom; y++ {
		var row []Square
		// Outwards from the middle column until the circle is left behind.
		for _, step := range []int{-1, 1} {
			for i := 0; i < squares/2; i++ {
				if step == 1 && i == 0 {
					continue // the middle column came with the west
				}
				s := Square{uint16((middle + step*i + squares) % squares), y}
				if s.kmFrom(lat, lon) > km {
					if i == 0 {
						continue
					}
					break
				}
				if step == -1 {
					row = append([]Square{s}, row...)
				} else {
					row = append(row, s)
				}
			}
		}
		found = append(found, row...)
	}
	return found
}

// kmFrom is how far the square is from a point, 0 inside.
func (s Square) kmFrom(lat, lon float64) float64 {
	west, south, east, north := s.Bounds()
	turn := func(degrees float64) float64 { return math.Mod(degrees+540, 360) - 180 }
	dLon := 0.0
	if toWest, toEast := turn(west-lon), turn(east-lon); toWest > 0 || toEast < 0 {
		dLon = min(math.Abs(toWest), math.Abs(toEast))
	}
	// Close enough for a square and a few hundred kilometres: the nearest
	// point is at the same latitude, or at the nearest corner.
	return metres(lat, 0, max(south, min(north, lat)), dLon) / 1000
}

// metres is the distance between two points along the ground.
func metres(lat1, lon1, lat2, lon2 float64) float64 {
	const rad = math.Pi / 180
	a1, o1, a2, o2 := lat1*rad, lon1*rad, lat2*rad, lon2*rad
	h := math.Pow(math.Sin((a2-a1)/2), 2) + math.Cos(a1)*math.Cos(a2)*math.Pow(math.Sin((o2-o1)/2), 2)
	return 2 * 6371000 * math.Asin(math.Sqrt(h))
}
