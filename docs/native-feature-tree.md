# Hacker Client feature tree

Current app behavior to account for in a native iPhone rewrite. This is an inventory of what exists, not a proposed build order. The main sources are `www/index.html`, `www/app.js`, and `capacitor.config.json`.

```text
Hacker Client
├── Navigation and app state
│   ├── Feed tabs: Top, New, Best, Ask, Show, Launch, arXiv, Saved, Offline
│   ├── Optional tab visibility; Top always visible
│   ├── Return to a feed at its prior position, with its loaded stories and scroll position
│   ├── Tap the active tab to scroll to the top
│   └── Screens: feed, comments, reader, search, account, submission, settings
│
├── Story feeds
│   ├── Hacker News feeds: Top, New, Best, Ask, Show
│   │   ├── Fetch ordered story IDs and load story details in pages of 20
│   │   ├── Show rank, title, source domain, score, author, age, and comment count
│   │   ├── Pull to refresh IDs and story details, including current comment counts
│   │   ├── Load more, loading placeholders, empty states, and retry on failure
│   │   └── Keep already visited feed positions until that feed is refreshed
│   ├── Launch HN feed: recent matching stories from Algolia, filtered by title
│   └── arXiv feed: recent matching stories from Algolia, filtered by URL
│       └── Both special feeds paginate and use normal story actions
│
├── Story actions
│   ├── Tap story: open Reader or original site, according to preference
│   │   └── Text posts without an article URL open comments
│   ├── Tap comment count: open the discussion
│   ├── Bookmark or remove bookmark from feed or discussion
│   ├── Upvote or undo an upvote while signed in
│   └── Open external links in the system browser
│
├── Comments and replies
│   ├── Fetch the current story and comment count when opening a discussion
│   ├── Manual Refresh fetches the current story and top-level comments again
│   ├── Show threaded comments, author, age, body, deleted state, and reply count
│   ├── Expand replies on demand; hide replies or collapse a whole comment
│   ├── Sort each comment level by Hacker News order, newest, or oldest
│   ├── Open links inside comments externally
│   ├── Share article link plus Hacker News discussion link
│   ├── Bookmark, upvote, or undo a story upvote from the discussion
│   ├── Signed-in actions: add a top-level comment, reply, upvote or undo a comment vote
│   └── Show newly posted comments immediately, plus loading and failure states
│
├── Reader and sharing
│   ├── Extract article title, byline, text, and images into a reading view
│   ├── Use a saved article when available; otherwise fetch and extract it live
│   ├── Keep extracted live articles in a session cache
│   ├── Open the original article or links within it externally
│   ├── Share the article URL; copy the reader's plain text
│   └── Show a fallback and original link when extraction fails
│
├── Search
│   ├── Search past Hacker News stories through Algolia
│   ├── Debounce typing and support keyboard submission
│   ├── Show matching stories with the normal story actions
│   └── Show empty, no-results, and network-error states
│
├── Account and posting
│   ├── Sign in to Hacker News; maintain session cookie; sign out
│   ├── Gate voting and submission on sign-in
│   ├── Use Hacker News signed links and HTML forms for voting and posting
│   ├── Add comments and replies; handle expired sessions and rejected posts
│   └── Submit URL stories or text posts with title and form validation
│
├── Saved stories
│   ├── Persist bookmarks across app launches
│   ├── Saved tab ordered by story time
│   └── Open, vote, read, and discuss saved stories
│
├── Offline snapshot
│   ├── Choose 20, 50, 100, or 200 stories from the last viewed standard feed
│   ├── Optionally include bookmarked stories
│   ├── Save story details and complete comment trees
│   ├── Extract and save article text and usable images
│   ├── Show download phase, progress, counts, size, and cancel control
│   ├── Make completed parts readable while the download continues
│   ├── Keep usable partial data after interruption or cancellation
│   ├── Read saved stories, comments, and articles without network access
│   ├── Refresh the visible saved comments as a download progresses
│   └── Update or delete the snapshot
│
├── Settings and persistence
│   ├── Appearance: system, light, dark
│   ├── Story opening: Reader or original site
│   ├── Show or hide each optional feed
│   ├── Remember comment sort, bookmarks, and votes made in this app
│   └── Show current account state and sign-in or sign-out controls
│
└── Native rewrite and release continuity
    ├── Replace web screens and navigation with native iPhone UI
    ├── Recreate network, caching, refresh, and error behavior
    ├── Render HN comment HTML and extracted article HTML safely
    ├── Start with clean native preferences, bookmarks, votes, account session, and offline storage
    ├── Ask users to sign in again and download a new native offline snapshot
    ├── Preserve the app identity, icon, privacy disclosures, and store listing
    └── Verify feature parity on device, including offline mode and account actions
```

## Data sources and parity checks

- Hacker News Firebase supplies the standard feeds, full story items, comment counts, and comment trees.
- Algolia supplies search, Launch HN, and arXiv discovery. Search and themed-feed hits need a full Hacker News item fetch before opening comments.
- Hacker News HTML pages supply sign-in and write actions. Their form fields and signed vote links are a separate dependency from the public read API.
- The feed count is the story's total `descendants` value. Opening comments fetches the story again, so the discussion can be newer than the feed row.
- The current offline snapshot lives in IndexedDB; settings, bookmarks, and remembered votes live in localStorage. The native release intentionally starts with clean native data and does not import these stores or the WebKit session.
