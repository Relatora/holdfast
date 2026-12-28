# Sign-in, and reports nobody can fake in bulk

Approved 2026-12-24. Step 1 is built. On 2026-12-26 the sign-in service moved
from Supabase to Cloudflare, as the operator chose. What people see, the keys and
the rules are as approved.

Two aims: every report and vote belongs to an account, and whoever breaks into
the map server still can't make events up. It should cost as little as possible
until there is an audience.

## Decided

By the operator on 2026-12-24:

1. **Google and Facebook first.** Email is added once there is a domain name and
   the paid plan, which sending email to the public needs.
2. **A grave report backed only by new members** goes in the panel at once, "3 new
   members report a tsunami, not official", and doesn't fill the screen.
3. **Official alerts are signed at the sign-in service**, by its scheduled jobs, if
   those turn out to work. See "The feeds machine".

## What people see

**The first time the app opens**, after the introduction, it asks once:

> **Sign in to report**
> With an account you can report what you see and confirm what others report.
> Without one you can view only: the map, warnings and directions all work.
>
> Continue with Google · Continue with Facebook · Use an email address
> **Not now, view only**

- Not now is a full-size button, and the app doesn't ask again by itself.
- The menu then says "View only" with **Sign in** beside it.
- Report, "Still there", "It's gone" and Add a reading stay where they are. A
  tap says that these need an account and why ("so that fakes can be traced
  and stopped"), with **Sign in** and **Not now**. Nothing typed is lost.
- With no signal it says that signing in needs the internet once, and that
  everything else goes on working.
- Drills and "Would you survive?" need no account: they send nothing.

**Once signed in, it stays that way** until the person signs out, on phone and
PC. No signal never signs anyone out. An account has a list of its devices,
each with **Sign out**. Changing the email or password, and deleting the
account, ask for the sign-in again.

Other people never see a name or an email address, only what they see today:
how reliable this reporter has been.

## Who holds which key

The rule behind all of it: **the map server holds no key that anything
trusts.** It stores and passes on. Phones check for themselves.

| Key | Signs | Kept | If stolen |
|---|---|---|---|
| Root (the operator's) | The keys below, and the block list | Offline: on the operator's PC and one backup | Everything. It is never on a server, and never needed day to day |
| Enrolment | "This phone key belongs to a real account" (a pass) | At the sign-in service, not on the map server | Fake accounts, until the root replaces it |
| Feeds | Earthquakes, fires, eruptions | On the machine that reads the feeds, not the map server | Fake official alerts, until the root replaces it |
| Phone | One device's reports and votes | The phone's or PC's protected storage | One device's name, until it is blocked |

The app has two root public keys built in, the second a spare, so that losing
one doesn't mean losing every installed app.

### A report's way

1. On sign-in the app makes a key pair (Ed25519). The private half never
   leaves the device.
2. The enrolment job at the sign-in service checks that the account is real (a
   confirmed email, or Google or Facebook), isn't blocked and has few enough
   devices. It signs a **pass**: phone key, account number, date the account began, valid a year,
   renewed quietly when online.
3. Every report, vote, reading and training credential is signed on the phone.
   This works with no signal, and over a mesh later. The pass goes along once
   with each upload and not with every event, which would be heavy on a thin link.
4. The map server checks both, applies limits, stores and passes on.
5. **Every other phone checks both again.** What doesn't check out is dropped,
   whoever sent it.

The signature is over the exact bytes sent, which travel and are stored as
they are. Signing JSON and storing it as JSON would fail: Go escapes characters
and Postgres reorders keys. So the server also stops rewriting `official:
false`; an official event is one signed by the feeds key and nothing else.

**One account is one person, whatever it is signed in on.** Today "who" is the
device. The account number takes its place in every rule: one vote each, no
confirming your own report, taking it back, reliability. A second phone is not a
second witness.

What an account reports has an id that starts with the account number. Otherwise
somebody could sign a report of their own under the id of another's, and take its
place.

An app that has been offline for longer than its pass lasts renews it first and
sends after. Nobody lets in an event made after its pass ran out. What a mesh
should do, where there is nothing to renew with, is left for when there is one.

Checked events are remembered, and checking happens off the main thread, so a
first start with hundreds of events doesn't stutter.

### Staying signed in

The device's own key is what keeps it signed in. It signs each thing it asks the
sign-in service, with the time, and the service knows which account the key
belongs to. (The first plan had renewal codes, each good once. An answer lost on a
bad connection would have signed people out, and a copied code would have let
somebody else in.) There is no end date. A device can be signed out from another
one. A block takes effect on the server at once and on phones with the next block
list.

### When the sign-in service is down

The app asks whether it is there before it opens the browser, and says what is
wrong: the service, too many people at once, no internet, or offline mode. Each
message says that maps, directions and warnings go on, that nobody should wait
for it in danger, and has "Try again" and "Not now, view only". Whoever is signed
in notices nothing: a pass is renewed long before it runs out.

## Mass fakes

| Attack | What stops it | What is left |
|---|---|---|
| Map server broken into | It can't sign as a person, a feed or the operator. Phones drop what it makes up or changes | It can hold back or delay |
| It holds things back | A signed note every few minutes: "all feeds read at 14:05, block list number 12". Phones say how old it is, warn past 30 minutes, and know when a block list is missing | A held-back report from a person can't be noticed |
| It sends old events again | Events keep their signed time and number, so they are known already or long expired | - |
| Someone makes many accounts | Confirmed email or Google/Facebook, a check against scripts at sign-up, few devices each, limits by account and by network address | A patient attacker with real mailboxes |
| Sign-in service broken into | The root blocks everything enrolled since a date | Until that is noticed, fake accounts with valid passes |
| Feeds machine broken into | The root replaces its key. Phones cap what one feed can raise at once | Until that is noticed |
| Many fakes in one place | The rules below | A few people agreeing on a lie |

**Rules on the phone**, the same on every phone:

- An account is **new** for its first 7 days and until two of its reports were
  borne out: by an official source, or by an established account. New members
  can't make each other established, or a ring would need only a week.
- That needs a beginning. The operator vouches for the first ones by name, with
  the root key, and matches with official alerts add others anywhere on Earth.
- New members' reports show at once, because a flood doesn't wait. When only new
  members confirm one, it says "Confirmed by new members" and roads avoid it.
- What exists stays: a good record still counts for up to twice as much and a
  poor one for half. Training no longer adds weight by itself for a new member.
- **Detonation, tsunami, radiation, electromagnetic pulse and eruption** fill
  the screen once an official source or an established account agrees. With new
  members alone they are in the panel only. They are never hidden.
- When one area gets far more reports from new members than usual, they stay
  "not confirmed", and the panel says why.

The numbers are first guesses, kept in one file. They need real use.

**Limits on the server:** new accounts 5 reports a day, others 30; votes ten
times that. A few seconds between reports. Requests limited per address too.

**After an attack**, with the root key: block an account, everything from a
key since a date, or a list of events. That list is signed, reaches phones like
any event and works through any server. Daily copies of the log are kept
somewhere the map server can write to but not delete from.

**Not covered yet.** The world's picture (storms, floods, droughts) is signed
with the feeds from step 4. Internet outages take 120 MB of memory and 315 MB a
day to work out, so they stay on the map server at first: a break-in could draw a
false one on the globe, which warns nobody. Map downloads are built on the map
server and are unsigned too: a changed map could lead people the wrong way.
Signing them belongs with moving them to public storage, and has to be done
before that.

The block list and the root key must be in the first public version: an app
that doesn't know them can't be helped later. Until operator mode is built it
is a small command-line tool on the operator's PC.

## The feeds machine

Whatever signs official alerts must not be the map server, or the feeds key
falls with it.

| Where | Cost | Catch |
|---|---|---|
| Scheduled jobs at the sign-in service | None expected | Not tried, and 10 ms may be too short to read the larger feeds. Then one break-in there reaches both the feeds and the enrolment key |
| A PC at home, which only sends | None | While it is off or restarting there are no new official alerts, anywhere |
| A second small rented machine | Monthly | The cleanest |

## The sign-in service: Cloudflare

One small Worker (a program that runs at Cloudflare when it is asked something),
in `accounts/` in this repository, with a D1 database of its own. Checked against
Cloudflare's own pages on 2026-12-26:

| Free plan | | What it means here |
|---|---|---|
| Requests | 100,000 a day | Signing in takes about four, renewing a pass one |
| Work per request | 10 ms | Enough to sign a pass, to be measured in step 0 |
| Database | 500 MB, 100,000 rows written and 5 million read a day | An account is a few hundred bytes |
| Undo | 7 days back | A mistake in the database can be taken back |
| Check against scripts | Turnstile, unlimited | At sign-up |
| Email | Only to the operator's own addresses | No sign-in by email |
| Scheduled jobs | 5 | For the feeds, if they fit |

Past a daily limit, Cloudflare refuses until midnight UTC. Then nobody new can sign
in, and nothing else changes: a pass lasts a year, and maps, reports and warnings
don't go through here. The paid plan is US$5 a month, for 10 million requests and
3,000 emails.

**Signing in never happens inside the app.** Google refuses that, and it would let
the app see a password.

1. The app makes up a secret, and opens the normal browser at the Worker with
   that secret's fingerprint.
2. The Worker sends the browser on to Google or Facebook, and gets it back with
   who it is. Only the Worker talks to them, so each needs one registration for
   all platforms, and their secret keys are never in the app.
3. The Worker sends the browser back to the app with a code that is good only
   for a few minutes: on Windows to a door the app holds open on the PC itself
   (`127.0.0.1`), on Android by a link that only Holdfast can open.
4. The app trades code and secret for its pass, and proves that it has the key
   the pass is for. Somebody who catches the code has no use for it without the
   secret, and nobody can claim another's key.

Starting to sign in writes nothing to the database, so nobody can fill it that
way. The same address at Google and Facebook makes two accounts: Facebook doesn't
promise that it checked the address, and joining them would let one take over the
other.

It asks Google for the least there is: an account number, name and email
address. That needs no review by Google. Showing the name Holdfast on Google's page
does: it wants a privacy page on a domain of our own.

**What the database holds**

| | |
|---|---|
| Account | Number, the day it began, whether it is blocked |
| Way in | Google or Facebook, their number for the person, email address |
| Device | Its key's public half, a name such as "Windows PC", when it last renewed |
| Barred | A fingerprint of the way in, if a blocked account was deleted |

The name is not kept, because nothing shows it. Reports are not here either:
they stay on the map server (step 2).

**Why not the map server itself?** Whoever breaks into it would have the accounts
and the enrolment key too. **Why not Cloudflare for the reports as well?** They are
asked for by area, by every app, all the time, and the map server does that already.

## Privacy

- The sign-in service knows the email address. The map server and other people
  only ever see an account number. The operator can connect the two, to trace a
  fake.
- Reports by one account can be seen to be by the same one, as by device today.
  Reliability is built on that.
- Deleting the account happens on one web page, `/delete` at the sign-in
  service. The app's settings lead there, which Google Play allows, and so it also
  works for somebody who lost the phone, or who is blocked. The email address goes.
  Reports stay on the map until they run out; they carry the account number, which
  then leads to nobody. The map server still keeps the record of them (#383). A
  blocked address is kept as a fingerprint only, so that deleting isn't a way
  round a block. The privacy policy says all this.

## Order of work

Each its own issue and pull request. The map server doesn't go public before 1 to
5 are done.

0. **Prove the sign-in service.** The Worker is built and tested on a PC with a
   pretend Google (#372, `accounts/`). Then with the real one: Google sign-in from the unzipped
   Windows app and from the phone, still signed in after a restart, not signed
   out when a renewal fails for want of a signal, and a pass signed within the
   free plan's 10 ms.
1. **Signed events** (#14): keys, passes, exact bytes, checks on server and
   phone, account in place of device. Needs no outside accounts: tested with a test
   key. Unsigned reports are still accepted, or this release would end reporting.
2. **Saved database** (#28).
3. **Sign-in and view only**: the screen, enrolment, devices, delete. From here on
   unsigned reports are refused.
4. **Official feeds signed on their own**, and "how old is this".
5. **Limits, block list and the operator's tool.**
6. **New accounts and unusual numbers** on phones.
7. Then hosting, and later operator mode.

From step 3 older versions of the app can view but not report. Reports made before
that have no owner and aren't carried over.

## Needs the operator

Only the operator can do these, and none is needed for step 1:

- For step 0: an account at Cloudflare and one at Google Cloud, both free. Google
  gives a secret key, which the operator types into Cloudflare, and nowhere else.
- For step 3: one at Meta, a public page for the privacy policy and for deleting
  an account (the website will do), and for email a domain and the paid plan.
- For step 5: a safe place for the root key's backup, away from the PC.

## How it is tested

- A **hostile server** in the test suite: it changes reports, invents people
  and official alerts, repeats old ones, hides the block list. The phone must
  show none of it, and must say when it is out of date.
- Two devices of one account can't confirm each other's report, and a ring of new
  accounts never becomes established.
- The same signed example checked by the Go and the Dart code.
- Sign-in on the phone and on Windows with real accounts, by the operator.
- No signal for longer than a pass lasts: still signed in, reports kept, the pass
  renewed first and the reports sent after.
