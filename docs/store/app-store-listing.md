# App Store listing — Hacker Client

Paste these into App Store Connect ▸ your app ▸ **App Store** tab ▸ the
localized listing (English, U.S.). Character limits noted; all drafts are
within limit.

---

## App Name (max 30 chars)
```
Hacker Client
```
(13 chars)

## Subtitle (max 30 chars)
```
A client for Hacker News
```
(24 chars) — "for Hacker News" describes the service; the app name itself
is not the trademark, which is the framing Apple permits for third-party
clients.

## Promotional Text (max 170 chars — editable anytime without review)
```
Optimized for iPhone Duo, iPhone & iPad. Comment, upvote, and submit on Hacker News, with personal feeds, swipeable stories, offline reading, and on-device AI.
```
(159 chars)

## Description (max 4000 chars)
```
Hacker Client is a fast, native SwiftUI client for Hacker News — optimized for iPhone Duo, iPhone, and iPad.

Designed for both reading and full participation, Hacker Client lets you comment directly on stories, reply in nested discussions, upvote, and submit new posts, all in an interface tailored to take full advantage of foldable outer and inner displays, iPhone, and iPad screens.

FULL HACKER NEWS PARTICIPATION
• Comment & reply — post comments on stories and reply directly inside threaded discussions.
• Upvote & submit — upvote stories and comments, or submit new links and text posts right from the app.
• Private sign-in — your credentials go only to news.ycombinator.com over HTTPS. Your password is never stored.

BUILT FOR READING & DISCOVERY
• Optimized for iPhone Duo, iPhone & iPad — adaptive layouts built for foldable outer and inner displays, tablets, and single-hand reading.
• Swipeable story pages — glide effortlessly between articles, discussions, and summaries.
• Editable on-device personal feeds — build custom feeds ranked locally on your device, with topic discovery, feedback controls, and Siri drafts.
• Offline reader — save articles and full discussion snapshots to read cleanly without a connection.
• On-device AI summaries — summarize articles and comment threads privately using Apple's on-device FoundationModels, with customizable prompts. AI summaries require iOS 26 or later on a device with Apple Intelligence enabled.
• Every classic feed — Top, New, Best, Ask HN, and Show HN, plus search, saved bookmarks, reading history, adaptive reader typography, and light/dark themes.

ONE-TIME PURCHASE. ZERO TRACKING. OPEN SOURCE.
• One-time purchase: no subscriptions, ads, or in-app purchases.
• Zero tracking — no analytics, no third-party tracking SDKs, and no developer servers. Your reading data is never sent to us.
• Open source — released under the GNU GPLv3 license.

Hacker Client is an independent, unofficial client. It is not affiliated with, authorized, or endorsed by Y Combinator or Hacker News. "Hacker News" is a service of Y Combinator; the name is used here only to describe the service this app connects to.
```
(2168 chars)

## Keywords (max 100 chars, comma-separated, no spaces needed)
```
hn,tech,reader,comments,offline,programming,startup,developer,threads,summary,bookmarks
```
(87 chars)

## Support URL (required)
```
https://github.com/AM1010101/hacker-client
```

## Marketing URL (optional)
```
https://github.com/AM1010101/hacker-client
```

## Privacy Policy URL (required)
```
https://github.com/AM1010101/hacker-client/blob/main/docs/store/privacy-policy.md
```
(Or host via GitHub Pages / a public GitHub Gist — see `docs/store/README.md`.)

---

## Category
- Primary: **News** (matches `LSApplicationCategoryType = public.app-category.news` in `ios/NativeApp/Info.plist`)
- Secondary (optional): **Productivity**

## Price
- **$4.99** (one-time upfront purchase — set in App Store Connect Pricing and Availability; do not hard-code regional prices in the description body)

## Age rating
Apple's current age rating tiers are **4+**, **9+**, **13+**, **16+**, and **18+**.
Run the App Store Connect questionnaire with these answers:
- **Unrestricted Web Access:** **Yes** (opens arbitrary user-submitted URLs in-app and in the browser — typically yields **16+**).
- **User-Generated Content:** **Yes** (displays and allows posting Hacker News stories and comments; in-app Report on Hacker News and Block User controls are provided).
- **Social Media / Profanity or Crude Humor / Mature or Suggestive Themes:** Answer accurately for uncurated Hacker News discussions (typically Infrequent/Mild for profanity/mature themes, and Yes if prompted on social/community discussions).
- Everything else: **None**.
