package osm

import (
	"encoding/binary"
	"slices"
	"strings"
	"testing"
)

func TestEnglishNames(t *testing.T) {
	for _, c := range []struct {
		tags Tags
		want string
	}{
		{Tags{"name": "شارع التحرير", "name:en": "Tahrir Street"}, "Tahrir Street"},
		{Tags{"name": "新宿駅", "int_name": "Shinjuku"}, "Shinjuku"},
		{Tags{"name": "Köln", "name:en": "Cologne", "int_name": "Koeln"}, "Cologne"},
		// It says so already.
		{Tags{"name": "Main Street", "name:en": "Main Street"}, ""},
		{Tags{"name": "فندق Ramses Hilton", "name:en": "ramses hilton"}, ""},
		{Tags{"name": "شارع التحرير", "name:en": "  "}, ""},
		{Tags{"name": "شارع", "name:en": strings.Repeat("x", 121)}, ""},
		{Tags{"name": "شارع"}, ""},
	} {
		tag := func(key string) string { return c.tags[key] }
		if got := englishName(tag, c.tags["name"]); got != c.want {
			t.Errorf("%v: %q, not %q", c.tags, got, c.want)
		}
	}
	p, ok := placeOf(element{'n', 1, placeRole, Tags{"amenity": "hospital", "name": "القصر العينى", "name:en": "Kasr Al Ainy"}, 30, 31})
	if !ok || p.Name != "القصر العينى" || p.Tags["name:en"] != "Kasr Al Ainy" {
		t.Errorf("the hospital is %v", p)
	}
	r, _ := roadOf(1, func(key string) string {
		return Tags{"highway": "residential", "name": "شارع التحرير", "name:en": "Tahrir Street"}[key]
	}, false)
	if r.english != "Tahrir Street" {
		t.Errorf("the street is %q", r.english)
	}
	if r, _ = roadOf(1, func(key string) string {
		return Tags{"highway": "primary", "ref": "75", "name:en": "Ring Road"}[key]
	}, false); r.name != "75" || r.english != "" {
		t.Errorf("a street without a name is %q, %q", r.name, r.english)
	}
}

// The list is found from the end of the file, as the app does.
func TestEnglishPart(t *testing.T) {
	p := newPack()
	p.names = []string{"a", "b", "c"}
	for _, english := range []string{"One", "one", "", "Uno", "Un", "Eins"} {
		p.called(1, english)
	}
	p.called(3, "Three")
	part := p.englishPart()
	if string(part[len(part)-4:]) != "HFEN" {
		t.Fatalf("it ends with %q", part[len(part)-4:])
	}
	rows := part[:len(part)-8]
	if n := binary.LittleEndian.Uint32(part[len(part)-8:]); int(n) != len(rows) {
		t.Fatalf("it says %d bytes, and has %d", n, len(rows))
	}
	var got []string
	for name := 0; len(rows) > 0; {
		name += int(rows[0])
		end := 2 + int(rows[1])
		got = append(got, p.names[name]+"="+string(rows[2:end]))
		rows = rows[end:]
	}
	if want := []string{"a=One", "a=Uno", "a=Un", "c=Three"}; !slices.Equal(got, want) {
		t.Errorf("%v, not %v", got, want)
	}
	if newPack().englishPart() != nil {
		t.Error("a list of nothing")
	}
}
