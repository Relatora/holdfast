package main

// Who said it. A report or vote may be signed by the phone it was made on,
// and a pass says which account that phone's key belongs to.
//
// This server checks both so that junk is stopped early, but nobody relies
// on it: every phone checks again, with the same rules, in lib/trust. That
// is the point. Whoever breaks in here can hold events back, but can't make
// up or change what an account said. The two sides are held to the same
// examples in test/fixtures/signed_events.json.

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
)

const (
	// accountPrefix starts every account number. A phone without an account
	// goes by a random id, which never looks like this.
	accountPrefix = "acct:"

	// What is signed starts with one of these, so that a signature made for
	// one purpose is worth nothing for another.
	eventContext = "holdfast event 1\n"
	passContext  = "holdfast pass 1\n"
)

// accountNumber allows no colon after the prefix: what an account reports is
// called "<account>:<something>", and must not read as another account's.
var accountNumber = regexp.MustCompile(`^acct:[A-Za-z0-9_-]{1,40}\z`)

var errUntrusted = errors.New("not to be trusted")

// Pass says that a phone's key belongs to an account. The sign-in service
// signs it, with a key this server doesn't have.
type Pass struct {
	Key     string    `json:"key"`
	Account string    `json:"account"`
	Since   time.Time `json:"since"` // when the account was opened
	Until   time.Time `json:"until"`
}

// passPayload is how a pass travels: as a "credential" event, which servers
// and apps from before passes already store and ignore.
type passPayload struct {
	Type string `json:"type"` // "pass"
	Pass string `json:"pass"` // the exact text that was signed
	Sig  string `json:"sig"`
}

// Trust holds the sign-in service's public keys. More than one while a new
// key takes over from an old one; none means no account can speak here yet.
type Trust struct {
	Enrolment []ed25519.PublicKey
}

func fromBase64(s string, size int) ([]byte, error) {
	b, err := base64.RawURLEncoding.Strict().DecodeString(s)
	if err != nil || len(b) != size {
		return nil, fmt.Errorf("%w: bad key or signature", errUntrusted)
	}
	return b, nil
}

// readPass returns the pass in e, or false if e isn't about one.
func (t Trust) readPass(e Event) (Pass, bool, error) {
	var p passPayload
	if e.Kind != "credential" || json.Unmarshal(e.Payload, &p) != nil || p.Type != "pass" {
		return Pass{}, false, nil
	}
	sig, err := fromBase64(p.Sig, ed25519.SignatureSize)
	if err != nil {
		return Pass{}, true, err
	}
	signed := false
	for _, key := range t.Enrolment {
		signed = signed || ed25519.Verify(key, []byte(passContext+p.Pass), sig)
	}
	if !signed {
		return Pass{}, true, fmt.Errorf("%w: the pass isn't from the sign-in service", errUntrusted)
	}
	var pass Pass
	if err := json.Unmarshal([]byte(p.Pass), &pass); err != nil {
		return Pass{}, true, fmt.Errorf("%w: unreadable pass", errUntrusted)
	}
	if !accountNumber.MatchString(pass.Account) || e.DeviceID != pass.Account {
		return Pass{}, true, fmt.Errorf("%w: the pass is for another account", errUntrusted)
	}
	return pass, true, nil
}

// open checks a signed event and returns what was signed. Everything is read
// from the signed text; what stands beside it is only there for apps from
// before signing, and is replaced.
func open(e Event, passes map[string]Pass) (Event, error) {
	key, err := fromBase64(e.Key, ed25519.PublicKeySize)
	if err != nil {
		return Event{}, err
	}
	sig, err := fromBase64(e.Sig, ed25519.SignatureSize)
	if err != nil {
		return Event{}, err
	}
	if !ed25519.Verify(key, []byte(eventContext+e.Signed), sig) {
		return Event{}, fmt.Errorf("%w: the signature doesn't fit", errUntrusted)
	}
	pass, known := passes[e.Key]
	if !known {
		return Event{}, fmt.Errorf("%w: no pass for this key", errUntrusted)
	}
	var said Event
	if err := json.Unmarshal([]byte(e.Signed), &said); err != nil {
		return Event{}, fmt.Errorf("%w: unreadable event", errUntrusted)
	}
	if err := validate(said); err != nil {
		return Event{}, err
	}
	if said.At.After(pass.Until) {
		return Event{}, fmt.Errorf("%w: the pass had run out", errUntrusted)
	}
	if err := speaksFor(said, pass.Account); err != nil {
		return Event{}, err
	}
	said.Signed, said.Sig, said.Key = e.Signed, e.Sig, e.Key
	return said, nil
}

// about is the part of a payload that says who made something, and what.
type about struct {
	ID         string `json:"id"`
	DeviceID   string `json:"deviceId"`
	ReportedBy string `json:"reportedBy"`
	Official   bool   `json:"official"`
}

// speaksFor says whether e is something account may say: in its own name,
// about its own report or somebody else's hazard, and never officially.
func speaksFor(e Event, account string) error {
	var a about
	if err := json.Unmarshal(e.Payload, &a); err != nil {
		return fmt.Errorf("%w: unreadable payload", errUntrusted)
	}
	switch {
	case e.DeviceID != account:
		return fmt.Errorf("%w: signed in another's name", errUntrusted)
	case a.Official:
		return fmt.Errorf("%w: a person can't be official", errUntrusted)
	}
	switch e.Kind {
	case "report", "sample", "sign":
		// The id starts with the account, so that nobody can put a report of
		// their own in the place of somebody else's.
		if a.ReportedBy != account || a.ID != e.HazardID || !strings.HasPrefix(e.HazardID, account+":") {
			return fmt.Errorf("%w: a report under another's name or id", errUntrusted)
		}
	case "vote":
		if a.DeviceID != account {
			return fmt.Errorf("%w: a vote in another's name", errUntrusted)
		}
	case "credential":
		if e.HazardID != "credential:"+account {
			return fmt.Errorf("%w: another's credential", errUntrusted)
		}
	default:
		return fmt.Errorf("%w: unknown kind", errUntrusted)
	}
	return nil
}

// claimsAccount says whether an unsigned event passes itself off as an
// account's.
func claimsAccount(e Event) bool {
	var a about
	_ = json.Unmarshal(e.Payload, &a)
	for _, name := range []string{e.DeviceID, a.DeviceID, a.ReportedBy} {
		if strings.HasPrefix(name, accountPrefix) {
			return true
		}
	}
	// Anyone may vote on an account's report, but not bring one.
	return e.Kind != "vote" && strings.HasPrefix(e.HazardID, accountPrefix)
}

// admit returns the events of one upload that may go into the log. A signed
// event needs its key's pass in the same upload, so nothing has to be looked
// up. Unsigned ones are still let in, until people can sign in.
//
// The rest are left out and not refused, for the reason fromPublic gives.
func (t Trust) admit(events []Event) []Event {
	passes := map[string]Pass{}
	isPass := make([]bool, len(events))
	kept := make([]Event, 0, len(events))
	for i, e := range events {
		pass, about, err := t.readPass(e)
		isPass[i] = about
		if !about || err != nil {
			continue
		}
		if old, known := passes[pass.Key]; !known || pass.Until.After(old.Until) {
			passes[pass.Key] = pass
		}
		// Before anything it vouches for, so that phones read it first.
		e.Signed, e.Sig, e.Key = "", "", ""
		kept = append(kept, e)
	}
	for i, e := range events {
		switch {
		case isPass[i]:
		case e.Signed != "":
			if said, err := open(e, passes); err == nil {
				kept = append(kept, said)
			}
		case !claimsAccount(e):
			e.Sig, e.Key = "", ""
			kept = append(kept, e)
		}
	}
	return kept
}
