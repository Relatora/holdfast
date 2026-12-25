// Package osm reads OpenStreetMap country files and turns them into the packs
// Holdfast's apps download: streets for directions and places for search.
//
// It is the Go counterpart of tool/build_routing.py and tool/import_pois.py,
// which ask the public Overpass servers. Those are shared and ask apps not to
// build on them, and they can't answer for more than a city. A country file
// holds everything, and one reading of it serves every area inside.
package osm

import (
	"bytes"
	"compress/zlib"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"sync"
)

// The PBF format, as far as it is needed here
// (https://wiki.openstreetmap.org/wiki/PBF_Format): a file is a row of blobs,
// each compressed on its own, holding about 8,000 nodes, ways or relations.
// In a sorted file all nodes come first, then all ways, then all relations.
// That is what lets a File be read backwards by kind: relations tell which
// ways matter, and ways tell which of the hundred million nodes do.

// kind is what a blob holds.
type kind int

const (
	kindNodes kind = iota
	kindWays
	kindRelations
)

// blob is where one compressed block lies in the file.
type blob struct {
	offset int64
	size   int
}

// File is an open country file.
type File struct {
	file  *os.File
	blobs []blob
	// firstWay and firstRelation divide blobs by kind.
	firstWay, firstRelation int
}

var errUnsorted = errors.New("the file isn't sorted by type, so it can't be read by kind")

// Open finds the blobs of a country file and which kind each is, without
// decompressing more than a few of them.
func Open(path string) (*File, error) {
	file, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	f := &File{file: file}
	if err := f.index(); err != nil {
		file.Close()
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	return f, nil
}

func (f *File) Close() error { return f.file.Close() }

func (f *File) index() error {
	info, err := f.file.Stat()
	if err != nil {
		return err
	}
	var offset int64
	length := make([]byte, 4)
	for offset < info.Size() {
		if _, err := f.file.ReadAt(length, offset); err != nil {
			return fmt.Errorf("cut off at byte %d: %w", offset, err)
		}
		n := int64(binary.BigEndian.Uint32(length))
		if n > 64<<10 {
			return fmt.Errorf("not a PBF file: a header of %d bytes", n)
		}
		header := make([]byte, n)
		if _, err := f.file.ReadAt(header, offset+4); err != nil {
			return fmt.Errorf("cut off at byte %d: %w", offset, err)
		}
		var name string
		var size int64
		err := fields(header, func(number int, value uint64, data []byte) error {
			switch number {
			case 1:
				name = string(data)
			case 3:
				size = int64(value)
			}
			return nil
		})
		if err != nil {
			return err
		}
		offset += 4 + n
		if size < 0 || size > 32<<20 || offset+size > info.Size() {
			return fmt.Errorf("cut off: a block of %d bytes at %d", size, offset)
		}
		here := blob{offset, int(size)}
		switch name {
		case "OSMHeader":
			if err := f.checkHeader(here); err != nil {
				return err
			}
		case "OSMData":
			f.blobs = append(f.blobs, here)
		}
		offset += size
	}
	// Sorted, so halving finds where each kind begins.
	if f.firstWay, err = f.firstOf(kindWays); err != nil {
		return err
	}
	f.firstRelation, err = f.firstOf(kindRelations)
	return err
}

// checkHeader refuses files with features this reader doesn't know, and those
// that aren't sorted.
func (f *File) checkHeader(b blob) error {
	data, err := f.unpack(b)
	if err != nil {
		return err
	}
	sorted := false
	err = fields(data, func(number int, _ uint64, data []byte) error {
		feature := string(data)
		switch {
		case number == 4 && feature != "OsmSchema-V0.6" && feature != "DenseNodes":
			return fmt.Errorf("needs %q, which this reader doesn't know", feature)
		case number == 5 && feature == "Sort.Type_then_ID":
			sorted = true
		}
		return nil
	})
	if err == nil && !sorted {
		err = errUnsorted
	}
	return err
}

// firstOf is the index of the first blob of a kind or a later one.
func (f *File) firstOf(wanted kind) (int, error) {
	low, high := 0, len(f.blobs)
	for low < high {
		middle := (low + high) / 2
		data, err := f.unpack(f.blobs[middle])
		if err != nil {
			return 0, err
		}
		b, err := parseBlock(data)
		if err != nil {
			return 0, err
		}
		if b.kind() < wanted {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low, nil
}

// unpack reads and decompresses one blob.
func (f *File) unpack(b blob) ([]byte, error) {
	raw := make([]byte, b.size)
	if _, err := f.file.ReadAt(raw, b.offset); err != nil {
		return nil, err
	}
	var plain, packed []byte
	var size uint64
	err := fields(raw, func(number int, value uint64, data []byte) error {
		switch number {
		case 1:
			plain = data
		case 2:
			size = value
		case 3:
			packed = data
		case 4, 5, 6, 7:
			return errors.New("compressed in a way this reader doesn't know")
		}
		return nil
	})
	if err != nil || plain != nil {
		return plain, err
	}
	if size > 64<<20 {
		return nil, fmt.Errorf("a block of %d bytes", size)
	}
	reader, err := zlib.NewReader(bytes.NewReader(packed))
	if err != nil {
		return nil, err
	}
	out := make([]byte, size)
	_, err = io.ReadFull(reader, out)
	return out, err
}

// blobsOf are the blobs holding one kind.
func (f *File) blobsOf(k kind) []blob {
	switch k {
	case kindNodes:
		return f.blobs[:f.firstWay]
	case kindWays:
		return f.blobs[f.firstWay:f.firstRelation]
	default:
		return f.blobs[f.firstRelation:]
	}
}

// each decodes every block of a kind on several processor cores, and hands
// what decode makes of each to collect in the order of the file, one at a
// time. Few blocks are in memory at once.
func each[T any](f *File, k kind, workers int, decode func(*block) (T, error), collect func(T)) error {
	type result struct {
		value T
		err   error
	}
	blobs := f.blobsOf(k)
	// One channel per block, queued in the file's order. The queue's length
	// is what limits how far decoding runs ahead of collecting.
	queue := make(chan chan result, 2*workers)
	jobs := make(chan func())
	stop := make(chan struct{})
	var running sync.WaitGroup
	for range workers {
		running.Go(func() {
			for job := range jobs {
				job()
			}
		})
	}
	go func() {
		defer close(queue)
		defer close(jobs)
		for _, b := range blobs {
			done := make(chan result, 1)
			job := func() {
				var r result
				data, err := f.unpack(b)
				if err == nil {
					var parsed *block
					if parsed, err = parseBlock(data); err == nil {
						r.value, err = decode(parsed)
					}
				}
				r.err = err
				done <- r
			}
			select {
			case queue <- done:
			case <-stop:
				return
			}
			select {
			case jobs <- job:
			case <-stop:
				done <- result{}
				return
			}
		}
	}()
	var failed error
	for done := range queue {
		if failed != nil {
			continue
		}
		r := <-done
		if r.err != nil {
			failed = r.err
			close(stop)
			continue
		}
		collect(r.value)
	}
	running.Wait()
	return failed
}

// ---- blocks ------------------------------------------------------------------

// block is a decompressed blob. Its parts are only decoded when asked for.
type block struct {
	strings [][]byte
	groups  [][]byte
	// Positions are offset + granularity × value, in billionths of a degree.
	granularity          int64
	latOffset, lonOffset int64
}

func parseBlock(data []byte) (*block, error) {
	b := &block{granularity: 100}
	err := fields(data, func(number int, value uint64, data []byte) error {
		switch number {
		case 1:
			return fields(data, func(_ int, _ uint64, text []byte) error {
				b.strings = append(b.strings, text)
				return nil
			})
		case 2:
			b.groups = append(b.groups, data)
		case 17:
			b.granularity = int64(value)
		case 19:
			b.latOffset = int64(value)
		case 20:
			b.lonOffset = int64(value)
		}
		return nil
	})
	return b, err
}

// kind is what the block's first group holds; writers never mix them.
func (b *block) kind() kind {
	found := kindNodes
	for _, group := range b.groups {
		fields(group, func(number int, _ uint64, _ []byte) error {
			switch number {
			case 3:
				found = kindWays
			case 4:
				found = kindRelations
			}
			return io.EOF // the first field is enough
		})
		break
	}
	return found
}

// position turns stored values into ten-millionths of a degree, the
// resolution of OpenStreetMap itself.
func (b *block) position(lat, lon int64) (int32, int32) {
	return int32((b.latOffset + b.granularity*lat) / 100), int32((b.lonOffset + b.granularity*lon) / 100)
}

// Tags are an element's keys and values.
type Tags map[string]string

// tagSource gives an element's tags without building a map, for the many
// elements that turn out not to matter.
type tagSource struct {
	block      *block
	keys, vals []uint64
}

// get is the value of key, or nil.
func (t tagSource) get(key string) []byte {
	for i, k := range t.keys {
		if i < len(t.vals) && string(t.block.text(k)) == key {
			return t.block.text(t.vals[i])
		}
	}
	return nil
}

func (t tagSource) all() Tags {
	tags := make(Tags, len(t.keys))
	for i, k := range t.keys {
		if i < len(t.vals) {
			tags[string(t.block.text(k))] = string(t.block.text(t.vals[i]))
		}
	}
	return tags
}

func (b *block) text(index uint64) []byte {
	if index >= uint64(len(b.strings)) {
		return nil
	}
	return b.strings[index]
}

// nodes calls visit for every node. tags is empty for the many without any.
// Its slices are reused for the next node.
func (b *block) nodes(visit func(id int64, lat, lon int32, tags tagSource)) error {
	for _, group := range b.groups {
		err := fields(group, func(number int, _ uint64, data []byte) error {
			switch number {
			case 1:
				return b.plainNode(data, visit)
			case 2:
				return b.denseNodes(data, visit)
			}
			return nil
		})
		if err != nil {
			return err
		}
	}
	return nil
}

func (b *block) plainNode(data []byte, visit func(int64, int32, int32, tagSource)) error {
	var id, lat, lon int64
	tags := tagSource{block: b}
	err := fields(data, func(number int, value uint64, data []byte) (err error) {
		switch number {
		case 1:
			id = unzigzag(value)
		case 2:
			tags.keys, err = varints(data, tags.keys)
		case 3:
			tags.vals, err = varints(data, tags.vals)
		case 8:
			lat = unzigzag(value)
		case 9:
			lon = unzigzag(value)
		}
		return err
	})
	if err != nil {
		return err
	}
	y, x := b.position(lat, lon)
	visit(id, y, x, tags)
	return nil
}

// denseNodes decodes nodes packed as columns, each value as the difference
// from the one before.
func (b *block) denseNodes(data []byte, visit func(int64, int32, int32, tagSource)) error {
	var ids, lats, lons, keyVals []byte
	err := fields(data, func(number int, _ uint64, data []byte) error {
		switch number {
		case 1:
			ids = data
		case 8:
			lats = data
		case 9:
			lons = data
		case 10:
			keyVals = data
		}
		return nil
	})
	if err != nil {
		return err
	}
	var id, lat, lon int64
	tags := tagSource{block: b}
	for len(ids) > 0 {
		var step [3]int64
		for i, column := range []*[]byte{&ids, &lats, &lons} {
			value, n := binary.Uvarint(*column)
			if n <= 0 {
				return errTruncated
			}
			step[i], *column = unzigzag(value), (*column)[n:]
		}
		id, lat, lon = id+step[0], lat+step[1], lon+step[2]
		// key, value, key, value, ... and a zero after each node.
		tags.keys, tags.vals = tags.keys[:0], tags.vals[:0]
		for len(keyVals) > 0 {
			key, n := binary.Uvarint(keyVals)
			if n <= 0 {
				return errTruncated
			}
			keyVals = keyVals[n:]
			if key == 0 {
				break
			}
			value, n := binary.Uvarint(keyVals)
			if n <= 0 {
				return errTruncated
			}
			keyVals = keyVals[n:]
			tags.keys, tags.vals = append(tags.keys, key), append(tags.vals, value)
		}
		y, x := b.position(lat, lon)
		visit(id, y, x, tags)
	}
	return nil
}

// ways calls visit for every way. refs returns the ids of its nodes, decoded
// only when called.
func (b *block) ways(visit func(id int64, tags tagSource, refs func() ([]int64, error)) error) error {
	return b.elements(3, func(id int64, tags tagSource, data map[int][]byte) error {
		return visit(id, tags, func() ([]int64, error) { return deltas(data[8]) })
	})
}

// memberKind is what a relation's member is.
type memberKind uint64

const (
	memberNode memberKind = iota
	memberWay
	memberRelation
)

// member is one of a relation's: what it is, and what for.
type member struct {
	kind memberKind
	id   int64
	role string
}

// relations calls visit for every relation. members are decoded only when
// called.
func (b *block) relations(visit func(id int64, tags tagSource, members func() ([]member, error)) error) error {
	return b.elements(4, func(id int64, tags tagSource, data map[int][]byte) error {
		return visit(id, tags, func() ([]member, error) {
			ids, err := deltas(data[9])
			if err != nil {
				return nil, err
			}
			kinds, err1 := varints(data[10], nil)
			roles, err2 := varints(data[8], nil)
			if err1 != nil || err2 != nil || len(kinds) != len(ids) || len(roles) != len(ids) {
				return nil, errTruncated
			}
			members := make([]member, len(ids))
			for i, id := range ids {
				members[i] = member{memberKind(kinds[i]), id, string(b.text(roles[i]))}
			}
			return members, nil
		})
	})
}

// elements walks the ways (group field 3) or relations (4), which share the
// layout of their id and tags.
func (b *block) elements(field int, visit func(id int64, tags tagSource, data map[int][]byte) error) error {
	tags := tagSource{block: b}
	columns := map[int][]byte{}
	for _, group := range b.groups {
		err := fields(group, func(number int, _ uint64, element []byte) error {
			if number != field {
				return nil
			}
			var id int64
			clear(columns)
			tags.keys, tags.vals = tags.keys[:0], tags.vals[:0]
			err := fields(element, func(number int, value uint64, data []byte) (err error) {
				switch number {
				case 1:
					id = int64(value)
				case 2:
					tags.keys, err = varints(data, tags.keys)
				case 3:
					tags.vals, err = varints(data, tags.vals)
				default:
					columns[number] = data
				}
				return err
			})
			if err != nil {
				return err
			}
			return visit(id, tags, columns)
		})
		if err != nil {
			return err
		}
	}
	return nil
}

// ---- protocol buffers --------------------------------------------------------

var errTruncated = errors.New("a block ends too soon")

// fields calls visit for each field of a protocol buffer message: value for
// numbers, data for everything with a length. io.EOF from visit ends it early.
func fields(message []byte, visit func(number int, value uint64, data []byte) error) error {
	for len(message) > 0 {
		key, n := binary.Uvarint(message)
		if n <= 0 {
			return errTruncated
		}
		message = message[n:]
		var value uint64
		var data []byte
		switch key & 7 {
		case 0:
			if value, n = binary.Uvarint(message); n <= 0 {
				return errTruncated
			}
			message = message[n:]
		case 1, 5:
			size := 8
			if key&7 == 5 {
				size = 4
			}
			if len(message) < size {
				return errTruncated
			}
			message = message[size:]
		case 2:
			length, n := binary.Uvarint(message)
			if n <= 0 || length > uint64(len(message)-n) {
				return errTruncated
			}
			data, message = message[n:n+int(length)], message[n+int(length):]
		default:
			return fmt.Errorf("a field of unknown type %d", key&7)
		}
		if err := visit(int(key>>3), value, data); err == io.EOF {
			return nil
		} else if err != nil {
			return err
		}
	}
	return nil
}

// varints appends a packed row of numbers to out.
func varints(data []byte, out []uint64) ([]uint64, error) {
	for len(data) > 0 {
		value, n := binary.Uvarint(data)
		if n <= 0 {
			return out, errTruncated
		}
		out, data = append(out, value), data[n:]
	}
	return out, nil
}

// deltas decodes a packed row of signed differences into the numbers.
func deltas(data []byte) ([]int64, error) {
	count := 0
	for _, b := range data {
		if b < 0x80 {
			count++ // the last byte of a number
		}
	}
	out := make([]int64, 0, count)
	var sum int64
	for len(data) > 0 {
		value, n := binary.Uvarint(data)
		if n <= 0 {
			return nil, errTruncated
		}
		sum += unzigzag(value)
		out, data = append(out, sum), data[n:]
	}
	return out, nil
}

func unzigzag(value uint64) int64 { return int64(value>>1) ^ -int64(value&1) }
