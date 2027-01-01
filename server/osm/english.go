package osm

import (
	"encoding/binary"
	"strings"
)

// The English names of what is called something else where it is: in Cairo the
// signs say "شارع التحرير", and a visitor types "Tahrir". OpenStreetMap often has
// both.

// englishName is what something is called in English, or in Latin letters, when
// its name doesn't say so already. "" when nobody has written it down.
func englishName(tag tagReader, name string) string {
	for _, key := range []string{"name:en", "int_name"} {
		english := strings.TrimSpace(tag(key))
		if english == "" || len(english) > 120 {
			continue
		}
		if strings.Contains(strings.ToLower(name), strings.ToLower(english)) {
			return ""
		}
		return english
	}
	return ""
}

const (
	partEnglish = 3

	// englishMark ends a pack that has them. What comes before it is how long
	// the list is, in four bytes, so that a search finds the list from the end
	// of the file and needn't read the streets first.
	englishMark = "HFEN"

	// mostEnglish is how many English names one name gets. Streets of one name
	// are written in several ways: "Tahrir Street", "El-Tahrir St.".
	mostEnglish = 3
)

// called notes another name for the street name with the number i, from 1.
func (p *pack) called(i uint64, english string) {
	if english == "" {
		return
	}
	have := p.english[i]
	if len(have) == mostEnglish {
		return
	}
	for _, known := range have {
		if strings.EqualFold(known, english) {
			return
		}
	}
	p.english[i] = append(have, english)
}

// englishPart writes the last part of a pack:
//
//	(number of the name, its English name)...   # the number as the difference
//	                                            # from the one before
//	the length of that in bytes, as four bytes, the lowest first
//	"HFEN"
//
// It is nil when there are none.
func (p *pack) englishPart() []byte {
	var w writer
	last := 0
	for i := range p.names {
		for _, english := range p.english[uint64(i+1)] {
			w.uint(uint64(i - last))
			w.text(english)
			last = i
		}
	}
	if w == nil {
		return nil
	}
	w = binary.LittleEndian.AppendUint32(w, uint32(len(w)))
	return append(w, englishMark...)
}
