# The sign-in service

Says which device belongs to which account, so that a report or a vote in
Holdfast has somebody behind it. Everybody can look without an account.

It is a Cloudflare Worker with a D1 database, and uses no packages. It isn't
online yet, and the app doesn't use it yet. The design, with what it protects
against, is in
[the sign-in plan](../docs/superpowers/specs/2026-12-24-sign-in-and-trust-design.md);
how signing in goes is at the top of [`src/index.js`](src/index.js).

```sh
npm test    # Node 22.13+: a real SQLite, and a pretend Google and Facebook
```

| | |
|---|---|
| [`src/index.js`](src/index.js) | What can be asked, and the answers. `/delete` is the page to delete an account, with or without the app |
| [`src/providers.js`](src/providers.js) | Google and Facebook |
| [`src/keys.js`](src/keys.js) | Signatures, fingerprints, and notes that come back unchanged |
| [`migrations/`](migrations) | Everything it keeps |

The passes it signs are checked by the app (`lib/trust`) and the map server
(`server/trust.go`). All three are held to `test/fixtures/issued_pass.json`.

## Putting it online

Only the operator can. The secrets are typed into Cloudflare and are never in a
file here:

| Secret | |
|---|---|
| `GOOGLE_SECRET`, `FACEBOOK_SECRET` | From the page where the app is registered there |
| `SECRET` | Any 32 random bytes. Changing it ends sign-ins that are under way, and forgets who is barred |
| `ENROLMENT_SEED` | The key that signs passes: 32 random bytes, base64url. Its public half goes into the app and the map server |
