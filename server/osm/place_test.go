package osm

import "testing"

func TestWhatParkingCosts(t *testing.T) {
	at := func(tags Tags) element { return element{lat: 43.12345678, lon: -79.5, tags: tags} }
	for _, c := range []struct {
		name string
		tags Tags
		want string
	}{
		{"as it is written", Tags{"fee": "yes", "charge": "4  CAD/hour"}, `[43.12346,-79.5,2,0,"","4 CAD/hour"]`},
		{"a price says that it is paid", Tags{"charge": "$3", "name": "Lot 5"}, `[43.12346,-79.5,2,0,"Lot 5","$3"]`},
		{"free is free", Tags{"fee": "no", "charge": "4 CAD"}, `[43.12346,-79.5,1]`},
		{"nothing to pay is no price", Tags{"fee": "yes", "charge": "0 USD"}, `[43.12346,-79.5,2]`},
		{"a link is no price", Tags{"fee": "yes", "charge": "see https://example.org/2"}, `[43.12346,-79.5,2]`},
		{"without one, nothing is added", Tags{"name": "Lot 5"}, `[43.12346,-79.5,0,0,"Lot 5"]`},
	} {
		t.Run(c.name, func(t *testing.T) {
			got, err := lotOf(at(c.tags)).MarshalJSON()
			if err != nil || string(got) != c.want {
				t.Errorf("got %s, %v, want %s", got, err, c.want)
			}
		})
	}
}
