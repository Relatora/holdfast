# Sign-in, and reports nobody can fake in bulk

Draft for approval, 2026-12-24.

Two aims: every report and vote belongs to an account, and whoever breaks into
the map server still can't make events up. It has to cost nothing until there
is an audience.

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
2. The enrolment function checks that the account is real (a confirmed email,
   or Google or Facebook), isn't blocked and has few enough devices. It signs a
   **pass**: phone key, account number, date the account began, valid a year,
   renewed quietly when online.
3. Every report, vote and reading is signed on the phone and carries the pass.
   This works with no signal, and over a mesh later.
4. The map server checks both, applies limits, stores and passes on.
5. **Every other phone checks both again.** What doesn't check out is dropped,
   whoever sent it.

The signature is over the exact bytes sent, which travel and are stored as
they are. Signing JSON and storing it as JSON would fail: Go escapes characters
and Postgres reorders keys. So the server also stops rewriting `official:
false`; an official event is one signed by the feeds key and nothing else.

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
| It holds things back | The feeds machine signs "all feeds read at 14:05" every few minutes. Phones say how old that is, and warn past 30 minutes | A held-back report from a person can't be noticed |
| It sends old events again | Events keep their signed time and number, so they are known already or long expired | - |
| Someone makes many accounts | Confirmed email or Google/Facebook, few devices each, limits by account and by network address | A patient attacker with real mailboxes |
| Sign-in service broken into | The root blocks everything enrolled since a date | Until that is noticed, fake accounts with valid passes |
| Feeds machine broken into | The root replaces its key. Phones cap what one feed can raise at once | Until that is noticed |
| Many fakes in one place | The rules below | A few people agreeing on a lie |

**Rules on the phone**, the same on every phone:

- An account is **new** for its first 7 days, and until others have confirmed
  two of its reports.
- New accounts can report at once, because a flood doesn't wait. Their votes
  alone give "Confirmed by new members", which is on the map and on routes but
  never fills the screen with a warning.
- **Detonation, tsunami, radiation, electromagnetic pulse and eruption** from
  people fill the screen only when an official source or three established
  accounts agree. Before that they show as not confirmed, as they do now.
- When one area gets far more reports from new accounts than usual, they all
  stay "not confirmed", and the panel says why.

The numbers are first guesses, kept in one file. They need real use.

**Limits on the server:** new accounts 5 reports a day, others 30; votes ten
times that. A few seconds between reports. Requests limited per address too.

**After an attack**, with the root key: block an account, everything from a
key since a date, or a list of events. That list is signed, reaches phones like
any event and works through any server. Daily copies of the log are kept
somewhere the map server can write to but not delete from.

The block list and the root key must be in the first public version: an app
that doesn't know them can't be helped later. Until operator mode is built it
is a small command-line tool on the operator's PC.

## The sign-in service: Supabase

| | Supabase | Firebase | Our own on the map server |
|---|---|---|---|
| Free for | 50,000 active people a month | 50,000 a month | Any number |
| Email, Google, Facebook | Yes | Yes | Yes, built by us |
| Windows app | Supported by its Flutter package | Through a sign-in window package reported as unmaintained | Yes |
| Stays signed in | No end by default, single-use renewal | Yes | Built by us |
| Map server broken into | Accounts are elsewhere | Accounts are elsewhere | Accounts lost with it |

Chosen: **Supabase**. Catches:

- A free project pauses after a week with too little use. Enrolment uses its
  database, and the map server's daily health check does too. If it is paused,
  only new sign-ins fail; everyone signed in carries on.
- It doesn't send email to the public itself. A free mail service does, about
  100 to 300 a day, and that needs a domain name: the one cost, paid yearly.
  The map server needs one anyway for an encrypted connection.
- Beyond 50,000 people, or for no pausing, it has a paid plan.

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
  requires. The email address goes. Reports stay for as long as they matter to
  others, without an owner. A blocked address is kept as a fingerprint only, so
  that deleting isn't a way round a block. The privacy policy says all this.

## Order of work

Each its own issue and pull request. Nothing goes online before 1 to 5.

1. **Signed events** (#14): keys, passes, exact bytes, checks on server and
   phone. Tested with a test enrolment key; needs no outside accounts.
2. **Saved database** (#28).
3. **Sign-in and view only**: the screen, Supabase, enrolment, devices, delete.
4. **Official feeds signed on their own**, and "how old is this".
5. **Limits, block list and the operator's tool.**
6. **New accounts and unusual numbers** on phones.
7. Then hosting, and later operator mode.

From the day accounts are required, older versions can view but not report.
Reports made before that have no owner and aren't carried over.

## Needs the operator

Accounts at Supabase, Google Cloud, Meta and a mail service; a domain name; a
safe place for the root key's backup; and a second small machine for the feeds.
A home PC will do: it only sends, so nothing has to reach it. On the same
machine as the map server the feeds key would fall with it.

## How it is tested

- A **hostile server** in the test suite: it changes reports, invents people
  and official alerts, repeats old ones, hides the block list. The phone must
  show none of it, and must say when it is out of date.
- The same signed example checked by the Go and the Dart code.
- Sign-in on the phone and on Windows with real accounts, by the user.
- No signal for longer than a pass lasts: still signed in, still reporting.
