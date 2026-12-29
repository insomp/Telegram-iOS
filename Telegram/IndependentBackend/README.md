# Independent Chat for iOS 0.5.1 (8)

This fork adds the Independent Chat account provider to Telegram's iPhone source. Use the checked-in **Telegram/Telegram-iOS/Telegram.xcodeproj** and shared **Telegram** scheme. Both Debug and Release select INDEPENDENT_BACKEND for Swift and Objective-C. The bundle identifier is org.independentchat.ios. Existing apps and their Keychain profiles remain separate.

## Build only the independent variant

Run these commands in a fresh directory on a Mac with recent Xcode and an installed iOS Simulator runtime. The target supports iOS 16 and later. A full checkout can skip the sparse setup.

```sh
git clone --single-branch --branch independent-backend --depth=1 --filter=blob:none --no-checkout https://github.com/insomp/Telegram-iOS.git IndependentChat-iOS
cd IndependentChat-iOS
git show HEAD:Telegram/IndependentBackend/sparse-checkout.txt | git sparse-checkout set --no-cone --stdin
git checkout independent-backend
python3 -B Telegram/IndependentBackend/tests/verify_sodium.py
xcodebuild -project Telegram/Telegram-iOS/Telegram.xcodeproj -scheme Telegram -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath "$(mktemp -d)" build
```

The source-only build compiles without a deployment. Until one is supplied it reports missing server settings at sign-in. For an offline UI check use the simulator harness below. This target has no Telegram API ID, provisioning profile, Telegram account store, MTProto session or Telegram-network dependency. The upstream Bazel configuration is retained for upstream development. It does not select the independent account provider. Launch only the Xcode scheme above to use the independent service.

## Offline simulator check

From the checkout root run the following to build an isolated Debug simulator copy, launch it on a new simulator, save six screenshots and delete only that temporary simulator. Override CHAT_SIM_DEVICE if iPhone 15 Pro is unavailable.

```sh
python3 -B Telegram/IndependentBackend/tests/simulator.py --smoke
```

Inspect login, Chats, direct, group, subscriber and owner screenshots. Omitting --smoke prepares the separate offline project and prints its path for interactive checks. The offline bundle ID ends in .offline. The instrumented copy excludes the real deployment, substitutes in-memory responses, and refuses a device or Release build. The shipping target has no fixture hooks.

1. Tap Sign in with the fields empty. Use only synthetic data. Switch between Chats and Settings and check search, filters and unread counts.
2. Open @orbit. Type a message, cancel confirmation and verify the draft remains. Confirm the next send. Reopening the conversation must prompt again.
3. In Workshop send a synthetic photo, use zoom, search and bookmarks. Open conversation info, compare fingerprints, create and copy a code, remove a member and check that sending requires a new confirmation.
4. Dispatches is read-only. Bulletin has a composer. Exercise mute, leave, create and join with dummy input. The fixture does not check code validity.
5. Send /expire to exercise session expiry and return to sign-in. Check for stale message content or draft state.

This presentation fixture does not exercise network, backend authentication or encryption. See [the protocol checks](tests/README.md) for independent real-service regression tests using temporary local fixtures.

## Local deployment

Use a trusted private deployment of the independent PostgreSQL-backed server. Set INDEPENDENT_HOST and INDEPENDENT_PORT to its approved address and port. Set INDEPENDENT_CERT to the path of its verified public PEM certificate. Verify the fingerprint with the operator through a separate trusted channel. Never supply a private key or real account information in app resources.

Run this from the repository root. It refuses to overwrite a local deployment.

```sh
python3 - <<'PY'
import json, os, ssl
from pathlib import Path
certificate = Path(os.environ['INDEPENDENT_CERT']).read_text(encoding='ascii').strip()
if certificate.count('-----BEGIN ') != 1 or certificate.count('-----END ') != 1:
    raise ValueError('Expected one public certificate')
ssl.PEM_cert_to_DER_cert(certificate)
port = int(os.environ['INDEPENDENT_PORT'])
host = os.environ['INDEPENDENT_HOST'].strip()
if not host or not 1 <= port <= 65535:
    raise ValueError('Invalid server settings')
with Path('Telegram/IndependentBackend/web/deployment.json').open('x', encoding='utf-8') as settings:
    json.dump(dict(host=host, port=port, certificate=certificate), settings)
PY
```

Rebuild the Xcode target. This local configuration is ignored by Git. Only distribute configured builds to authorized users. PinnedTransport checks the exact public leaf and the server's localhost certificate identity. Use a reachable private connection on each device. Changing the host or port also changes the local key namespace. Signing out retains encrypted local history. Deleting the installed app or erasing its simulator can lose the device identity.

## Scope

Chats and Settings use the iPhone scene, tab selection, chat-list and chat-controller routes. Independent mode presents UIKit navigation and an account-specific table backed by the private service. The adapter supplies the sign-in form, room roles, invitations, recipient verification, bookmarks and local search controls, direct text, group and channel photos, and foreground local notifications. Compare fingerprints over a trusted channel before confirming a send. Text is decrypted on the device. The clipboard invitation expires after two minutes. The server retains bookmark state for supported rooms.

This is a focused iPhone variant. Telegram's other account-dependent screens and full AsyncDisplayKit hierarchy are excluded. The private service supplies no Telegram cloud users, calls, bots, stories or background push registration in this target. [Source origins](ORIGINS.md) distinguish the shared implementation and the independent adapters.
