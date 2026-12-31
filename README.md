# Sidelane for iOS

A fork of [Telegram for iOS](https://github.com/TelegramMessenger/Telegram-iOS) (13.5) for a messaging network of your own,
where people sign in with the [Firo Spark Name](https://firo.org) they own. There are no phone numbers and no passwords. It
talks only to the server you build it for ([sparkd](https://github.com/insomp/sparkchat-server)), never to Telegram's. The
Android app for the same server is [here](https://github.com/insomp/Telegram-Android).

Not made or endorsed by Telegram or by the Firo project. The icon is a placeholder: change it freely.

## Signing in

1. You type your Spark Name, and the server answers with a code.
2. The app shows a message with that code. You sign it in Firo Core with the Spark address of the name
   (**File > Sign message**), either on the server's web page on your computer, or by pasting the signature into the app.
3. The server looks up which address the name belongs to on the Firo chain and checks the signature.

## Building it

You need a Mac with Apple silicon, Xcode 27.1 or later, about 100 GB of free disk space and a few hours for the first build.
The app has to know your server's address and key; on the server, `sparkd key` prints both.

Sidelane uses `im.sidelane.messenger` for both the simulator and physical iPhones. For your own fork, replace it with a
bundle ID registered to your Apple Developer team.

```bash
git clone --recursive -j8 -b spark-network https://github.com/insomp/telegram-ios.git
cd telegram-ios
python3 tools/spark/configure_network.py network.json --bundle-id im.sidelane.messenger
tools/spark/build_simulator.sh
```

`network.json` is what `sparkd key` prints on the server; copy it into the folder first. Without it, leave `network.json` out of
the command: the app then builds, but reaches no server. The last line builds the app and starts it in the iPhone simulator.

**On an iPhone.** Replace `ABCDE12345` with your Apple Developer Team ID so Xcode can sign the app.

```bash
python3 tools/spark/configure_network.py network.json --bundle-id im.sidelane.messenger --team-id ABCDE12345
python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir "$HOME/telegram-bazel-cache" \
    generateProject --configurationPath build-input/spark-configuration.json --xcodeManagedCodesigning
```

In Xcode, choose your iPhone at the top and press Run.

**Notifications.** Enable *Push Notifications* for the same bundle ID in Apple Developer. In `sparkd.json`, set
`apple_app` to match `--bundle-id` (`im.sidelane.messenger` for Sidelane). Follow the
[server instructions](https://github.com/insomp/sparkchat-server#readme) to configure `apple_team` and `apple_key`.
Keep the APNs private key out of Git.

Rebuild the app if the server identity key printed by `sparkd key` changes.

## Making it yours

| What | Where |
|---|---|
| Name | `app_name` in the server's configuration, then `configure_network.py` |
| Icon and logo | `tools/spark/make_brand.py` |
| Colors | `submodules/TelegramPresentationData/Sources/Default*PresentationTheme.swift`, and the accent in `submodules/TelegramUIPreferences/Sources/PresentationThemeSettings.swift` |
| Bundle id | `--bundle-id` of `configure_network.py` |

## What is different from Telegram

- One server, whose address and key are in `submodules/MtProtoKit/Sources/MTSparkNetwork.m`. Telegram's servers, keys, address
  lookups and web fallbacks are out.
- `AuthorizationUI/Sources/SparkNameController.swift` and `SparkSignController.swift` replace the phone-number login.
- Names follow Firo's rule: 1 to 20 letters, digits, hyphens and dots. They are changed on the chain, not in the app.
- The app does not read the phone's contacts. "Add contact" looks a person up by Spark Name.
- Links to people are `https://<your domain>/<name>`. `t.me` links open in the browser, as they belong to another network.
- Groups and channels hold up to 262,144 people. A public channel has the address `https://<your domain>/channel/<name>`. Some smaller menus
  still offer things that the server does not have and get an error.
- Secret chats start from a person's profile (*More > Start Secret Chat*) or by holding a contact. They are encrypted from phone to
  phone and stay on the two phones they were started on.
- Voice and video calls work between two people, if the server has a relay (see its README). They go through the relay, so that
  nobody learns the other's IP address, and are encrypted from phone to phone. If both people allow it under *Privacy > Calls*,
  the phones connect directly.
- Group calls go through the server, with video and screen sharing. The way to the server is encrypted, but the server decrypts what
  it passes on. Scheduling, recording and streaming from other software are gone, because the server does not have them.

**Notifications.** With Apple Push Notification service (APNs) configured, Sidelane can alert you while the app is in the
background. The alert says “You have a new message” without revealing the sender or message text.

**Encryption.** Messages and group calls are encrypted between the app and the server, not end to end: whoever runs the server can
read and hear them.

Tests that expect `t.me` links or Telegram's servers have not been adapted.

## Licence

The original repository has no licence file, but Telegram offers its apps under the GNU GPL. Treat this fork the same way: if you
give the app to other people, offer them your source code too. The GPL and Apple's App Store terms are known to conflict, so
get advice before you publish there.

---

The rest is Telegram's own guide, for reference.

# Telegram iOS Source Code Compilation Guide

We welcome all developers to use our API and source code to create applications on our platform.
There are several things we require from **all developers** for the moment.

# Creating your Telegram Application

1. [**Obtain your own api_id**](https://core.telegram.org/api/obtaining_api_id) for your application.
2. Please **do not** use the name Telegram for your app — or make sure your users understand that it is unofficial.
3. Kindly **do not** use our standard logo (white paper plane in a blue circle) as your app's logo.
3. Please study our [**security guidelines**](https://core.telegram.org/mtproto/security_guidelines) and take good care of your users' data and privacy.
4. Please remember to publish **your** code too in order to comply with the licences.

# Quick Compilation Guide

## Get the Code

```
git clone --recursive -j8 https://github.com/TelegramMessenger/Telegram-iOS.git
```

## Setup Xcode

Install Xcode (directly from https://developer.apple.com/download/applications or using the App Store).

## Adjust Configuration

1. Generate a random identifier:
```
openssl rand -hex 8
```
2. Create a new Xcode project. Use `Telegram` as the Product Name. Use `org.{identifier from step 1}` as the Organization Identifier.
3. Open `Keychain Access` and navigate to `Certificates`. Locate `Apple Development: your@email.address (XXXXXXXXXX)` and double tap the certificate. Under `Details`, locate `Organizational Unit`. This is the Team ID.
4. Edit `build-system/template_minimal_development_configuration.json`. Use data from the previous steps.

## Generate an Xcode project

```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    generateProject \
    --configurationPath=build-system/template_minimal_development_configuration.json \
    --xcodeManagedCodesigning
```

# Advanced Compilation Guide

## Xcode

1. Copy and edit `build-system/appstore-configuration.json`.
2. Copy `build-system/fake-codesigning`. Create and download provisioning profiles, using the `profiles` folder as a reference for the entitlements.
3. Generate an Xcode project:
```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    generateProject \
    --configurationPath=configuration_from_step_1.json \
    --codesigningInformationPath=directory_from_step_2
```

## IPA

1. Repeat the steps from the previous section. Use distribution provisioning profiles.
2. Run:
```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    build \
    --configurationPath=...see previous section... \
    --codesigningInformationPath=...see previous section... \
    --buildNumber=100001 \
    --configuration=release_arm64
```

# FAQ

## Xcode is stuck at "build-request.json not updated yet"

Occasionally, you might observe the following message in your build log:
```
"/Users/xxx/Library/Developer/Xcode/DerivedData/Telegram-xxx/Build/Intermediates.noindex/XCBuildData/xxx.xcbuilddata/build-request.json" not updated yet, waiting...
```

Should this occur, simply cancel the ongoing build and initiate a new one.

## Telegram_xcodeproj: no such package 

Following a system restart, the auto-generated Xcode project might encounter a build failure accompanied by this error:
```
ERROR: Skipping '@rules_xcodeproj_generated//generator/Telegram/Telegram_xcodeproj:Telegram_xcodeproj': no such package '@rules_xcodeproj_generated//generator/Telegram/Telegram_xcodeproj': BUILD file not found in directory 'generator/Telegram/Telegram_xcodeproj' of external repository @rules_xcodeproj_generated. Add a BUILD file to a directory to mark it as a package.
```

If you encounter this issue, re-run the project generation steps in the README.


# Tips

## Codesigning is not required for simulator-only builds

Add `--disableProvisioningProfiles`:
```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    generateProject \
    --configurationPath=path-to-configuration.json \
    --codesigningInformationPath=path-to-provisioning-data \
    --disableProvisioningProfiles
```

## Versions

Each release is built using a specific Xcode version (see `versions.json`). The helper script checks the versions of the installed software and reports an error if they don't match the ones specified in `versions.json`. It is possible to bypass these checks:

```
python3 build-system/Make/Make.py --overrideXcodeVersion build ... # Don't check the version of Xcode
```
