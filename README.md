# Hacker Client

A fast, native SwiftUI client for Hacker News — optimized for **iPhone Duo**, **iPhone**, and **iPad**.

**$4.99 on the App Store (coming soon)**, or build it yourself from source. One-time purchase: no subscriptions, ads, or in-app purchases, and zero tracking.

## Features

- **Optimized for iPhone Duo, iPhone & iPad** — adaptive layouts designed for foldable outer and inner displays, tablets, and single-hand browsing.
- **Full Hacker News participation** — sign in to comment on stories, reply in nested discussions, upvote, and submit new posts. Your username and session cookie are stored locally until sign-out; your password is never saved.
- **Swipeable story pages** — swipe smoothly between articles, discussions, and AI summaries.
- **Editable on-device personal feeds** — create custom feeds with local ranking, topic discovery, feedback controls, and Siri drafts.
- **Offline reader** — download articles and discussion threads to read cleanly without a network connection.
- **On-device AI summaries** — summarize articles and comment threads privately using Apple's `FoundationModels` framework, with customizable prompts. _AI summaries require iOS 26 or later on a device with Apple Intelligence enabled._
- **Classic feeds & reader polish** — Top, New, Best, Ask HN, and Show HN feeds, Algolia search, saved bookmarks, reading history, adaptive reader typography, content reporting/user blocking, and light/dark themes.
- **Zero tracking** — no analytics, no third-party tracking SDKs, and no developer servers.

## Building & Testing

### iOS Native App (Xcode)

1. Open `ios/NativeApp.xcodeproj` in Xcode.
2. In **Signing & Capabilities**, override `DEVELOPMENT_TEAM` (and bundle identifier if needed) with your own Apple Developer team for local device signing.
3. Select the **NativeApp** scheme and an iOS Simulator or connected device.
4. Build and run (`⌘R`), or run unit/UI tests (`⌘U`).

From the command line:

```bash
xcodebuild build \
  -project ios/NativeApp.xcodeproj \
  -scheme NativeApp \
  -configuration Release \
  -destination "generic/platform=iOS Simulator" \
  CODE_SIGNING_ALLOWED=NO
```

### Shared Web/Parser Tests (Node.js)

```bash
npm install
npm test
```

## Support

- **Support, bug reports & feature requests:** [GitHub Issues](https://github.com/AM1010101/hacker-client/issues)
- **Privacy Policy:** [docs/store/privacy-policy.md](docs/store/privacy-policy.md)

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.

## License & Trademarks

Copyright © 2026 Andrew Merrin.

Hacker Client's source code is licensed under the **GNU General Public License v3.0 (GPLv3)** — see [LICENSE](LICENSE) for the full text. Third-party attributions include `@mozilla/readability` (Apache 2.0; see [docs/licenses/Readability-LICENSE.md](docs/licenses/Readability-LICENSE.md)).

**Branding & Trademark Notice (GPLv3 §7(e)):** Pursuant to Section 7(e) of the GNU General Public License v3.0, this license does not grant rights to use the **Hacker Client** name or the app branding artwork (`ios/App/App/Assets.xcassets/AppIcon.appiconset` and `ios/App/App/Assets.xcassets/Splash.imageset`) in modified distributions. Unmodified verbatim redistribution of the source code is permitted as provided by GPLv3; if you distribute modified builds (especially on the App Store), please use a different name and replace those artwork assets.

Hacker Client is an independent, unofficial client and is not affiliated with, authorized, or endorsed by Y Combinator or Hacker News. "Hacker News" is a service of Y Combinator.
