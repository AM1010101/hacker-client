# Privacy Policy — Hacker Client

_Last updated: 30 December 2026_

Hacker Client ("the app") is an independent, unofficial, open-source client for
Hacker News. This policy explains what the app stores, what network connections
it makes, and what it does not do with your data.

## The short version

The app has no developer-operated servers. None of your reading data, bookmarks,
preferences, personal feeds, or account credentials are ever sent to the
developer, and there is no analytics, tracking, advertising, or third-party
tracking SDK in the app. When you choose to interact with Hacker News (voting,
commenting, submitting, or signing in), use Siri, or load linked web articles,
those requests go directly to the respective third-party services described
below.

## What the app stores locally

The app saves the following locally in its app container so it can function:

- **Your saved (bookmarked) stories, reading history, and saved AI tags** —
  including read state, hidden stories, visit timestamps, reading progress, and
  any AI-generated topic tags you choose to save.
- **Blocked users** — Hacker News usernames you choose to hide on this device.
- **Offline snapshots** — articles and discussion threads you choose to
  download for offline reading. Offline snapshots are excluded from iCloud and
  device backups.
- **Your personal feeds** — custom feed rules, local ranking signals, and
  optional feed drafts created via Siri, all ranked strictly on-device.
- **Your app preferences** — appearance, reader typography, enabled feeds, and
  optional custom AI summary prompts.
- **A record of which items you have upvoted** (`votedIDs`), so the app can
  reflect your upvotes in the interface. This list is cleared when you sign out.
- **Your Hacker News username and session cookie**, if you choose to sign in.
  Your username is stored locally in `UserDefaults` while you are signed in and
  removed when you sign out; the session cookie is kept in `HTTPCookieStorage`
  to keep you logged in and cleared on sign-out. **Your password is never
  stored by the app.** It is sent only to Hacker News (`news.ycombinator.com`)
  over HTTPS at the moment you sign in, just as in a web browser, and is not
  retained afterwards.

Local app data other than offline snapshots (such as bookmarks, preferences,
reading history, personal feeds, and saved AI tags) may be included in standard
iCloud or encrypted device backups managed by iOS according to your device
backup settings. None of this data is sent to the developer.

## On-device AI summaries & Siri

- **AI summaries:** On devices running iOS 26 or later with Apple Intelligence
  enabled, article text and comment threads are summarized locally on your
  device using Apple's `FoundationModels` framework. No content is sent to the
  developer or to any external AI server.
- **Siri drafts:** If you use Siri to draft a personal feed, Apple processes
  your spoken request under Apple's privacy policy and passes the resulting
  text to the app; only the resulting feed draft is stored locally on your
  device.

## Network connections the app makes

To load content and let you participate on Hacker News, the app connects
directly to:

- **Hacker News (`news.ycombinator.com`)** — to sign in, vote, comment, reply,
  and submit posts on your behalf. Any votes, comments, or submissions you make
  are sent directly to Hacker News and become subject to Hacker News's rules
  and privacy policy.
- **Hacker News Firebase API (`hacker-news.firebaseio.com`, hosted by Google)**
  — to load public feeds, stories, and comments.
- **Hacker News Algolia Search API (`hn.algolia.com`)** — used for three
  purposes: (1) search queries you enter in Search, (2) loading the Launch HN
  and arXiv themed feeds, and (3) fetching public discussion threads by story
  ID for AI summaries.
- **Linked article websites (`WKWebView` / browser)** — when you read an
  article in the in-app reader, download an offline snapshot, or open a link in
  your browser, the app loads the destination webpage directly. Articles open
  in a live `WKWebView` that runs the site's scripts, can store cookies, and
  exposes your IP address to the destination website, governed by that site's
  own privacy policy.

The developer of Hacker Client does not receive any data from these
connections.

## Your controls & data deletion

- **Sign out:** Go to **Settings ▸ Hacker News account** and sign out to clear
  your stored username, session cookie, and local upvote record (`votedIDs`).
- **Clear reading history:** Go to **Settings ▸ Clear reading history** to
  remove read stories, hidden stories, visit timestamps, and saved AI tags.
- **Manage blocked users:** Go to **Settings ▸ Blocked users** to view or
  unblock users.
- **Delete offline snapshots:** Go to the **Offline** tab and tap **Delete
  snapshot**.
- **Delete all local data:** Deleting the app removes all locally stored data
  from your device.

## Children's privacy

The app is not directed at children and does not knowingly collect
information from anyone. Content shown from Hacker News is uncurated.

## Changes to this policy

If this policy changes, the updated version will be posted at this URL with a
new "Last updated" date.

## Contact

Questions about this policy can be submitted via GitHub Issues at
https://github.com/AM1010101/hacker-client/issues.

---

_Hacker Client is not affiliated with, authorized, or endorsed by Y
Combinator or Hacker News. "Hacker News" is a service of Y Combinator._
