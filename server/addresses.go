package main

// Which country a block of internet addresses was given out in, from the list
// the five registries publish together every day.

import (
	"bufio"
	"encoding/binary"
	"errors"
	"io"
	"math/bits"
	"net/netip"
	"strconv"
	"strings"
)

// AddressBook knows the country of every /24.
type AddressBook struct {
	codes []string // "" first, for the blocks nobody has
	of    []uint8  // by /24, an index into codes
}

// ReadAddressBook reads the registries' list:
//
//	ripencc|SY|ipv4|5.0.0.0|65536|20120427|allocated|...
func ReadAddressBook(in io.Reader) (*AddressBook, error) {
	book := &AddressBook{codes: []string{""}, of: make([]uint8, 1<<24)}
	index := map[string]uint8{}
	lines := bufio.NewScanner(in)
	for lines.Scan() {
		f := strings.Split(lines.Text(), "|")
		if len(f) < 7 || f[2] != "ipv4" || len(f[1]) != 2 || f[1] == "ZZ" || (f[6] != "allocated" && f[6] != "assigned") {
			continue
		}
		start, err := netip.ParseAddr(f[3])
		count, err2 := strconv.Atoi(f[4])
		if err != nil || err2 != nil || !start.Is4() {
			continue
		}
		code := strings.ToUpper(f[1])
		i, known := index[code]
		if !known {
			if len(book.codes) > 255 {
				continue
			}
			i = uint8(len(book.codes))
			index[code] = i
			book.codes = append(book.codes, code)
		}
		b := start.As4()
		first := int(binary.BigEndian.Uint32(b[:]) >> 8)
		for block := first; block < min(first+(count+255)/256, 1<<24); block++ {
			book.of[block] = i
		}
	}
	if err := lines.Err(); err != nil {
		return nil, err
	}
	// Every country there is, near enough. Fewer is half a list.
	if len(book.codes) < 200 {
		return nil, errors.New("address list: too few countries")
	}
	return book, nil
}

// Count says how many /24s of set each country has.
func (b *AddressBook) Count(set *blockSet) map[string]int {
	counts := make([]int, len(b.codes))
	for i, word := range set {
		for ; word != 0; word &= word - 1 {
			counts[b.of[i*64+bits.TrailingZeros64(word)]]++
		}
	}
	by := make(map[string]int, len(counts))
	for i, n := range counts[1:] {
		by[b.codes[i+1]] = n
	}
	return by
}
