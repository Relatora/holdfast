package osm

import (
	"bytes"
	"encoding/binary"
	"testing"
)

func TestSquaresIn(t *testing.T) {
	s := SquareAt(30.04, 31.23)
	west, south, east, north := s.Bounds()
	if got := SquaresIn(Box{west + 0.01, south + 0.01, east - 0.01, north - 0.01}); len(got) != 1 || got[0] != s {
		t.Errorf("inside one: %v", got)
	}
	if got := SquaresIn(Box{west + 0.01, south - 0.01, east + 0.01, north - 0.01}); len(got) != 4 || got[0] != s {
		t.Errorf("over a corner: %v", got)
	}
}

// Each pack in the file is the one the square has by itself, and those of empty
// squares are left out.
func TestStreetsInSquares(t *testing.T) {
	// Two streets far apart, and one that runs over the edge of a square.
	street := Tags{"highway": "residential", "name": "Long Road"}
	data, err := Read([]string{writeCountry(t, "country.osm.pbf", []testNode{
		{1, .1, -.02, nil}, {2, .1, -.005, nil}, {3, .1, .02, nil}, {4, 30, 31, nil}, {5, 30.01, 31, nil},
	}, []testWay{{20, []int64{1, 2}, street}, {21, []int64{2, 3}, street}, {22, []int64{4, 5}, street}}, nil)}, 2)
	if err != nil {
		t.Fatal(err)
	}
	n := data.Network
	file := n.InSquares(Box{-1, -1, 32, 31})
	if !bytes.HasPrefix(file, []byte("HFSQ\x01")) {
		t.Fatalf("it begins with %q", file[:5])
	}
	number := func(at int) int { return int(binary.LittleEndian.Uint32(file[at:])) }
	count := number(5)
	if count != 3 {
		t.Fatalf("%d squares, not 3", count)
	}
	end := 9 + 20*count
	for i := range count {
		row := 9 + 20*i
		s := Square{uint16(number(row)), uint16(number(row + 4))}
		start, length := number(row+8), number(row+16)
		if start != end {
			t.Errorf("%s begins at %d, not %d", s.ID(), start, end)
		}
		end = start + length
		if !bytes.Equal(file[start:end], n.Routes([]Square{s})[s]) {
			t.Errorf("%s has other streets than by itself", s.ID())
		}
	}
	if end != len(file) {
		t.Errorf("it ends at %d, and is %d long", end, len(file))
	}
}
