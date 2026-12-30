# App Store submission kit — Hacker Client

Everything needed for the **$4.99 upfront** App Store launch of the native
SwiftUI app (`ios/NativeApp.xcodeproj`, Release bundle ID
`com.scratchpad.hackerclient`).

## Files

- **app-store-listing.md** — name, subtitle, promotional text, description,
  keywords, URLs, category (`News`), price (`$4.99` one-time), and age rating.
  Paste into App Store Connect's App Store tab.
- **privacy-policy.md** — public privacy policy covering local storage,
  Hacker News / Firebase / Algolia / WKWebView network requests, Siri, and
  on-device AI (`FoundationModels`).
- **../../store/screenshots/** — opaque (`hasAlpha: no`) PNG screenshots.

## Public repository & privacy policy URL

Once `https://github.com/AM1010101/hacker-client` is made public:

- **Support URL:** `https://github.com/AM1010101/hacker-client`
- **Privacy Policy URL (pick one):**
  - **Direct GitHub link:** `https://github.com/AM1010101/hacker-client/blob/main/docs/store/privacy-policy.md`
  - **GitHub Pages:** enable Pages in repository settings for a clean HTML URL.
  - **Public GitHub Gist:** paste `privacy-policy.md` into a public gist (Apple accepts gist URLs).

## Contact & Support

Support and privacy inquiries are routed through GitHub Issues at
`https://github.com/AM1010101/hacker-client/issues` (update in
`privacy-policy.md`, `README.md`, and `SettingsView.swift` if you prefer a
dedicated support email).

## Screenshot inventory

App Store Connect rejects PNGs with an alpha channel (`hasAlpha: yes`).
All PNGs in `../../store/screenshots/` are fresh captures from the native
SwiftUI `NativeApp` and verified opaque (`hasAlpha: no`):

- **iPhone (medium — `1206 × 2622`, iPhone 18 Pro)** in `../../store/screenshots/iphone/`:
  - `01-feed.png` — Top stories feed (light mode)
  - `02-discussion.png` — Threaded story discussion (light mode)
  - `03-reader-dark.png` — Threaded story discussion (dark mode)
  - `04-settings-or-feeds.png` — Native SwiftUI Settings (reading, on-device AI prompts, appearance)
  - `05-reader.png` — Clean Article Reader view (light mode)
  - `06-search-or-saved.png` — Live Algolia Search results
- **iPad 13-inch (`2064 × 2752`, iPad Pro 13-inch M5)** in `../../store/screenshots/ipad/`:
  - `01-feed.png` — Adaptive split-pane layout (feed + discussion, light mode)
  - `02-discussion-dark.png` — Adaptive split-pane layout (feed + discussion, dark mode)
  - `03-reader.png` — Adaptive split-pane layout (feed + Article Reader, light mode)
  - `04-reader-dark.png` — Adaptive split-pane layout (feed + Article Reader, dark mode)
- **iPhone Duo (`1398 × 2034`, outer display)** in `../../store/screenshots/duo/`:
  - `01-duo-outer.png` — iPhone Duo outer display discussion (light mode)
  - `02-duo-dark.png` — iPhone Duo outer display discussion (dark mode)
  - *(Note: `2007 × 2853` inner display screenshots require unfolding the Duo simulator posture in Simulator.app if needed for the optional Duo badge.)*
