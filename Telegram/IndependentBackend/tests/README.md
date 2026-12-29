# Mobile protocol regression

The suite runs the shipped `web/index.html` protocol engine in headless
Chromium. It sends commands through `window.pairCall`, checks request and
response IDs and simulates the two mobile bridge conventions. Android
passes a JSON string. The WKWebView convention passes an object. Both
bridges use in-memory storage and a real TLS 1.3 connection to a temporary
Python Hub backed by PostgreSQL. The peer is the Desktop connection with
its actual encrypted direct-message and group protocols.

## Verify the shipped bundle

Run the following commands in the directory containing `web` and `tests`.
The mobile app uses the checked-in JavaScript files offline. No npm
installation or server configuration is needed to load these resources.

```sh
python3 -B tests/verify_sodium.py
```

The script checks the SHA-256 of `web/sodium.js` and both bundled ISC
notices. Keep `SODIUM-LICENSE.txt` and `WRAPPERS-LICENSE.txt` alongside
the bundle in the application. Use LF line endings for these three files.

To reproduce the bundle on Linux x64 with Python, Node.js and npm, run
`python3 -B tests/verify_sodium.py --rebuild`. The script uses npm pack
with lifecycle scripts disabled. It checks pinned SHA-512 hashes before
unpacking the two libsodium 0.9.0 sumo packages and esbuild 0.28.2. It
builds a browser-only bundle in a temporary directory, compares its
SHA-256 and both package licenses, and leaves the source tree untouched.

## Run the regression suite on Linux

Use Python 3.11 or later, OpenSSL, a virtual environment, Chromium runtime
libraries and a local disposable PostgreSQL database. The test role must
be able to create and drop its own schemas. Set `PGHOST` to the absolute path
of the test Unix socket directory. Set `PGDATABASE` to the disposable
database name and set `PGUSER` and `PGPORT` if needed. Leave `PGHOSTADDR`
and `PGSERVICE` unset.
Use the full Desktop service source including `signin.py`, `client_keys.py`,
`secure_spaces.py` and the PostgreSQL DCE2 schema.

Use a separate, trusted copy of the backend. In the directory containing
`web` and `tests`, adjust the relative backend path, install the
dependencies in the virtual environment and run the tests.

```sh
backend=../Pair-Chat-Server
python3 -m pip install -r "$backend/requirements-server.txt" \
    -r "$backend/requirements-client.txt" playwright==1.66.1
python3 -m playwright install chromium
python3 -B tests/protocol_test.py --backend "$backend"
```

This prints two `PASS` lines for fresh profiles. To include two optional
upgrade tests, add `--previous ../legacy/web` and supply a separate trusted
copy of the original 0.4.2 UI, including `app.js`, `keys.js`, `direct.js`,
`sodium.js`, `styles.css` and `index.html`. No legacy assets or deployment
settings are bundled here. Use `--web` to override the current engine path.
Keep Python assertions enabled and turn off verbose browser traces to
keep synthetic credentials out of logs.

## What the checks cover

- Fresh registration, waiting for the other account, pairing, correct
  fingerprints, rejection of incorrect passphrases, logout and relogin.
- Upgrade from an account registered through the previous UI. A fresh
  browser context opens the old native store and recovers the original
  message and an unread message sent while it was offline.
- Bidirectional Desktop interoperability, duplicate send handling, explicit
  read markers, membership approval, alert deduplication and muted rooms.
- Direct text and group photo captions appear in the conversation list
  with the same timestamps as message history, preserving unread counts.
- Group invitations, changed recipients, encrypted JPEGs and captions in
  both directions, saved searches, bookmark persistence and removal.
- Channel publishing by each platform, read-only subscriber checks,
  invitation reuse, leaving and access after removal.
- Thirty-message pages and exclusive cursors over 33 group and 33 direct
  messages, cross-page search and one-time key replenishment.
- DCE2 envelope storage, distinct consumed one-time keys, plaintext
  checks and simultaneous command callbacks.
- A temporary archive read failure returns a warning while groups remain
  available. The direct message stays unread until an explicit read.
- A server-side account revocation ends the active session and allows
  immediate sign-in. A denied room operation leaves the account intact.
- A failed remote logout reports a warning and locks the local profile.
  Replying with an unread incoming message pending does not generate a
  second alert for the user's own outgoing message.

The fixture creates a fresh loopback listener, synthetic accounts, a
temporary identity directory and a private schema for each run. It drops
each test schema in a cleanup block. Browser traffic is limited to the
fixture assets and private backend. Native rendering, keychain or keystore
persistence, device permissions and OS notification delivery require
separate platform tests. The suite checks the alert metadata that the
native UI receives.
