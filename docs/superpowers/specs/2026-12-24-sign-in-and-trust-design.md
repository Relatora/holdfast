# Sign-in, and reports nobody can fake in bulk

Draft for approval, 2026-12-24.

Two aims: every report and vote belongs to an account, and whoever breaks into
the map server still can't make events up. It should cost as little as possible
until there is an audience.

## To decide

1. **Email addresses from day one?** They need a mail service, and most likely a
   domain name of our own, which is paid by the year. Google and Facebook need
   neither for signing in. *Suggested:* build all three, switch email on once
   there is a domain. The map server needs one before it goes public anyway.
2. **A grave report backed only by new members.** Say a tsunami, in a place where
   nobody has used Holdfast for long. *Suggested:* it goes in the panel at once,
   "3 new members report a tsunami, not official", and doesn't fill the screen.
   The other way: it fills the screen with the same words. Fewer real ones
   missed, and easier to abuse.
3. **Where official alerts are signed.** See "The feeds machine". *Suggested:*
   try the sign-in service's own scheduled jobs first, as they would be free and
   always on.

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
| Enrolment | "This phone key belongs to a real account" | At the sign-in service, not on the map server | Fake accounts, until the root replaces it |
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
   This works with no signal, and over a mesh later. The pass is sent once for
   each key and not with every event, which would be heavy on a thin link.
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

An app that has been offline for longer than its pass lasts renews it first and
sends after. Over a mesh, where that isn't possible, an event with an old pass
counts as a new member's.

Checked events are remembered, and checking happens off the main thread, so a
first start with hundreds of events doesn't stutter.

### Staying signed in

The usual pair: a pass to the sign-in service that lasts an hour, and one that
renews it, is good once and has no end date. If an old one is used again, that
session ends, because somebody has a copy. A block takes effect on the server
at once and on phones with the next block list.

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
  members alone, see "To decide". They are never hidden.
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
| Scheduled jobs at the sign-in service | None expected | Not tried. Then one break-in there reaches both the feeds and the enrolment key |
| A PC at home, which only sends | None | While it is off or restarting there are no new official alerts, anywhere |
| A second small rented machine | Monthly | The cleanest |

## The sign-in service: Supabase, if step 0 works

| | Supabase | Firebase | Our own on the map server |
|---|---|---|---|
| Free for | 50,000 active people a month | Not limited that we found; 50,000 with its larger edition | Any number |
| Email, Google, Facebook | Yes | Yes | Yes, built by us |
| Windows app | Its package lists Windows | Through a sign-in window package reported as unmaintained | Built by us |
| Stays signed in | No end by default, single-use renewal | Yes | Built by us |
| Map server broken into | Accounts are elsewhere | Accounts are elsewhere | Accounts lost with it |

Catches:

- A free project pauses after a week with too little use. Enrolment uses its
  database, and so does the map server's daily check that it answers. If it is
  paused, only new sign-ins fail.
- It doesn't send email to the public itself, and lets 30 new people an hour in
  by email through another service unless that is raised. Free mail services
  send about 100 to 300 a day. A disaster is when most people sign up, so a full
  hour says "Too many people are signing up by email right now. Use Google or
  Facebook, or try again at 15:00. You can view everything meanwhile."
- Beyond the free size, or never to be paused, it has a paid plan.

Google and Facebook open in the normal browser and come back to the app;
Google refuses sign-in inside an app's own window. Facebook also wants a public
privacy policy and an app in live mode, so it may follow a little later. An
iPhone version will need Sign in with Apple or an equal; on hold with the rest
of iOS.

## Privacy

- The sign-in service knows the email address. The map server and other people
  only ever see an account number. The operator can connect the two, to trace a
  fake.
- Reports by one account can be seen to be by the same one, as by device today.
  Reliability is built on that.
- Deleting the account is in the app and on a web page, as Google Play
  requires. The email address goes. Reports that others still rely on stay until
  they run out; they carry the account number, which then leads to nobody. A
  blocked address is kept as a fingerprint only, so that deleting isn't a way
  round a block. The privacy policy says all this.

## Order of work

Each its own issue and pull request. The map server doesn't go public before 1 to
5 are done.

0. **Prove the sign-in service** with a throwaway page of the app: Google
   sign-in from the unzipped Windows app and from the phone, still signed in
   after a restart, not signed out when a renewal fails for want of a signal,
   and an enrolment job on the free plan. If not, choose again.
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

- For step 0: an account at Supabase and one at Google Cloud.
- For step 3: one at Meta, a public page for the privacy policy and for deleting
  an account (free hosting will do), and for email a mail service and a domain.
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
