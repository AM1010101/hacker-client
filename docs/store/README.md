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

## Screenshot requirements

App Store Connect rejects PNGs with an alpha channel (`hasAlpha: yes`).
All PNGs in `../../store/screenshots/` have been converted to opaque RGB PNGs
(`hasAlpha: no`), **but they are from the earlier Capacitor UI** and should be
recaptured from `NativeApp` before final submission.

Current App Store Connect display sizes:

- **iPhone (medium — required):** `1206 × 2622` or `1179 × 2556` (portrait;
  landscape equivalents also accepted).
- **iPad 13-inch (required because `TARGETED_DEVICE_FAMILY = "1,2"`):**
  `2064 × 2752` or `2048 × 2732`.
- **iPhone 6.9-inch (optional):** `1320 × 2868` (or `2868 × 1320`).
- **iPhone Duo (optional — required for the Duo badge):** `2007 × 2853` (inner
  display) and `1398 × 2034` (outer display).
