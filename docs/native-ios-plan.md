# Native iPhone build plan

Goal: replace the Capacitor app with a native iPhone app that covers the features in [the feature tree](native-feature-tree.md). Build in the same repository as a clean replacement: do not preserve Capacitor internals, local data formats, or old app behavior that is not part of the feature tree. Target iOS 16 and newer. The Capacitor project is a temporary reference during development and can be removed at cutover.

## App structure

```text
ios/NativeApp/
├── App/                  Entry point, navigation, dependency setup
├── Features/
│   ├── Feeds/            Feed selector, story list, refresh, pagination
│   ├── Discussion/       Comment tree, sort, collapse, reply, refresh
│   ├── Reader/           Extracted article, original link, sharing
│   ├── Search/           Story search and themed feeds
│   ├── Saved/            Bookmarks
│   ├── Offline/          Snapshot setup, download, progress, library
│   ├── Account/          Sign-in, voting, comments, submission
│   └── Settings/         Theme, feed visibility, opening preference
├── Models/               Story, comment, feed, article, download state
├── Services/             HN read API, Algolia, HN website, extraction
├── Storage/              Preferences, bookmarks, offline data
└── ../NativeAppTests/    Service, refresh, account, storage, offline, and safety tests
```

Use SwiftUI for app screens and navigation. Keep network and storage logic outside views. Use one source of truth for each story so feed counts, bookmarks, and discussion headers agree. Use native `URLSession` for requests. Choose a native persistence option for saved item metadata and files for downloaded article images; start with an empty native store and do not import Capacitor data. Keep a small WebKit component for article extraction or HTML rendering where it earns its place; the surrounding app remains native.

## Execution tree

```text
1. Establish the native app and data contracts
   ├── Add the native app target with a separate development bundle ID
   ├── Define Story, Comment, Feed, Article, and DownloadState models
   ├── Implement HN read and Algolia clients with fixture-based tests
   ├── Define cache policy: normal navigation may reuse data; refresh bypasses it
   ├── Add local preferences and bookmark storage
   └── Build and launch the empty native shell on simulator and device

2. Prove the main reading path
   ├── Top feed, 20-item pages, loading/empty/error states
   ├── Native pull to refresh fetches IDs and current story details
   ├── Discussion fetches the current story and comment count on open
   ├── Threaded comments, lazy replies, collapse, sort, and manual refresh
   ├── Keep each feed's loaded rows and scroll position when switching tabs
   └── Test: new replies update the feed count and appear after opening a story

3. Fill out everyday reading features
   ├── New, Best, Ask, Show, Launch HN, and arXiv feeds
   ├── Search, pagination, and full HN item fetch before opening a search hit
   ├── Bookmarks, Saved feed, settings, theme, and opening preference
   ├── Article extraction, reader view, original link, copy, and share
   └── Test feed restoration, saved items, reader fallback, and link handling

4. Add Hacker News account actions
   ├── Isolate website HTML parsing, form tokens, cookies, and redirects
   ├── Sign in/out; vote and undo on stories and comments
   ├── Post top-level comments and replies; submit URL or text stories
   ├── Handle expired sessions, rejected forms, and stale signed links
   └── Test with saved HTML fixtures, then verify on a real HN account

5. Build offline snapshots
   ├── Select source feed, story count, and bookmark inclusion
   ├── Persist stories, complete comment trees, articles, and image files
   ├── Cap downloaded article images at 250 MiB per snapshot while keeping text and comments
   ├── Show progress; support cancel, partial data, update, and delete
   ├── Read the snapshot with the radio off; never leak live requests into it
   ├── Check what can continue when iOS backgrounds or terminates the app
   └── Test interruption, restart, storage limits, and offline reading on device

6. Release
   ├── Replace the Capacitor app with the native app using the production bundle ID
   ├── Start with empty native app data; users sign in again and download new offline snapshots
   ├── Keep a separate Debug bundle ID; use the current app identity only for Release
   ├── Compare every branch of the feature tree against the native app
   ├── Run regression, accessibility, and performance checks on device
   └── Verify a clean install, sign-in, and new offline snapshot on device before release
```

Work in step 3 can proceed in parallel after the shared models and clients settle. The account website client can also proceed alongside reading features. Offline depends on the storage and reader choices. There is no dual-app support or local-data migration requirement.

## Verification and release gates

- Run the native unit, UI, accessibility, and performance checks for the replacement app. Keep relevant JavaScript tests while their code remains in use as a reference or service.
- Build and launch Release on an iPhone simulator, then run `xcodebuild test -project ios/NativeApp.xcodeproj -scheme NativeApp -destination 'platform=iOS Simulator,name=<installed iPhone simulator>'` on macOS. Build and test on a physical iPhone before release. CI selects an installed iPhone simulator automatically.
- Keep fixtures for HN items and refreshed feeds/discussions, Algolia hits, login pages, forms, vote links, bookmark persistence, offline restart/interruption, and reader HTML sanitization. Exercise live account actions separately because HN HTML can change.
- Before release, verify a clean native install, sign-in to HN, and a newly downloaded offline snapshot.

## Main risks

- HN's public API covers reading. Account writes depend on HTML pages, form fields, signed links, and cookie behavior in the current app.
- The current reader uses Readability JavaScript and DOM parsing. A Swift rewrite of extraction would add risk without improving the native screen experience.
- Offline snapshots can involve thousands of item requests and many images. Persist progress in small steps and test cancellation and interruption.
- Native navigation does not itself guarantee fresh data. Keep the feed and discussion refresh rules explicit and tested.

Current reference code: [`www/app.js`](../www/app.js), [`www/index.html`](../www/index.html), [`capacitor.config.json`](../capacitor.config.json), and [`test/comments.test.cjs`](../test/comments.test.cjs).
