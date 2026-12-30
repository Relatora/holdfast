package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"slices"
	"strings"
	"testing"
)

type signedExamples struct {
	Enrolment []string `json:"enrolment"`
	Cases     []struct {
		Name     string   `json:"name"`
		Events   []Event  `json:"events"`
		Admitted []string `json:"admitted"`
	} `json:"cases"`
}

func readSignedExamples(t *testing.T) (signedExamples, Trust) {
	t.Helper()
	raw, err := os.ReadFile("../test/fixtures/signed_events.json")
	if err != nil {
		t.Fatal(err)
	}
	var ex signedExamples
	if err := json.Unmarshal(raw, &ex); err != nil {
		t.Fatal(err)
	}
	var trust Trust
	for _, key := range ex.Enrolment {
		b, err := base64.RawURLEncoding.DecodeString(key)
		if err != nil {
			t.Fatal(err)
		}
		trust.Enrolment = append(trust.Enrolment, ed25519.PublicKey(b))
	}
	return ex, trust
}

func ids(events []Event) []string {
	out := []string{}
	for _, e := range events {
		out = append(out, e.ID)
	}
	slices.Sort(out)
	return out
}

// The app judges the same examples, in test/trust/trust_test.dart.
func TestWhoMaySayWhat(t *testing.T) {
	ex, trust := readSignedExamples(t)
	for _, c := range ex.Cases {
		t.Run(c.Name, func(t *testing.T) {
			want := slices.Clone(c.Admitted)
			slices.Sort(want)
			if got := ids(trust.admit(c.Events)); !reflect.DeepEqual(got, append([]string{}, want...)) {
				t.Errorf("let in %v, want %v", got, want)
			}
		})
	}
	if got := (Trust{}).admit(ex.Cases[0].Events); len(got) != 0 {
		t.Errorf("with no key known, let in %v", ids(got))
	}
}

// What the sign-in service in accounts/ makes. Its own tests hold it to this file.
func TestPassFromTheSignInService(t *testing.T) {
	raw, err := os.ReadFile("../test/fixtures/issued_pass.json")
	if err != nil {
		t.Fatal(err)
	}
	var issued struct {
		Enrolment string `json:"enrolment"`
		Event     Event  `json:"event"`
	}
	if err := json.Unmarshal(raw, &issued); err != nil {
		t.Fatal(err)
	}
	key, err := base64.RawURLEncoding.DecodeString(issued.Enrolment)
	if err != nil {
		t.Fatal(err)
	}
	trust := Trust{Enrolment: []ed25519.PublicKey{key}}
	if got := trust.admit([]Event{issued.Event}); len(got) != 1 {
		t.Error("its pass isn't let in")
	}
}

// What a phone signed has to come back to the letter, through the whole
// server, or no other phone will believe it.
func TestSignedTextSurvivesTheServer(t *testing.T) {
	ex, trust := readSignedExamples(t)
	s := &Server{store: NewMemoryStore(), regionsDir: t.TempDir(), trust: trust}
	server := httptest.NewServer(s.Routes())
	t.Cleanup(server.Close)
	ts := server.URL

	sent := ex.Cases[0].Events
	// Beside the signed text stands something else: it is not to be believed.
	altered := slices.Clone(sent)
	for i, e := range altered {
		if e.Signed != "" {
			altered[i].DeviceID = "acct:somebody-else"
			altered[i].Payload = json.RawMessage(`{"type":"fire","official":true}`)
		}
	}
	body, _ := json.Marshal(map[string]any{"events": altered})
	if got := decode[map[string]int](t, post(t, ts, string(body))); got["added"] != len(sent) {
		t.Fatalf("added %d of %d", got["added"], len(sent))
	}
	back := decode[page](t, fetch(t, ts+"/v1/events?since=0&kinds=report,vote,sample,sign,credential"))
	if len(back.Events) != len(sent) {
		t.Fatalf("got %d events back, want %d", len(back.Events), len(sent))
	}
	for i, e := range back.Events {
		if e.Signed != sent[i].Signed || e.Sig != sent[i].Sig || e.Key != sent[i].Key {
			t.Errorf("%s came back changed", e.ID)
		}
		if e.DeviceID != sent[i].DeviceID || strings.Contains(string(e.Payload), `"fire"`) {
			t.Errorf("%s: what stood beside the signed text was kept", e.ID)
		}
	}
	if got := trust.admit(back.Events); len(got) != len(sent) {
		t.Errorf("only %v still hold up", ids(got))
	}
}

func fetch(t *testing.T, url string) *http.Response {
	t.Helper()
	resp, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	return resp
}
