package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"flag"
	"image"
	"image/png"
	"math"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"
)

// currentsAnswer is what NOAA's server sends, with the speeds that flow says.
func currentsAnswer(day time.Time, flow func(lon, lat float64) (east, north float64)) []byte {
	var b bytes.Buffer
	b.WriteString("Dataset {\n  GRID {\n  } u_current;\n} noaacwBLENDEDNRTcurrentsDaily;\n\nData:\n")
	put := func(count int, value any) {
		binary.Write(&b, binary.BigEndian, [2]int32{int32(count), int32(count)})
		binary.Write(&b, binary.BigEndian, value)
	}
	lats, lons := make([]float32, currentsHigh), make([]float32, currentsWide)
	for i := range lats {
		lats[i] = -89.875 + float32(i)*0.5
	}
	for i := range lons {
		lons[i] = -179.875 + float32(i)*0.5
	}
	for part := range 2 {
		speeds := make([]float64, 0, currentsWide*currentsHigh)
		for _, lat := range lats {
			for _, lon := range lons {
				east, north := flow(float64(lon), float64(lat))
				speeds = append(speeds, []float64{east, north}[part])
			}
		}
		put(len(speeds), speeds)
		put(1, []float64{float64(day.Unix())})
		put(len(lats), lats)
		put(len(lons), lons)
	}
	return b.Bytes()
}

var update = flag.Bool("update", false, "write testdata/currents.png again")

// The app reads the same file in test/centre/sea_currents_test.dart, so that
// the two can't come to differ in which way is up, or east.
func TestTheAppReadsWhatThisWrites(t *testing.T) {
	day := time.Date(2026, 12, 29, 0, 0, 0, 0, time.UTC)
	inside := func(v, from, to float64) bool { return v > from && v < to }
	noaa := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write(currentsAnswer(day, func(lon, lat float64) (float64, float64) {
			switch {
			case inside(lon, -80, -60) && inside(lat, 30, 45):
				return 1.2, 0.6 // the Gulf Stream, to the north-east
			case inside(lon, 20, 35) && inside(lat, -40, -28):
				return -0.9, -0.7 // the Agulhas, to the south-west
			case inside(lon, -15, 50) && inside(lat, -28, 70):
				return math.NaN(), math.NaN()
			}
			return 0.1, 0
		}))
	}))
	defer noaa.Close()
	_, picture, err := (&seaCurrents{client: noaa.Client(), url: noaa.URL}).read(context.Background(), day)
	if err != nil {
		t.Fatal(err)
	}
	const file = "testdata/currents.png"
	if *update {
		var b bytes.Buffer
		if err := png.Encode(&b, picture); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(file, b.Bytes(), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	b, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	want, err := png.Decode(bytes.NewReader(b))
	if err != nil {
		t.Fatal(err)
	}
	for y := range currentsHigh {
		for x := range currentsWide {
			r, g, b, _ := picture.At(x, y).RGBA()
			wr, wg, wb, _ := want.At(x, y).RGBA()
			if r != wr || g != wg || b != wb {
				t.Fatalf("another picture at %d, %d: run with -update, and try the app's test", x, y)
			}
		}
	}
}

func TestSeaCurrentsBecomeAPicture(t *testing.T) {
	day := time.Date(2026, 12, 29, 0, 0, 0, 0, time.UTC)
	unknown := -214748.3648
	answer := currentsAnswer(day, func(lon, lat float64) (float64, float64) {
		switch {
		case lat > 60:
			return unknown, unknown // land
		case lat < -60:
			return math.NaN(), 0.1
		case lon < 0:
			return 0.75, 0 // east, a quarter of the fastest
		}
		return 0, -5 // south, and faster than any current
	})
	status := http.StatusOK
	noaa := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(status)
		w.Write(answer)
	}))
	defer noaa.Close()
	source := &seaCurrents{client: noaa.Client(), url: noaa.URL}
	now := day.Add(36 * time.Hour)
	got, picture, err := source.read(context.Background(), now)
	if err != nil {
		t.Fatal(err)
	}
	if !got.Equal(day) {
		t.Errorf("of %s, want %s", got, day)
	}
	img := picture.(*image.NRGBA)
	at := func(lon, lat float64) [3]uint8 {
		c := img.NRGBAAt(int(math.Round((lon+179.875)*2)), currentsHigh-1-int(math.Round((lat+89.875)*2)))
		return [3]uint8{c.R, c.G, c.B}
	}
	for _, want := range []struct {
		lon, lat float64
		pixel    [3]uint8
	}{
		{-40, 70, [3]uint8{}},
		{-40, -70, [3]uint8{}},
		{-40, 10, [3]uint8{192, 128, 255}}, // the root of a quarter: half way up
		{40, 10, [3]uint8{128, 1, 255}},
	} {
		if got := at(want.lon, want.lat); got != want.pixel {
			t.Errorf("at %v, %v: %v, want %v", want.lon, want.lat, got, want.pixel)
		}
	}

	// The same day again is nothing new.
	if _, again, err := source.read(context.Background(), now); again != nil || err != nil {
		t.Errorf("the same day: %v, %v", again != nil, err)
	}
	status = http.StatusServiceUnavailable
	if _, _, err := source.read(context.Background(), now); err == nil {
		t.Error("a server that is down is no error")
	}
}

func TestSeaCurrentsRefuseWhatTheyDontKnow(t *testing.T) {
	day := time.Date(2026, 12, 29, 0, 0, 0, 0, time.UTC)
	good := currentsAnswer(day, func(_, _ float64) (float64, float64) { return 0.1, 0.1 })
	other := bytes.Clone(good)
	copy(other[bytes.Index(other, []byte("\nData:\n"))+7:], []byte{0, 0, 0, 9, 0, 0, 0, 9})
	for name, answer := range map[string][]byte{
		"an error page": []byte("<html>Sorry</html>"),
		"half of it":    good[:len(good)/2],
		"another grid":  other,
		"no sea": currentsAnswer(day, func(_, _ float64) (float64, float64) {
			return math.NaN(), math.NaN()
		}),
		"next month": currentsAnswer(day.AddDate(0, 1, 0), func(_, _ float64) (float64, float64) { return 0.1, 0.1 }),
	} {
		noaa := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write(answer) }))
		source := &seaCurrents{client: noaa.Client(), url: noaa.URL}
		if _, picture, err := source.read(context.Background(), day.Add(36*time.Hour)); err == nil || picture != nil {
			t.Errorf("%s: taken", name)
		}
		noaa.Close()
	}
	if strings.Contains(currentsURL, " ") {
		t.Error("the address has a space in it")
	}
}
