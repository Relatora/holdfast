package osm

import (
	"bytes"
	"encoding/binary"
)

// streetsMark begins a file of streets divided in squares. The app reads it in
// lib/routing/streets_file.dart.
const streetsMark = "HFSQ\x01"

// SquaresIn are the squares that an area touches, row by row from the north.
func SquaresIn(area Box) []Square {
	first, last := SquareAt(area.North, area.West), SquareAt(area.South, area.East)
	var found []Square
	for y := first.Y; y <= last.Y; y++ {
		for x := first.X; x <= last.X; x++ {
			found = append(found, Square{x, y})
		}
	}
	return found
}

// InSquares is the network of a large area in one file, so that a phone can have
// a country and read only the streets of a trip.
//
// After the mark comes the number of squares, and for each its x and y, where its
// pack begins in the file (in 64 bits: a large country can have more than 4 GB) and
// how long that is, the others in 32 bits, all with the lowest byte first. Then come the packs, as Routes makes them. Squares without streets
// are left out: of a desert country that is most of them.
func (n *Network) InSquares(area Box) []byte {
	all := SquaresIn(area)
	packs := n.Routes(all)
	empty := newPack().encode(n, []bool{})
	var full []Square
	size := 0
	for _, s := range all {
		if !bytes.Equal(packs[s], empty) {
			full = append(full, s)
			size += len(packs[s])
		}
	}
	at := len(streetsMark) + 4 + 20*len(full)
	out := make([]byte, 0, at+size)
	out = append(out, streetsMark...)
	out = binary.LittleEndian.AppendUint32(out, uint32(len(full)))
	for _, s := range full {
		out = binary.LittleEndian.AppendUint32(out, uint32(s.X))
		out = binary.LittleEndian.AppendUint32(out, uint32(s.Y))
		out = binary.LittleEndian.AppendUint64(out, uint64(at))
		out = binary.LittleEndian.AppendUint32(out, uint32(len(packs[s])))
		at += len(packs[s])
	}
	for _, s := range full {
		out = append(out, packs[s]...)
	}
	return out
}
