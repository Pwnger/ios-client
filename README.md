<div align="center">

<img src="docs/img/icon.svg" width="88" alt="">

# Pwnger for iOS

**A private messenger over Tor, in Swift and Liquid Glass.**

[![CI](https://github.com/Pwnger/ios-client/actions/workflows/ci.yml/badge.svg)](https://github.com/Pwnger/ios-client/actions/workflows/ci.yml)
[![Status](https://img.shields.io/badge/status-in_work-b7791f)](#state)
[![iOS 26+](https://img.shields.io/badge/iOS-26%2B-0a84ff)](#build)
[![AGPL-3.0](https://img.shields.io/badge/licence-AGPL--3.0-0e5a52)](LICENSE)

**English** | [Русский](README.ru.md)

[State](#state) · [Build](#build) · [Core](https://github.com/Pwnger/core) · [Privacy policy](https://github.com/Pwnger/core/blob/main/PRIVACY.md)

</div>

---

> [!IMPORTANT]
> There has been no external security audit. Do not rely on Pwnger where a mistake can cost somebody their safety.

## State

In work, nothing to install yet. The protocol, the encryption and the database are in the [core](https://github.com/Pwnger/core), written in Rust; this repository holds the interface.

| Works | Not yet |
|---|---|
| A new identity, restoring one from its 24 words or from a backup file | Exchange over Wi-Fi |
| Text, answers, reactions, hidden text, pinned and disappearing messages | Taking what other apps share |
| Photos, voice, video, round films, files, places, lists, stickers, view once | Uploads that go on after the app was closed |
| Groups, channels and stories | |
| Translation of messages on the device | |
| Invitations by link and QR code, comparing the codes | |
| Hidden chats, a duress password, Face ID | |
| Bridges, a mailbox, countries to avoid, the log of Tor | |
| Exchange over Bluetooth while the app is open, and by a file | |

Bluetooth and the camera have not been tried on a real iPhone yet: the tests run in a simulator, which has neither.

**Messages arrive only while the app is open.** iOS stops it soon after it leaves the screen. A mailbox keeps the messages meanwhile.

Ready clients: [Android](https://github.com/Pwnger/android-client), [Linux](https://github.com/Pwnger/linux-client), [Windows](https://github.com/Pwnger/windows-client) and [macOS](https://github.com/Pwnger/macos-client).

## Build

Needs a Mac with Apple silicon, Xcode 26, [rustup](https://rustup.rs), [Go](https://go.dev) and CMake.

```sh
git clone --recurse-submodules https://github.com/Pwnger/ios-client && cd ios-client
tools/core.sh iphonesimulator             # the core for the simulator, with the network of the tests
open Pwnger.xcodeproj
```

For a phone take `tools/core.sh iphoneos` and your own signing team.

### Tests

```sh
xcodebuild test -project Pwnger.xcodeproj -scheme Pwnger -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

The tests run on the real core and exchange messages with a second person. One of them walks through the screens and keeps a picture of each.

## Security

Report a vulnerability in private: [SECURITY.md](https://github.com/Pwnger/core/blob/main/SECURITY.md).

## Licence

[GNU AGPL 3.0](LICENSE). The font [Unbounded](https://github.com/w3f/unbounded) is under SIL OFL 1.1, `lyrebird` of the Tor Project, which disguises bridges, under BSD and partly GPL 3; the texts are in [licenses](licenses).
