const API = "https://hacker-news.firebaseio.com/v0";
const PAGE_SIZE = 20;
const BOOKMARK_KEY = "hn_bookmarks";
const OFFLINE_FEED = "offline"; // the ✈ tab's pseudo-feed
const LAUNCH_FEED = "launch"; // 🚀 tab: "Launch HN" posts, via Algolia
const ARXIV_FEED = "arxiv"; // 📄 tab: HN stories linking to arxiv.org, via Algolia
// Pseudo-feeds are built on the fly (bookmarks, offline snapshot, or Algolia
// queries) rather than from a Firebase id list, so they're never cached and
// never used as the offline-download source.
const DYNAMIC_FEEDS = new Set([OFFLINE_FEED, LAUNCH_FEED, ARXIV_FEED, "saved"]);

const state = {
  feed: "topstories",
  ids: [],
  shown: 0,
  loading: false,
  fresh: false,
  // cache of fetched story objects, so opening comments / bookmarking is instant
  stories: {},
};

// Per-tab memory: leaving a feed remembers its loaded ids, how many were paged
// in, and the scroll position, so switching back lands you exactly where you
// were (re-rendered from the story cache above — no network). Pull-to-refresh
// and the retry button clear a feed's entry so it reloads.
const feedCache = {};

// ---- Bookmarks (persisted full story objects) ----
function loadBookmarks() {
  try {
    return JSON.parse(localStorage.getItem(BOOKMARK_KEY)) || {};
  } catch {
    return {};
  }
}
function saveBookmarks(b) {
  localStorage.setItem(BOOKMARK_KEY, JSON.stringify(b));
}
let bookmarks = loadBookmarks();
const isBookmarked = (id) => Object.prototype.hasOwnProperty.call(bookmarks, id);

// ---- Upvotes (remember votes made in this app between sessions) ----
const VOTE_KEY = "hn_voted";
let votedIds = new Set(JSON.parse(localStorage.getItem(VOTE_KEY) || "[]"));
const hasVoted = (id) => votedIds.has(Number(id));
function setVoted(id, voted) {
  if (voted) votedIds.add(Number(id));
  else votedIds.delete(Number(id));
  localStorage.setItem(VOTE_KEY, JSON.stringify([...votedIds]));
}

function toggleBookmark(story) {
  if (!story) return;
  if (isBookmarked(story.id)) {
    delete bookmarks[story.id];
  } else {
    bookmarks[story.id] = story;
  }
  saveBookmarks(bookmarks);
}

// ---- Theme (light / dark / system) ----
const THEME_KEY = "hn_theme";
const getTheme = () => localStorage.getItem(THEME_KEY) || "system";
function applyTheme(t) {
  if (t === "light" || t === "dark")
    document.documentElement.setAttribute("data-theme", t);
  else document.documentElement.removeAttribute("data-theme");
}
function setTheme(t) {
  localStorage.setItem(THEME_KEY, t);
  applyTheme(t);
}

// ---- Feed visibility preferences ----
const FEEDS_KEY = "hn_feeds";
const OPTIONAL_FEEDS = [
  { feed: "newstories", label: "New" },
  { feed: "beststories", label: "Best" },
  { feed: "askstories", label: "Ask" },
  { feed: "showstories", label: "Show" },
  { feed: "launch", label: "🚀 Launch" },
  { feed: "arxiv", label: "📄 arXiv" },
  { feed: "saved", label: "★ Saved" },
  { feed: "offline", label: "✈️ Offline" },
];
function loadFeedPrefs() {
  let saved = {};
  try { saved = JSON.parse(localStorage.getItem(FEEDS_KEY)) || {}; } catch {}
  const prefs = {};
  OPTIONAL_FEEDS.forEach(({ feed }) => { prefs[feed] = saved[feed] !== false; });
  return prefs;
}
let feedPrefs = loadFeedPrefs();
const saveFeedPrefs = () => localStorage.setItem(FEEDS_KEY, JSON.stringify(feedPrefs));

// ---- Link opening preference ----
// "reader" (default) opens the distraction-free reader when a story is tapped;
// "original" jumps straight to the source page. Either way the reader keeps an
// "Open original" link and the comments screen keeps a "Read article" button,
// so both destinations are always one tap away.
const OPEN_MODE_KEY = "hn_open_mode";
function loadOpenMode() {
  return localStorage.getItem(OPEN_MODE_KEY) === "original" ? "original" : "reader";
}
let openMode = loadOpenMode();
const saveOpenMode = () => localStorage.setItem(OPEN_MODE_KEY, openMode);

// ---- DOM ----
const listEl = document.getElementById("list");
const loadMoreEl = document.getElementById("load-more");
const mainHeader = document.getElementById("main-header");
const commentsScreen = document.getElementById("comments-screen");
const readerScreen = document.getElementById("reader-screen");
const commentsStoryEl = document.getElementById("comments-story");
const commentsTreeEl = document.getElementById("comments-tree");
const commentsSortEl = document.getElementById("comments-sort");
const commentsRefreshBtn = document.getElementById("comments-refresh");
const commentsStatusEl = document.getElementById("comments-status");
const detailBookmarkBtn = document.getElementById("detail-bookmark");
const authScreen = document.getElementById("auth-screen");
const submitScreen = document.getElementById("submit-screen");
const settingsScreen = document.getElementById("settings-screen");
const searchScreen = document.getElementById("search-screen");

// Overlay screens stack on top of the list. Only restore the list chrome
// (header + scroll) once every overlay is closed, so opening one overlay on
// top of another (e.g. sign-in from Settings) doesn't reveal the list early.
function openOverlay(screen) {
  screen.hidden = false;
  mainHeader.style.display = "none";
  document.body.style.overflow = "hidden";
  screen.scrollTop = 0;
}
function closeOverlay(screen) {
  screen.hidden = true;
  if (
    commentsScreen.hidden && authScreen.hidden && submitScreen.hidden &&
    settingsScreen.hidden && searchScreen.hidden && readerScreen.hidden
  ) {
    mainHeader.style.display = "";
    document.body.style.overflow = "";
  }
}

// ---- Helpers ----
function domainFromUrl(url) {
  if (!url) return "";
  try {
    return new URL(url).hostname.replace(/^www\./, "");
  } catch {
    return "";
  }
}

function timeAgo(unixSeconds) {
  const s = Math.floor(Date.now() / 1000 - unixSeconds);
  const units = [
    [31536000, "y"], [2592000, "mo"], [86400, "d"],
    [3600, "h"], [60, "m"],
  ];
  for (const [secs, label] of units) {
    const v = Math.floor(s / secs);
    if (v >= 1) return `${v}${label} ago`;
  }
  return "just now";
}

function escapeHtml(str) {
  const div = document.createElement("div");
  div.textContent = str;
  return div.innerHTML;
}

async function fetchJson(url, options) {
  const res = await fetch(url, options);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
}

// True while the ✈ (offline) tab is the active feed. Comment/reader overlays
// opened on top of it keep state.feed === OFFLINE_FEED, so this stays true and
// their reads are served from the local snapshot instead of the network.
const isOfflineCtx = () => state.feed === OFFLINE_FEED;

// Fetch one HN item (story OR comment) by id. In the offline tab this reads the
// downloaded snapshot from IndexedDB and never touches the network.
async function fetchItem(id, fresh = false) {
  if (isOfflineCtx()) return offlineGetItem(id);
  return fetchJson(`${API}/item/${id}.json`, fresh ? { cache: "no-store" } : undefined);
}

async function fetchStory(id, fresh = false) {
  if (isOfflineCtx()) return offlineGetItem(id);
  if (!fresh && state.stories[id]) return state.stories[id];
  if (!fresh && bookmarks[id]) return bookmarks[id];
  const s = await fetchItem(id, fresh);
  if (s) state.stories[id] = s;
  return s;
}

// Open external links (article URLs, links inside comments) in the system browser.
// Capacitor's iOS WebView routes target="_blank" http(s) links to Safari.
function openUrl(url) {
  window.open(url, "_blank");
}

// ==========================================================================
// HN account layer — drives the real news.ycombinator.com site.
// There is no official write API, so login/upvote/comment/submit are done by
// posting to the HTML site. Requests run through Capacitor's native HTTP
// (enabled in capacitor.config.json), which bypasses CORS and persists the
// session cookie in the native cookie jar. Only the session cookie is stored,
// never the password.
// ==========================================================================
const HN = "https://news.ycombinator.com";
const auth = { user: localStorage.getItem("hn_user") || null };
const isLoggedIn = () => !!auth.user;

async function hnGet(path, options = {}) {
  const res = await fetch(`${HN}${path}`, { ...options, headers: { Accept: "text/html" } });
  return res.text();
}

async function hnPostForm(path, params) {
  const body = Object.entries(params)
    .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`)
    .join("&");
  const res = await fetch(`${HN}${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body,
  });
  return res.text();
}

// The logged-in user's name appears as <a id="me" href="user?id=NAME">.
function parseLoggedInUser(html) {
  const m = html.match(/id="me"[^>]*href="user\?id=([^"&]+)"/);
  return m ? decodeURIComponent(m[1]) : null;
}

async function whoami() {
  try {
    return parseLoggedInUser(await hnGet("/news"));
  } catch {
    return null;
  }
}

async function login(username, password) {
  const html = await hnPostForm("/login", {
    acct: username,
    pw: password,
    goto: "news",
  });
  let user = parseLoggedInUser(html);
  if (!user) {
    if (/Bad login/i.test(html)) throw new Error("Incorrect username or password.");
    // Some redirect behaviours don't return the news page; verify directly.
    user = await whoami();
    if (!user) throw new Error("Login failed — please try again.");
  }
  auth.user = user;
  localStorage.setItem("hn_user", user);
  return user;
}

async function logout() {
  try {
    const m = (await hnGet("/news")).match(/href="logout\?auth=([^"&]+)"/);
    if (m) await hnGet(`/logout?auth=${m[1]}&goto=news`);
  } catch {}
  auth.user = null;
  localStorage.removeItem("hn_user");
}

// HN embeds signed upvote and unvote links in the item page. Use those links
// rather than inventing a vote URL; HN can stop offering unvote after a while.
function voteLinks(html, id) {
  const page = new DOMParser().parseFromString(html, "text/html");
  return {
    up: page.getElementById(`up_${id}`)?.getAttribute("href"),
    un: page.getElementById(`un_${id}`)?.getAttribute("href"),
  };
}

async function voteItem(id, wantVoted) {
  const html = await hnGet(`/item?id=${id}`, { cache: "no-store" });
  const links = voteLinks(html, id);
  const currentVoted = !!links.un;
  if (currentVoted === wantVoted && (links.up || links.un))
    return { voted: currentVoted, changed: false };
  const href = wantVoted ? links.up : links.un;
  if (!href) {
    if (!parseLoggedInUser(html))
      throw new Error("Session expired. Please sign in again.");
    throw new Error(wantVoted
      ? "Voting isn't available for this item."
      : "Hacker News no longer allows undoing this vote.");
  }
  const url = new URL(href, HN);
  if (url.origin !== HN || url.pathname !== "/vote" ||
      url.searchParams.get("id") !== String(id) ||
      url.searchParams.get("how") !== (wantVoted ? "up" : "un") ||
      !url.searchParams.get("auth"))
    throw new Error("Couldn't verify the Hacker News vote link.");
  await hnGet(url.pathname + url.search);
  const confirmed = voteLinks(await hnGet(`/item?id=${id}`, { cache: "no-store" }), id);
  if (!!confirmed.un !== wantVoted)
    throw new Error("Hacker News didn't confirm the vote. Try again.");
  return { voted: wantVoted, changed: true };
}

// Post a comment/reply. HN gates comment posting with a per-form `hmac` token,
// scraped from the item page (top-level) or the reply?id= page (reply).
async function postComment(parentId, text, isReply) {
  const page = isReply ? `/reply?id=${parentId}` : `/item?id=${parentId}`;
  const html = await hnGet(page);
  const m = html.match(/name=["']hmac["']\s+value=["']([^"']+)["']/);
  if (!m) {
    if (!parseLoggedInUser(html))
      throw new Error("Session expired. Please sign in again.");
    throw new Error("Couldn't load the comment form.");
  }
  const result = await hnPostForm("/comment", {
    parent: parentId,
    goto: `item?id=${parentId}`,
    hmac: m[1],
    text,
  });
  // HN bounces back to the item page on success; an error page keeps the form.
  if (/please try again|that's not a valid/i.test(result))
    throw new Error("HN rejected the comment. Try again in a moment.");
  return true;
}

// Submit a new story. The submit page carries a one-time `fnid`; posting to /r
// with it creates the item. HN redirects to /newest on success and re-renders
// the submit form (fnop=submit-page) on validation errors.
async function submitStory({ title, url, text }) {
  const page = await hnGet("/submit");
  const m = page.match(/name=["']fnid["']\s+value=["']([^"']+)["']/);
  if (!m) {
    if (!parseLoggedInUser(page))
      throw new Error("Session expired. Please sign in again.");
    throw new Error("Couldn't load the submit form.");
  }
  const params = { fnid: m[1], fnop: "submit-page", title };
  if (url) params.url = url;
  if (text) params.text = text;
  const res = await hnPostForm("/r", params);
  if (/that url has already been submitted/i.test(res))
    throw new Error("That URL was already submitted to HN.");
  // Still on the submit page → a validation error (empty/blank title, etc.).
  if (/name=["']fnop["']\s+value=["']submit-page["']/.test(res))
    throw new Error("Submission rejected. Check the title and URL.");
  return true;
}

const bookmarkIcon = (filled) =>
  `<svg viewBox="0 0 24 24" width="22" height="22" fill="${
    filled ? "currentColor" : "none"
  }" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"/></svg>`;

const voteIcon = () =>
  `<svg viewBox="0 0 16 16" width="13" height="13" aria-hidden="true"><path d="M8 2.5l5.5 9.5H2.5z" fill="currentColor"/></svg>`;
const voteButton = (id, voted) =>
  `<button class="vote-btn ${voted ? "voted" : ""}" data-vote data-id="${id}" aria-label="${voted ? "Undo upvote" : "Upvote"}" aria-pressed="${voted}">${voteIcon()}</button>`;

// Lightweight transient message (vote errors, etc.)
let toastTimer;
function toast(msg) {
  let el = document.getElementById("toast");
  if (!el) {
    el = document.createElement("div");
    el.id = "toast";
    el.className = "toast";
    document.body.appendChild(el);
  }
  el.textContent = msg;
  el.classList.add("show");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.remove("show"), 2400);
}

// ---- Comment composer ----
const composerHtml = (parentId, isReply, placeholder) => `
  <div class="composer" data-parent="${parentId}" data-reply="${isReply ? 1 : 0}">
    <textarea class="composer-input" rows="${isReply ? 3 : 4}" placeholder="${placeholder}"></textarea>
    <div class="composer-actions">
      ${isReply ? `<button class="composer-btn ghost" data-cancel>Cancel</button>` : ""}
      <button class="composer-btn" data-send>${isReply ? "Reply" : "Add comment"}</button>
    </div>
  </div>`;

// Render user-entered text optimistically (HN does richer formatting server-side).
function formatOwnText(text) {
  const esc = escapeHtml(text.trim());
  return "<p>" + esc.replace(/\n\n+/g, "</p><p>").replace(/\n/g, "<br>") + "</p>";
}

function makeOwnCommentNode(text) {
  const node = document.createElement("div");
  node.className = "comment";
  node.innerHTML = `
    <div class="c-head">
      <span class="author">${escapeHtml(auth.user)}</span>
      <span>just now</span>
      <span class="collapse-hint">[–]</span>
    </div>
    <div class="c-text">${formatOwnText(text)}</div>
    <div class="c-kids"></div>`;
  node._kids = [];
  return node;
}

// Submit a composer's contents. On success inserts the comment optimistically.
async function submitComposer(composer, onPosted) {
  const input = composer.querySelector(".composer-input");
  const sendBtn = composer.querySelector("[data-send]");
  const text = input.value.trim();
  if (!text) return;
  const parentId = Number(composer.dataset.parent);
  const isReply = composer.dataset.reply === "1";
  sendBtn.disabled = true;
  sendBtn.textContent = "Posting…";
  try {
    await postComment(parentId, text, isReply);
    onPosted(text);
    toast("Comment posted.");
  } catch (e) {
    toast(e.message || "Couldn't post.");
    sendBtn.disabled = false;
    sendBtn.textContent = isReply ? "Reply" : "Add comment";
  }
}

// Shared upvote handler. `scoreScope` is the element containing the .points label to bump.
async function handleVote(id, btn, scoreScope) {
  if (!isLoggedIn()) {
    openAuthScreen();
    return;
  }
  if (btn.classList.contains("voting")) return;
  const wantVoted = !btn.classList.contains("voted");
  btn.classList.add("voting");
  try {
    const result = await voteItem(id, wantVoted);
    setVoted(id, result.voted);
    document.querySelectorAll(`[data-vote][data-id="${id}"]`).forEach((voteBtn) => {
      voteBtn.classList.toggle("voted", result.voted);
      voteBtn.setAttribute("aria-label", result.voted ? "Undo upvote" : "Upvote");
      voteBtn.setAttribute("aria-pressed", String(result.voted));
    });
    if (result.changed && scoreScope) {
      const pts = scoreScope.querySelector(".points");
      if (pts) {
        const n = (parseInt(pts.dataset.score, 10) || 0) + (result.voted ? 1 : -1);
        pts.dataset.score = n;
        pts.textContent = `${n} pts`;
      }
    }
  } catch (e) {
    toast(e.message || "Vote failed.");
  } finally {
    btn.classList.remove("voting");
  }
}

// ---- Story list rendering ----
function showSkeletons(n = 8) {
  listEl.innerHTML = Array.from({ length: n })
    .map(
      () => `<div class="skeleton"><div class="bar" style="width:85%"></div><div class="bar short"></div></div>`
    )
    .join("");
}

function showError() {
  loadMoreEl.hidden = true;
  listEl.innerHTML = `<div class="error"><p>Couldn't load stories.</p><button id="retry">Try again</button></div>`;
  document.getElementById("retry").addEventListener("click", () => loadFeed(state.feed));
}

function showEmpty(message) {
  loadMoreEl.hidden = true;
  listEl.innerHTML = `<div class="error"><p>${message}</p></div>`;
}

function renderStory(story, rank) {
  if (!story) return "";
  const domain = domainFromUrl(story.url);
  const primaryUrl = story.url || `https://news.ycombinator.com/item?id=${story.id}`;
  const saved = isBookmarked(story.id);
  return `
    <article class="story" data-id="${story.id}" data-url="${primaryUrl}">
      <div class="rank">${rank}</div>
      <div class="story-body">
        <h2 class="story-title">${escapeHtml(story.title || "(untitled)")}${
          domain ? ` <span class="domain">(${domain})</span>` : ""
        }</h2>
        <div class="story-meta">
          ${voteButton(story.id, hasVoted(story.id))}
          <span class="points" data-score="${story.score ?? 0}">${story.score ?? 0} pts</span>
          <span>by ${escapeHtml(story.by || "?")}</span>
          <span>${timeAgo(story.time || 0)}</span>
          <button class="comments-link" data-comments>
            <svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg>
            ${story.descendants ?? 0}
          </button>
        </div>
      </div>
      <button class="bookmark-btn ${saved ? "saved" : ""}" data-bookmark aria-label="Bookmark">
        ${bookmarkIcon(saved)}
      </button>
    </article>`;
}

async function renderMore() {
  if (state.loading) return;
  state.loading = true;
  const slice = state.ids.slice(state.shown, state.shown + PAGE_SIZE);
  try {
    const stories = await Promise.all(slice.map((id) => fetchStory(id, state.fresh)));
    const html = stories
      .map((s, i) => renderStory(s, state.shown + i + 1))
      .join("");
    listEl.insertAdjacentHTML("beforeend", html);
    state.shown += slice.length;
    loadMoreEl.hidden = state.shown >= state.ids.length;
  } catch (e) {
    if (state.shown === 0) showError();
  } finally {
    state.loading = false;
  }
}

function renderSaved() {
  const saved = Object.values(bookmarks).sort((a, b) => (b.time || 0) - (a.time || 0));
  loadMoreEl.hidden = true;
  if (saved.length === 0) {
    showEmpty("No bookmarks yet. Tap the ★ on a story to save it.");
    return;
  }
  listEl.innerHTML = saved.map((s, i) => renderStory(s, i + 1)).join("");
}

// ---- Algolia-backed pseudo-feeds (🚀 Launch HN, 📄 arXiv) ----
// Both surface a themed slice of HN via the same Algolia index that powers
// search, ordered newest-first, then rendered through the normal story pipeline
// so comments / upvote / reader / bookmarks all work unchanged.
const ALGOLIA_BY_DATE = "https://hn.algolia.com/api/v1/search_by_date";
// Algolia paginates its index but caps how deep you can page (default 1000
// hits total), so clamp to that to avoid requesting a page it will reject.
const ALGOLIA_MAX_HITS = 1000;

// Live pagination context for whichever Algolia feed is showing. Rebuilt on
// each fresh feed load; consulted by the shared "Load more" button.
let algoliaCtx = null;

// Fetch one page, mapped to story shape and filtered to the ones we want to
// keep. Records the (clamped) total page count back onto ctx.
async function fetchAlgoliaPage(ctx, page) {
  const data = await fetchJson(
    `${ALGOLIA_BY_DATE}?query=${encodeURIComponent(ctx.query)}&tags=story` +
      `&hitsPerPage=${ctx.hitsPerPage}&page=${page}`
  );
  const cap = Math.ceil(ALGOLIA_MAX_HITS / ctx.hitsPerPage);
  ctx.nbPages = Math.min(data.nbPages ?? 1, cap);
  return (data.hits || [])
    .filter((h) => h.title || h.story_title)
    .map(hitToStory)
    .filter(ctx.keep);
}

async function renderAlgoliaFeed(feed, opts) {
  const ctx = (algoliaCtx = { feed, page: 0, nbPages: 1, loading: false, hitsPerPage: 50, ...opts });
  showSkeletons();
  loadMoreEl.hidden = true;
  try {
    const stories = await fetchAlgoliaPage(ctx, 0);
    if (state.feed !== feed) return; // user switched tabs mid-fetch
    if (!stories.length && ctx.nbPages <= 1) {
      showEmpty(ctx.emptyMsg);
      return;
    }
    listEl.innerHTML = stories.map((s, i) => renderStory(s, i + 1)).join("");
    loadMoreEl.hidden = ctx.page >= ctx.nbPages - 1;
    // First page filtered down to nothing but more exist — pull the next.
    if (!stories.length && !loadMoreEl.hidden) loadMoreAlgolia();
  } catch (e) {
    if (state.feed === feed) showError();
  }
}

// Append the next non-empty Algolia page. Because each page is filtered (a
// Launch HN page may contain only a few real launches), skip forward over any
// pages that filter down to nothing rather than leaving a dead button.
async function loadMoreAlgolia() {
  const ctx = algoliaCtx;
  if (!ctx || ctx.loading || state.feed !== ctx.feed) return;
  ctx.loading = true;
  loadMoreEl.disabled = true;
  loadMoreEl.textContent = "Loading…";
  try {
    let appended = 0;
    while (ctx.page < ctx.nbPages - 1 && appended === 0) {
      ctx.page += 1;
      const stories = await fetchAlgoliaPage(ctx, ctx.page);
      if (state.feed !== ctx.feed) return; // switched away mid-fetch
      if (stories.length) {
        const rank = listEl.querySelectorAll(".story").length;
        listEl.insertAdjacentHTML(
          "beforeend",
          stories.map((s, i) => renderStory(s, rank + i + 1)).join("")
        );
        appended = stories.length;
      }
    }
  } catch (e) {
    toast("Couldn't load more.");
  } finally {
    ctx.loading = false;
    loadMoreEl.disabled = false;
    loadMoreEl.textContent = "Load more";
    if (state.feed === ctx.feed) loadMoreEl.hidden = ctx.page >= ctx.nbPages - 1;
  }
}

// "Launch HN:" posts are text stories with no dedicated Firebase endpoint, so
// we query the phrase and keep only titles that actually start with it.
function renderLaunchFeed() {
  return renderAlgoliaFeed(LAUNCH_FEED, {
    query: "Launch HN",
    keep: (s) => /^launch hn[:\s]/i.test(s.title || ""),
    emptyMsg: "No recent Launch HN posts found. Try again later.",
    // Launches are sparse (~1/day), so scan a wider window to fill the feed.
    hitsPerPage: 100,
  });
}

// Papers: HN stories that link to arxiv.org. Query the domain, then filter to
// hits whose URL is actually on arxiv.org (the query alone also matches titles).
function renderArxivFeed() {
  return renderAlgoliaFeed(ARXIV_FEED, {
    query: "arxiv.org",
    keep: (s) => /(^|\/\/)([\w.-]+\.)?arxiv\.org\//i.test(s.url || ""),
    emptyMsg: "No recent arXiv papers found. Try again later.",
  });
}

// Remember the current feed's position before navigating away from it.
function cacheCurrentFeed() {
  // Pseudo-feeds (Saved, ✈ Offline, 🚀 Launch, 📄 arXiv) are always rebuilt.
  if (DYNAMIC_FEEDS.has(state.feed)) return;
  feedCache[state.feed] = {
    ids: state.ids,
    shown: state.shown,
    scrollY: window.scrollY,
  };
}

// Re-render a previously-visited feed from memory and restore its scroll.
async function restoreFeed(feed, cache) {
  state.feed = feed;
  state.fresh = false;
  state.ids = cache.ids;
  state.shown = 0;
  state.loading = false;
  loadMoreEl.hidden = true;

  const slice = cache.ids.slice(0, cache.shown);
  const stories = await Promise.all(slice.map((id) => fetchStory(id)));
  if (state.feed !== feed) return; // user switched again mid-restore
  listEl.innerHTML = stories.map((s, i) => renderStory(s, i + 1)).join("");
  state.shown = slice.length;
  loadMoreEl.hidden = state.shown >= state.ids.length;
  requestAnimationFrame(() => {
    if (state.feed === feed) window.scrollTo({ top: cache.scrollY });
  });
}

async function loadFeed(feed, fresh = false) {
  delete feedCache[feed]; // a fresh load supersedes any remembered position
  state.feed = feed;
  state.fresh = fresh;
  if (!DYNAMIC_FEEDS.has(feed)) lastRealFeed = feed;
  state.shown = 0;
  state.ids = [];
  state.loading = false;

  if (feed === "saved") {
    renderSaved();
    return;
  }
  if (feed === OFFLINE_FEED) {
    renderOffline();
    return;
  }
  if (feed === LAUNCH_FEED) {
    renderLaunchFeed();
    return;
  }
  if (feed === ARXIV_FEED) {
    renderArxivFeed();
    return;
  }

  showSkeletons();
  loadMoreEl.hidden = true;
  try {
    state.ids = await fetchJson(`${API}/${feed}.json`, fresh ? { cache: "no-store" } : undefined);
    listEl.innerHTML = "";
    await renderMore();
  } catch (e) {
    showError();
  }
}

// ---- Comments screen ----
let currentStory = null;
let commentsRenderSeq = 0;
const COMMENT_SORT_KEY = "hn_comment_sort";
let commentSort = localStorage.getItem(COMMENT_SORT_KEY) || "hn";
if (!["hn", "newest", "oldest"].includes(commentSort)) commentSort = "hn";
commentsSortEl.value = commentSort;

function sortCommentGroup(container) {
  const nodes = Array.from(container.children).filter((el) => el.classList.contains("comment"));
  nodes.sort((a, b) => {
    const rank = Number(a.dataset.rank) - Number(b.dataset.rank);
    if (commentSort === "hn") return rank;
    const aTime = Number(a.dataset.time) || 0;
    const bTime = Number(b.dataset.time) || 0;
    if (!aTime && !bTime) return rank;
    if (!aTime) return 1;
    if (!bTime) return -1;
    return (commentSort === "newest" ? bTime - aTime : aTime - bTime) || rank;
  });
  nodes.forEach((node) => container.appendChild(node));
}

function sortVisibleComments() {
  sortCommentGroup(commentsTreeEl);
  commentsTreeEl.querySelectorAll(".c-kids").forEach(sortCommentGroup);
}

commentsSortEl.addEventListener("change", () => {
  commentSort = commentsSortEl.value;
  localStorage.setItem(COMMENT_SORT_KEY, commentSort);
  sortVisibleComments();
});
commentsRefreshBtn.addEventListener("click", () => refreshComments());

function updateDetailBookmark() {
  if (!currentStory) return;
  const saved = isBookmarked(currentStory.id);
  detailBookmarkBtn.innerHTML = bookmarkIcon(saved);
  detailBookmarkBtn.classList.toggle("saved-detail", saved);
}

// Open the native share sheet (Web Share API works in the iOS WKWebView),
// falling back to copying `copyText` if sharing isn't available or fails.
async function runShare(shareData, copyText) {
  if (navigator.share) {
    try {
      await navigator.share(shareData);
      return;
    } catch (e) {
      // User dismissed the sheet — not an error, just stop.
      if (e && e.name === "AbortError") return;
      // Anything else: fall through to the clipboard fallback.
    }
  }
  try {
    await navigator.clipboard.writeText(copyText);
    toast("Link copied");
  } catch {
    toast("Couldn't share this link.");
  }
}

// Share from the HN comments screen: the original article link on top with the
// HN discussion link under it, so both travel together.
async function shareDiscussion(story) {
  if (!story) return;
  const hnUrl = `${HN}/item?id=${story.id}`;
  const title = story.title || "Hacker News";
  const lines = [title];
  if (story.url) lines.push(story.url);
  lines.push(`Comments: ${hnUrl}`);
  const text = lines.join("\n");
  await runShare({ title, text }, text);
}

// Share from the reader: the original article link (falls back to the HN item
// link for text/Ask posts that have no external URL).
async function shareArticle(story) {
  if (!story) return;
  const url = story.url || `${HN}/item?id=${story.id}`;
  await runShare({ title: story.title || "Article", url }, url);
}

// Copy the reader article's plain text (title + body) to the clipboard.
async function copyReaderText() {
  const root = document.getElementById("reader-body");
  const titleEl = root.querySelector(".reader-title");
  const contentEl = root.querySelector(".reader-content");
  const parts = [];
  if (titleEl) parts.push(titleEl.innerText.trim());
  if (contentEl) parts.push(contentEl.innerText.trim());
  const text = parts.filter(Boolean).join("\n\n").trim();
  if (!text) {
    toast("Nothing to copy yet.");
    return;
  }
  try {
    await navigator.clipboard.writeText(text);
    toast("Article copied");
  } catch {
    toast("Couldn't copy the article.");
  }
}

function openComments(story) {
  if (!story) return;
  currentStory = story;

  const domain = domainFromUrl(story.url);
  const commentCount = story.descendants ?? 0;
  commentsStoryEl.innerHTML = `
    <h2 class="story-title">${escapeHtml(story.title || "(untitled)")}${
      domain ? ` <span class="domain">(${domain})</span>` : ""
    }</h2>
    <div class="story-meta">
      ${voteButton(story.id, hasVoted(story.id))}
      <span class="points" data-score="${story.score ?? 0}">${story.score ?? 0} pts</span>
      <span>by ${escapeHtml(story.by || "?")}</span>
      <span>${timeAgo(story.time || 0)}</span>
      <span data-comment-count>${commentCount} comments</span>
    </div>
    ${story.text ? `<div class="self-text">${story.text}</div>` : ""}
    ${story.url ? `<button class="open-link" data-open-reader>📖 Read article</button>` : ""}
    ${isLoggedIn() && !isOfflineCtx() ? composerHtml(story.id, false, "Add a comment…") : ""}
  `;
  commentsTreeEl.innerHTML = `<div class="c-loading">Loading comments…</div>`;

  updateDetailBookmark();
  openOverlay(commentsScreen);
  refreshComments();
}

async function renderTopLevelComments(story, requestId, fresh) {
  commentsTreeEl.innerHTML = "";
  const kids = story.kids || [];
  if (!kids.length) {
    commentsTreeEl.innerHTML = `<div class="c-loading">No comments yet.</div>`;
    return;
  }
  const results = await Promise.all(kids.map((id, rank) =>
    renderComment(id, commentsTreeEl, { rank, fresh, requestId })
  ));
  if (requestId === commentsRenderSeq && !commentsTreeEl.querySelector(".comment"))
    commentsTreeEl.innerHTML = `<div class="c-loading">Comments couldn't be loaded. Tap Refresh to try again.</div>`;
  return results.some((loaded) => loaded === false);
}

async function refreshComments() {
  if (!currentStory) return;
  const storyId = currentStory.id;
  const requestId = ++commentsRenderSeq;
  commentsRefreshBtn.disabled = true;
  commentsStatusEl.textContent = "Refreshing…";
  try {
    if (isOfflineCtx()) {
      await renderOfflineCommentTree(currentStory, requestId);
    } else {
      const story = await fetchJson(`${API}/item/${storyId}.json`, { cache: "no-store" });
      if (!story) throw new Error("Story unavailable");
      if (requestId !== commentsRenderSeq || currentStory?.id !== storyId) return;
      currentStory = story;
      state.stories[storyId] = story;
      if (bookmarks[storyId]) {
        bookmarks[storyId] = story;
        saveBookmarks(bookmarks);
      }
      commentsStoryEl.querySelector("[data-comment-count]").textContent =
        `${story.descendants ?? 0} comments`;
      const incomplete = await renderTopLevelComments(story, requestId, true);
      if (requestId === commentsRenderSeq)
        commentsStatusEl.textContent = incomplete ? "Some comments couldn't load. Tap Refresh to retry." : "";
    }
  } catch {
    if (requestId === commentsRenderSeq) {
      if (!commentsTreeEl.querySelector(".comment"))
        commentsTreeEl.innerHTML = `<div class="c-loading">Couldn't refresh comments. Tap Refresh to try again.</div>`;
      commentsStatusEl.textContent = "Refresh failed";
    }
  } finally {
    if (requestId === commentsRenderSeq) commentsRefreshBtn.disabled = false;
  }
}

// Render a story's comment thread from the offline store. Comments download
// last, so a thread may be empty or partial while a download is still running
// (or after an interrupted one). Rather than live-streaming into the open
// thread — which would fight the user's scroll — we render what's saved now
// and offer a manual Refresh that re-pulls newly-arrived replies from IndexedDB.
async function renderOfflineCommentTree(story, requestId) {
  const pending = !!downloadJob || (offlineMeta && offlineMeta.complete === false);
  await renderTopLevelComments(story, requestId, false);
  if (requestId !== commentsRenderSeq) return;
  commentsStatusEl.textContent = pending ? "Some comments may still be downloading." : "";
  if (!commentsTreeEl.querySelector(".comment") && pending)
    commentsTreeEl.innerHTML = `<div class="c-loading">Comments are still downloading. Tap Refresh to check again.</div>`;
}

function closeComments() {
  ++commentsRenderSeq;
  commentsRefreshBtn.disabled = false;
  commentsStatusEl.textContent = "";
  closeOverlay(commentsScreen);
  currentStory = null;
}

async function renderComment(id, container, { rank, fresh = false, requestId = commentsRenderSeq } = {}) {
  // placeholder keeps sibling order stable while fetching in parallel
  const node = document.createElement("div");
  node.className = "comment";
  if (rank !== undefined) node.dataset.rank = rank;
  container.appendChild(node);

  let c;
  try {
    c = await fetchItem(id, fresh);
  } catch {
    node.remove();
    return false;
  }
  if (requestId !== commentsRenderSeq || !node.isConnected) return;
  if (!c || c.dead) {
    node.remove();
    return;
  }

  if (rank !== undefined) node.dataset.time = c.time || 0;
  const deleted = c.deleted || !c.text;
  const kidCount = c.kids ? c.kids.length : 0;
  node.innerHTML = `
    <div class="c-head">
      <span class="author">${escapeHtml(c.by || "[deleted]")}</span>
      <span>${timeAgo(c.time || 0)}</span>
      <span class="collapse-hint">[–]</span>
    </div>
    <div class="c-text">${deleted ? "<em>[deleted]</em>" : c.text}</div>
    <div class="c-actions">
      ${isLoggedIn() && !deleted && !isOfflineCtx() ? voteButton(id, hasVoted(id)) : ""}
      ${isLoggedIn() && !deleted && !isOfflineCtx() ? `<button class="c-reply" data-reply-to="${id}">↳ reply</button>` : ""}
      ${kidCount ? `<button class="c-toggle" data-loaded="0">▶ ${kidCount} repl${kidCount > 1 ? "ies" : "y"}</button>` : ""}
    </div>
    <div class="c-kids"></div>
  `;
  node._kids = c.kids || [];
  if (rank !== undefined) sortCommentGroup(container);
}

// ---- Event wiring ----

// Taps within a story list (event delegation) — shared by the main feed and
// the search results list.
async function onStoryContainerClick(e) {
  const voteBtn = e.target.closest("[data-vote]");
  if (voteBtn) {
    e.stopPropagation();
    const article = voteBtn.closest(".story");
    handleVote(Number(voteBtn.dataset.id), voteBtn, article);
    return;
  }

  const bookmarkBtn = e.target.closest("[data-bookmark]");
  if (bookmarkBtn) {
    e.stopPropagation();
    const article = bookmarkBtn.closest(".story");
    const id = Number(article.dataset.id);
    const story = await fetchStory(id);
    toggleBookmark(story);
    const nowSaved = isBookmarked(id);
    bookmarkBtn.classList.toggle("saved", nowSaved);
    bookmarkBtn.innerHTML = bookmarkIcon(nowSaved);
    // If we're in the Saved feed, drop the row when un-bookmarked
    if (state.feed === "saved" && !nowSaved) {
      article.remove();
      if (Object.keys(bookmarks).length === 0)
        showEmpty("No bookmarks yet. Tap the ★ on a story to save it.");
    }
    return;
  }

  const commentsBtn = e.target.closest("[data-comments]");
  if (commentsBtn) {
    const id = Number(commentsBtn.closest(".story").dataset.id);
    const story = await fetchStory(id);
    openComments(story);
    return;
  }

  const article = e.target.closest(".story");
  if (article) {
    // Tapping a story opens the reader by default (with an "open original" link
    // at the top), or the original page if the user prefers. Text/Ask posts have
    // no linked article, so those go straight to comments. In the offline tab the
    // original isn't reachable, so always use the saved reader view.
    const story = await fetchStory(Number(article.dataset.id));
    if (story && story.url) {
      if (openMode === "original" && !isOfflineCtx()) openUrl(story.url);
      else openReader(story);
    } else openComments(story);
  }
}
listEl.addEventListener("click", onStoryContainerClick);

// Tabs
document.getElementById("tabs").addEventListener("click", (e) => {
  const tab = e.target.closest(".tab");
  if (!tab) return;
  // Tapping the already-active tab jumps back to the top.
  if (tab.classList.contains("active")) {
    window.scrollTo({ top: 0, behavior: "smooth" });
    return;
  }
  cacheCurrentFeed(); // remember where we were before leaving
  document.querySelectorAll(".tab").forEach((t) => t.classList.remove("active"));
  tab.classList.add("active");
  const feed = tab.dataset.feed;
  // The ✈ tab is the offline surface; the body flag hides live-only affordances
  // (upvote, reply, compose) across the list and any overlay opened from it.
  document.body.classList.toggle("is-offline", feed === OFFLINE_FEED);
  if (feed !== OFFLINE_FEED) listEl.classList.remove("offline-list");
  const cached = !DYNAMIC_FEEDS.has(feed) && feedCache[feed];
  if (cached) {
    restoreFeed(feed, cached);
  } else {
    window.scrollTo({ top: 0 });
    loadFeed(feed);
  }
});

loadMoreEl.addEventListener("click", () => {
  // Algolia-backed feeds page through Algolia; everything else uses the
  // Firebase id-list pager.
  if (algoliaCtx && state.feed === algoliaCtx.feed) loadMoreAlgolia();
  else renderMore();
});

// Comments screen taps
document.getElementById("back-btn").addEventListener("click", closeComments);

detailBookmarkBtn.addEventListener("click", () => {
  if (!currentStory) return;
  toggleBookmark(currentStory);
  updateDetailBookmark();
});

document.getElementById("detail-share").addEventListener("click", () => {
  shareDiscussion(currentStory);
});

commentsStoryEl.addEventListener("click", (e) => {
  const voteBtn = e.target.closest("[data-vote]");
  if (voteBtn) {
    handleVote(Number(voteBtn.dataset.id), voteBtn, commentsStoryEl);
    return;
  }
  const sendBtn = e.target.closest("[data-send]");
  if (sendBtn) {
    const composer = sendBtn.closest(".composer");
    submitComposer(composer, (text) => {
      const input = composer.querySelector(".composer-input");
      input.value = "";
      sendBtn.disabled = false;
      sendBtn.textContent = "Add comment";
      const placeholder = commentsTreeEl.querySelector(".c-loading");
      if (placeholder) placeholder.remove();
      const own = makeOwnCommentNode(text);
      own.dataset.rank = -1;
      own.dataset.time = Math.floor(Date.now() / 1000);
      commentsTreeEl.insertBefore(own, commentsTreeEl.firstChild);
      sortVisibleComments();
    });
    return;
  }
  if (e.target.closest("[data-open-reader]")) {
    if (currentStory) openReader(currentStory);
    return;
  }
  const link = e.target.closest("[data-open], a[href]");
  if (link) {
    e.preventDefault();
    openUrl(link.getAttribute("href"));
  }
});

// Delegated: expand/collapse replies + open links inside comment text
commentsTreeEl.addEventListener("click", (e) => {
  // Links inside comment bodies open externally, never navigate the app away
  const link = e.target.closest(".c-text a[href]");
  if (link) {
    e.preventDefault();
    openUrl(link.getAttribute("href"));
    return;
  }

  // Upvote a comment. HN hides comment scores from non-authors, so there's no
  // number to bump — pass a null scope and just let the arrow turn "voted".
  const voteBtn = e.target.closest("[data-vote]");
  if (voteBtn) {
    handleVote(Number(voteBtn.dataset.id), voteBtn, null);
    return;
  }

  // Reply: reveal an inline composer inside this comment's replies
  const replyBtn = e.target.closest("[data-reply-to]");
  if (replyBtn) {
    const comment = replyBtn.closest(".comment");
    const kids = comment.querySelector(".c-kids");
    let composer = kids.querySelector(":scope > .composer");
    if (composer) {
      composer.remove();
    } else {
      kids.insertAdjacentHTML("afterbegin", composerHtml(replyBtn.dataset.replyTo, true, "Write a reply…"));
      composer = kids.querySelector(":scope > .composer");
      composer.querySelector(".composer-input").focus();
    }
    return;
  }

  const cancelBtn = e.target.closest("[data-cancel]");
  if (cancelBtn) {
    cancelBtn.closest(".composer").remove();
    return;
  }

  const sendBtn = e.target.closest("[data-send]");
  if (sendBtn) {
    const composer = sendBtn.closest(".composer");
    const kids = composer.parentElement; // the .c-kids we live in
    submitComposer(composer, (text) => {
      composer.remove();
      const own = makeOwnCommentNode(text);
      own.dataset.rank = -1;
      own.dataset.time = Math.floor(Date.now() / 1000);
      kids.appendChild(own);
      sortCommentGroup(kids);
    });
    return;
  }

  const toggle = e.target.closest(".c-toggle");
  if (toggle) {
    const node = toggle.closest(".comment");
    const kidsEl = node.querySelector(".c-kids");
    const count = node._kids ? node._kids.length : 0;
    if (toggle.dataset.loaded === "0") {
      toggle.dataset.loaded = "1";
      toggle.textContent = "▼ hide replies";
      node._kids.forEach((kid, rank) => renderComment(kid, kidsEl, { rank }));
    } else {
      const hidden = kidsEl.style.display === "none";
      kidsEl.style.display = hidden ? "" : "none";
      toggle.textContent = hidden ? "▼ hide replies" : `▶ ${count} repl${count > 1 ? "ies" : "y"}`;
    }
    return;
  }

  // Tap a comment header to collapse the whole comment
  const head = e.target.closest(".c-head");
  if (head) {
    const node = head.closest(".comment");
    node.classList.toggle("collapsed");
    head.querySelector(".collapse-hint").textContent =
      node.classList.contains("collapsed") ? "[+]" : "[–]";
  }
});

// ---- Account / sign-in screen ----
const authBody = document.getElementById("auth-body");
const authTitle = document.getElementById("auth-title");

function renderAuthScreen() {
  if (isLoggedIn()) {
    authTitle.textContent = "Account";
    authBody.className = "auth-body auth-account";
    authBody.innerHTML = `
      <div class="who">Signed in as <span class="at">${escapeHtml(auth.user)}</span></div>
      <p class="auth-note">You can upvote, reply, and submit while signed in.</p>
      <button class="btn-secondary" id="logout-btn">Sign out</button>
    `;
    document.getElementById("logout-btn").addEventListener("click", async (e) => {
      const btn = e.currentTarget;
      btn.disabled = true;
      btn.textContent = "Signing out…";
      await logout();
      renderAuthScreen();
    });
  } else {
    authTitle.textContent = "Sign in";
    authBody.className = "auth-body";
    authBody.innerHTML = `
      <label for="hn-user">Username</label>
      <input id="hn-user" type="text" autocapitalize="none" autocorrect="off" spellcheck="false" autocomplete="username" />
      <label for="hn-pass">Password</label>
      <input id="hn-pass" type="password" autocomplete="current-password" />
      <div id="auth-error" class="auth-error" hidden></div>
      <button class="btn-primary" id="signin-btn">Sign in</button>
      <p class="auth-note">Signs in to your real Hacker News account at news.ycombinator.com over HTTPS. Only the session cookie is stored on this device — your password is never saved.</p>
    `;
    const userInput = document.getElementById("hn-user");
    const passInput = document.getElementById("hn-pass");
    const errEl = document.getElementById("auth-error");
    const btn = document.getElementById("signin-btn");

    const submit = async () => {
      const username = userInput.value.trim();
      const password = passInput.value;
      if (!username || !password) return;
      errEl.hidden = true;
      btn.disabled = true;
      btn.textContent = "Signing in…";
      try {
        await login(username, password);
        renderAuthScreen();
      } catch (e) {
        errEl.textContent = e.message || "Login failed.";
        errEl.hidden = false;
        btn.disabled = false;
        btn.textContent = "Sign in";
      }
    };
    btn.addEventListener("click", submit);
    passInput.addEventListener("keydown", (e) => {
      if (e.key === "Enter") submit();
    });
  }
}

function openAuthScreen() {
  renderAuthScreen();
  openOverlay(authScreen);
}
function closeAuthScreen() {
  closeOverlay(authScreen);
  // If Settings is still open underneath, reflect the new account state there.
  if (!settingsScreen.hidden) renderSettingsAccount();
}

document.getElementById("auth-back").addEventListener("click", closeAuthScreen);

// ---- New submission screen ----
const submitBtn = document.getElementById("submit-btn");
const subTitle = document.getElementById("sub-title");
const subUrl = document.getElementById("sub-url");
const subText = document.getElementById("sub-text");
const subError = document.getElementById("sub-error");
const subSend = document.getElementById("sub-send");

function openSubmitScreen() {
  if (!isLoggedIn()) {
    openAuthScreen();
    return;
  }
  subTitle.value = "";
  subUrl.value = "";
  subText.value = "";
  subError.hidden = true;
  subSend.disabled = false;
  subSend.textContent = "Submit";
  openOverlay(submitScreen);
}
function closeSubmitScreen() {
  closeOverlay(submitScreen);
}

submitBtn.addEventListener("click", openSubmitScreen);
document.getElementById("submit-back").addEventListener("click", closeSubmitScreen);

subSend.addEventListener("click", async () => {
  const title = subTitle.value.trim();
  const url = subUrl.value.trim();
  const text = subText.value.trim();
  if (!title) {
    subError.textContent = "A title is required.";
    subError.hidden = false;
    return;
  }
  if (!url && !text) {
    subError.textContent = "Add a URL or some text.";
    subError.hidden = false;
    return;
  }
  subError.hidden = true;
  subSend.disabled = true;
  subSend.textContent = "Submitting…";
  try {
    await submitStory({ title, url, text });
    closeSubmitScreen();
    toast("Submitted to Hacker News.");
    // Jump to New so the fresh post is visible.
    document.querySelectorAll(".tab").forEach((t) =>
      t.classList.toggle("active", t.dataset.feed === "newstories")
    );
    loadFeed("newstories");
  } catch (e) {
    subError.textContent = e.message || "Submission failed.";
    subError.hidden = false;
    subSend.disabled = false;
    subSend.textContent = "Submit";
  }
});

// ---- Pull to refresh ----
(function setupPullToRefresh() {
  const THRESHOLD = 66;   // px pulled (post-resistance) to trigger
  const MAX = 96;         // clamp
  const RESIST = 0.5;     // drag resistance
  const ptr = document.createElement("div");
  ptr.id = "ptr";
  ptr.innerHTML = '<div class="ptr-spinner"></div>';
  document.body.appendChild(ptr);
  const spinner = ptr.firstChild;

  let startY = 0, pulling = false, dist = 0;

  const onList = () =>
    commentsScreen.hidden && authScreen.hidden && submitScreen.hidden &&
    settingsScreen.hidden && searchScreen.hidden && readerScreen.hidden;
  const canPull = () =>
    onList() && !ptr.classList.contains("refreshing") && window.scrollY <= 0;
  const headerBottom = () => mainHeader.getBoundingClientRect().bottom;

  function place() {
    ptr.style.top = headerBottom() + Math.min(dist, MAX) - 30 + "px";
    ptr.style.opacity = Math.min(1, dist / THRESHOLD).toFixed(2);
    spinner.style.transform = `rotate(${dist * 3}deg)`;
    listEl.style.transform = `translateY(${Math.min(dist, MAX)}px)`;
  }

  function reset() {
    listEl.style.transition = "transform .22s ease";
    listEl.style.transform = "";
    ptr.style.opacity = "0";
    setTimeout(() => { listEl.style.transition = ""; }, 240);
  }

  function trigger() {
    ptr.classList.add("refreshing");
    ptr.style.top = headerBottom() + 14 + "px";
    ptr.style.opacity = "1";
    listEl.style.transition = "transform .22s ease";
    listEl.style.transform = "translateY(46px)";
    const finish = () => { ptr.classList.remove("refreshing"); reset(); };
    const p = state.feed === "saved"
      ? Promise.resolve(renderSaved())
      : loadFeed(state.feed, true);
    Promise.resolve(p).finally(() => setTimeout(finish, 350));
  }

  window.addEventListener("touchstart", (e) => {
    if (!canPull()) { pulling = false; return; }
    startY = e.touches[0].clientY;
    pulling = true;
    dist = 0;
  }, { passive: true });

  window.addEventListener("touchmove", (e) => {
    if (!pulling) return;
    const dy = e.touches[0].clientY - startY;
    if (dy <= 0 || window.scrollY > 0) { pulling = false; reset(); return; }
    dist = dy * RESIST;
    place();
    e.preventDefault(); // take over from native rubber-band
  }, { passive: false });

  const end = () => {
    if (!pulling) return;
    pulling = false;
    if (dist >= THRESHOLD) trigger(); else reset();
  };
  window.addEventListener("touchend", end);
  window.addEventListener("touchcancel", end);
})();

// ---- Settings screen ----
const settingsBtn = document.getElementById("settings-btn");
const settingsAccountEl = document.getElementById("settings-account");

function renderSettingsAccount() {
  if (isLoggedIn()) {
    settingsAccountEl.innerHTML = `
      <div class="who-row">Signed in as <span class="at">${escapeHtml(auth.user)}</span></div>
      <button class="btn-secondary" id="settings-logout">Sign out</button>`;
    document.getElementById("settings-logout").addEventListener("click", async (e) => {
      const btn = e.currentTarget;
      btn.disabled = true;
      btn.textContent = "Signing out…";
      await logout();
      renderSettingsAccount();
    });
  } else {
    settingsAccountEl.innerHTML = `
      <button class="btn-primary" id="settings-signin">Sign in to Hacker News</button>
      <p class="auth-note">Sign in to upvote, reply, and submit. Only the session cookie is stored on this device — your password is never saved.</p>`;
    document.getElementById("settings-signin").addEventListener("click", openAuthScreen);
  }
}

function renderThemeSeg() {
  const cur = getTheme();
  document.querySelectorAll("#theme-seg [data-theme-choice]").forEach((b) => {
    b.classList.toggle("active", b.dataset.themeChoice === cur);
  });
}

function renderFeedToggles() {
  OPTIONAL_FEEDS.forEach(({ feed }) => {
    const cb = document.querySelector(`[data-feed-toggle="${feed}"]`);
    if (cb) cb.checked = !!feedPrefs[feed];
  });
}

function renderOpenModeSeg() {
  document.querySelectorAll("#openmode-seg [data-openmode-choice]").forEach((b) => {
    b.classList.toggle("active", b.dataset.openmodeChoice === openMode);
  });
}

// Show/hide the optional feed tabs; fall back to Top if the active feed is hidden.
function applyFeedVisibility() {
  OPTIONAL_FEEDS.forEach(({ feed }) => {
    const tab = document.querySelector(`.tab[data-feed="${feed}"]`);
    if (tab) tab.hidden = !feedPrefs[feed];
  });
  if (feedPrefs[state.feed] === false) {
    document.querySelectorAll(".tab").forEach((t) =>
      t.classList.toggle("active", t.dataset.feed === "topstories")
    );
    window.scrollTo({ top: 0 });
    loadFeed("topstories");
  }
}

function openSettings() {
  renderSettingsAccount();
  renderThemeSeg();
  renderOpenModeSeg();
  renderFeedToggles();
  openOverlay(settingsScreen);
}

settingsBtn.addEventListener("click", openSettings);
document.getElementById("settings-back").addEventListener("click", () => closeOverlay(settingsScreen));

document.getElementById("theme-seg").addEventListener("click", (e) => {
  const b = e.target.closest("[data-theme-choice]");
  if (!b) return;
  setTheme(b.dataset.themeChoice);
  renderThemeSeg();
});

document.getElementById("openmode-seg").addEventListener("click", (e) => {
  const b = e.target.closest("[data-openmode-choice]");
  if (!b) return;
  openMode = b.dataset.openmodeChoice === "original" ? "original" : "reader";
  saveOpenMode();
  renderOpenModeSeg();
});

document.querySelector(".settings-feeds").addEventListener("change", (e) => {
  const cb = e.target.closest("[data-feed-toggle]");
  if (!cb) return;
  feedPrefs[cb.dataset.feedToggle] = cb.checked;
  saveFeedPrefs();
  applyFeedVisibility();
});

// ---- Search screen (HN Algolia API) ----
const SEARCH_API = "https://hn.algolia.com/api/v1/search";
const searchBtn = document.getElementById("search-btn");
const searchInput = document.getElementById("search-input");
const searchResults = document.getElementById("search-results");
const searchStatus = document.getElementById("search-status");
let searchTimer, searchSeq = 0;

function setSearchStatus(msg) {
  searchStatus.textContent = msg || "";
  searchStatus.hidden = !msg;
}

// Map an Algolia story hit onto the shape renderStory expects.
function hitToStory(h) {
  return {
    id: Number(h.objectID),
    title: h.title || h.story_title || "(untitled)",
    url: h.url || h.story_url || "",
    score: h.points ?? 0,
    by: h.author || "?",
    time: h.created_at_i || 0,
    descendants: h.num_comments ?? 0,
  };
}

async function runSearch(q) {
  const query = q.trim();
  const seq = ++searchSeq;
  if (!query) {
    searchResults.innerHTML = "";
    setSearchStatus("Search past Hacker News stories.");
    return;
  }
  setSearchStatus("Searching…");
  searchResults.innerHTML = "";
  try {
    const data = await fetchJson(
      `${SEARCH_API}?query=${encodeURIComponent(query)}&tags=story&hitsPerPage=30`
    );
    if (seq !== searchSeq) return; // a newer search superseded this one
    const hits = (data.hits || []).filter((h) => h.title || h.story_title);
    if (!hits.length) {
      setSearchStatus(`No results for “${query}”.`);
      return;
    }
    setSearchStatus("");
    // Note: don't cache these into state.stories — they lack `kids`, so opening
    // comments must still fetch the full item from Firebase.
    searchResults.innerHTML = hits.map((h, i) => renderStory(hitToStory(h), i + 1)).join("");
  } catch (e) {
    if (seq !== searchSeq) return;
    setSearchStatus("Search failed. Check your connection and try again.");
  }
}

function openSearch() {
  openOverlay(searchScreen);
  if (!searchResults.children.length && !searchInput.value)
    setSearchStatus("Search past Hacker News stories.");
  setTimeout(() => searchInput.focus(), 60);
}
function closeSearch() {
  searchInput.blur();
  closeOverlay(searchScreen);
}

searchResults.addEventListener("click", onStoryContainerClick);
searchInput.addEventListener("input", () => {
  clearTimeout(searchTimer);
  searchTimer = setTimeout(() => runSearch(searchInput.value), 350);
});
searchInput.addEventListener("keydown", (e) => {
  if (e.key === "Enter") {
    clearTimeout(searchTimer);
    runSearch(searchInput.value);
    searchInput.blur();
  }
});
searchBtn.addEventListener("click", openSearch);
document.getElementById("search-back").addEventListener("click", closeSearch);

// ==========================================================================
// Offline / ✈ Airplane tab
// Download a snapshot (stories + full comment trees + reader-mode articles with
// images) into IndexedDB, then read it back with no connection. The ✈ tab is
// the offline surface: while it's active, item reads are served from the
// snapshot (see fetchItem / fetchStory) so everything works with the radio off.
// ==========================================================================
const MAX_IMAGES_PER_ARTICLE = 12;
const MAX_IMAGE_BYTES = 1.5 * 1024 * 1024; // skip images larger than this
const FEED_LABELS = {
  topstories: "Top", newstories: "New", beststories: "Best",
  askstories: "Ask", showstories: "Show",
};
// The last real story feed viewed — the default source for a download when the
// user triggers it from the ✈ tab itself (whose own "feed" is the snapshot).
let lastRealFeed = "topstories";
let offlineMeta = null;
let currentReaderUrl = null;
let currentReaderStory = null;
const readerObjectUrls = [];
// Session cache of live-extracted articles (id -> {title, byline, html} | {failed})
// so re-opening a reader is instant. Kept in memory only — the offline snapshot
// store is managed separately by the download flow.
const liveArticleCache = new Map();
// Increments each time a reader opens; a slow live fetch checks this before
// painting so a stale response can't overwrite a reader the user has moved on from.
let readerToken = 0;

// ---- IndexedDB wrapper ----
let _dbPromise;
function openDB() {
  if (_dbPromise) return _dbPromise;
  _dbPromise = new Promise((resolve, reject) => {
    const req = indexedDB.open("hn_offline", 1);
    req.onupgradeneeded = () => {
      const db = req.result;
      if (!db.objectStoreNames.contains("items")) db.createObjectStore("items", { keyPath: "id" });
      if (!db.objectStoreNames.contains("articles")) db.createObjectStore("articles", { keyPath: "id" });
      if (!db.objectStoreNames.contains("assets")) db.createObjectStore("assets", { keyPath: "url" });
      if (!db.objectStoreNames.contains("meta")) db.createObjectStore("meta", { keyPath: "key" });
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
  return _dbPromise;
}
function idbReq(req) {
  return new Promise((res, rej) => {
    req.onsuccess = () => res(req.result);
    req.onerror = () => rej(req.error);
  });
}
async function idbGet(store, key) {
  const db = await openDB();
  return idbReq(db.transaction(store, "readonly").objectStore(store).get(key));
}
async function idbPut(store, value) {
  const db = await openDB();
  const tx = db.transaction(store, "readwrite");
  tx.objectStore(store).put(value);
  return new Promise((res, rej) => {
    tx.oncomplete = () => res();
    tx.onerror = () => rej(tx.error);
  });
}
async function idbClearAll() {
  const db = await openDB();
  const names = ["items", "articles", "assets", "meta"];
  const tx = db.transaction(names, "readwrite");
  names.forEach((n) => tx.objectStore(n).clear());
  return new Promise((res, rej) => {
    tx.oncomplete = () => res();
    tx.onerror = () => rej(tx.error);
  });
}
async function offlineGetItem(id) {
  try {
    return (await idbGet("items", Number(id))) || null;
  } catch {
    return null;
  }
}

// ---- Formatting helpers ----
function formatBytes(n) {
  if (!n) return "0 KB";
  if (n < 1024 * 1024) return `${Math.max(1, Math.round(n / 1024))} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}
function formatWhen(d) {
  return d.toLocaleString([], { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
}
function currentDownloadFeed() {
  const feed = lastRealFeed in FEED_LABELS ? lastRealFeed : "topstories";
  return { feed, label: FEED_LABELS[feed] };
}

// ---- ✈ tab rendering ----
async function renderOffline() {
  loadMoreEl.hidden = true;
  listEl.classList.add("offline-list");
  offlineMeta = await idbGet("meta", "snapshot").catch(() => null);
  if (state.feed !== OFFLINE_FEED) return; // switched away while awaiting
  const downloading = !!downloadJob;
  if (!offlineMeta) {
    // A download that hasn't committed its first story yet — keep the
    // full-screen progress view; otherwise the empty-state setup panel.
    if (downloading) renderDownloadProgress();
    else renderOfflinePanel();
    return;
  }
  const stories = await Promise.all(offlineMeta.order.map((id) => offlineGetItem(id)));
  if (state.feed !== OFFLINE_FEED) return;
  listEl.innerHTML =
    (downloading ? offlineLiveBanner(downloadProg) : offlineStatusStrip(offlineMeta)) +
    stories.filter(Boolean).map((s, i) => renderStory(s, i + 1)).join("");
  if (downloading) wireLiveBanner();
  else wireOfflineStrip();
}

// Banner shown at the top of the readable list while a download is in flight:
// live counts (updated in place by updateDownloadProgress) plus Cancel. It
// deliberately hides Update/Delete — running those against a store that's being
// written would race — and replaces the misleading "interrupted" warning.
function offlineLiveBanner(prog) {
  return `
    <div class="offline-strip downloading">
      <div class="offline-strip-info">
        <div class="offline-strip-title"><strong>⬇ Downloading…</strong> — you can read what's saved so far</div>
        <div class="offline-strip-sub" id="dl-live-text">${liveStatsText(prog)}</div>
      </div>
      <div class="offline-strip-actions">
        <button class="btn-secondary sm danger" id="dl-live-cancel">Cancel</button>
      </div>
    </div>`;
}

function wireLiveBanner() {
  const c = document.getElementById("dl-live-cancel");
  if (c) c.addEventListener("click", () => {
    if (downloadJob) downloadJob.aborted = true;
    c.disabled = true;
    c.textContent = "Cancelling…";
  });
}

function offlineStatusStrip(meta) {
  const incomplete = meta.complete === false;
  const articles = meta.articlesTotal
    ? `${meta.articles}/${meta.articlesTotal} articles`
    : `${meta.articles} articles`;
  return `
    <div class="offline-strip${incomplete ? " incomplete" : ""}">
      <div class="offline-strip-info">
        <div class="offline-strip-title"><strong>${meta.count} stories</strong> · ${formatBytes(meta.bytes)}${incomplete ? ' · <span class="offline-badge">partial</span>' : ""}</div>
        <div class="offline-strip-sub">${meta.comments.toLocaleString()} comments · ${articles} · saved ${formatWhen(new Date(meta.ts))}</div>
        ${incomplete ? `<div class="offline-strip-warn">Download was interrupted — saved stories and articles work offline; some comment threads may be missing. Tap Update to re-download and finish.</div>` : ""}
      </div>
      <div class="offline-strip-actions">
        <button class="btn-secondary sm" id="offline-update">Update</button>
        <button class="btn-secondary sm danger" id="offline-delete">Delete</button>
      </div>
    </div>`;
}

function wireOfflineStrip() {
  const upd = document.getElementById("offline-update");
  const del = document.getElementById("offline-delete");
  if (upd) upd.addEventListener("click", () => renderOfflinePanel(offlineMeta ? offlineMeta.count : 50));
  if (del) del.addEventListener("click", async () => {
    del.disabled = true;
    del.textContent = "Deleting…";
    await idbClearAll().catch(() => {});
    offlineMeta = null;
    if (state.feed === OFFLINE_FEED) renderOffline();
    toast("Offline snapshot deleted.");
  });
}

function renderOfflinePanel(prefillCount) {
  const feed = currentDownloadFeed();
  const count = prefillCount || 50;
  listEl.innerHTML = `
    <div class="offline-panel">
      <div class="offline-hero">✈️</div>
      <h2 class="offline-h2">Read offline on the plane</h2>
      <p class="offline-sub">Download stories, their full comment threads, and article text with images — then read it all with no connection.</p>
      <div class="offline-field">
        <div class="offline-flabel">How many stories</div>
        <div class="seg" id="offline-count">
          ${[20, 50, 100, 200].map((n) => `<button data-count="${n}" class="${n === count ? "active" : ""}">${n}</button>`).join("")}
        </div>
      </div>
      <label class="settings-row offline-bm-row">
        <span>Include my bookmarks</span>
        <span class="switch"><input type="checkbox" id="offline-bm" checked /><span class="track"></span></span>
      </label>
      <p class="offline-src">From <strong>${escapeHtml(feed.label)}</strong> · large downloads can take a few minutes — do it on wi-fi before you fly.</p>
      <button class="btn-primary" id="offline-start">Download for offline</button>
    </div>`;

  let selected = count;
  document.getElementById("offline-count").addEventListener("click", (e) => {
    const b = e.target.closest("[data-count]");
    if (!b) return;
    selected = Number(b.dataset.count);
    document.querySelectorAll("#offline-count [data-count]").forEach((x) =>
      x.classList.toggle("active", x === b)
    );
  });
  document.getElementById("offline-start").addEventListener("click", () => {
    const includeBookmarks = document.getElementById("offline-bm").checked;
    startDownload(selected, includeBookmarks);
  });
}

// ---- Download progress UI ----
let downloadJob = null;
let downloadProg = null; // live progress snapshot for the in-list banner

// One-line summary of live download progress, shown in the banner over the
// readable list once we've flipped away from the full-screen progress view.
// "X / Y comments" — the estimate (sum of descendants) is approximate and the
// live crawl can exceed it, so never show a denominator below the live count.
function commentCountText(prog) {
  const n = prog.comments.toLocaleString();
  if (!prog.commentsTotal) return `${n} comments`;
  const total = Math.max(prog.commentsTotal, prog.comments).toLocaleString();
  return `${n} / ${total} comments`;
}

function liveStatsText(prog) {
  if (!prog) return "Starting…";
  const parts = [`${prog.stories} stories`];
  if (prog.articlesTotal) parts.push(`${prog.articles}/${prog.articlesTotal} articles`);
  parts.push(commentCountText(prog));
  return `${prog.phase} · ${parts.join(" · ")}`;
}

function renderDownloadProgress() {
  listEl.innerHTML = `
    <div class="offline-panel">
      <div class="offline-hero">⬇️</div>
      <h2 class="offline-h2">Downloading…</h2>
      <div class="dl-phase" id="dl-phase">Preparing…</div>
      <div class="dl-bar"><div class="dl-bar-fill" id="dl-fill" style="width:0%"></div></div>
      <div class="dl-stats" id="dl-stats"></div>
      <button class="btn-secondary" id="dl-cancel">Cancel</button>
    </div>`;
  document.getElementById("dl-cancel").addEventListener("click", () => {
    if (downloadJob) downloadJob.aborted = true;
    const c = document.getElementById("dl-cancel");
    if (c) { c.disabled = true; c.textContent = "Cancelling…"; }
  });
}

function updateDownloadProgress(prog) {
  if (state.feed !== OFFLINE_FEED) return;
  // Full-screen progress view (shown during the initial stories phase).
  const phaseEl = document.getElementById("dl-phase");
  if (phaseEl) {
    const fillEl = document.getElementById("dl-fill");
    const statsEl = document.getElementById("dl-stats");
    phaseEl.textContent = prog.phase;
    const pct = prog.total ? Math.min(100, Math.round((prog.done / prog.total) * 100)) : 0;
    fillEl.style.width = pct + "%";
    statsEl.innerHTML = `
      <span>${prog.stories}/${prog.storiesTotal} stories</span>
      <span>${commentCountText(prog)}</span>
      <span>${prog.articles}/${prog.articlesTotal} articles</span>
      <span>${prog.images} images · ${formatBytes(prog.bytes)}</span>`;
  }
  // Live banner over the readable list (shown once we've flipped to it). A
  // single textContent write per checkpoint — the list itself is never rebuilt.
  const liveEl = document.getElementById("dl-live-text");
  if (liveEl) liveEl.textContent = liveStatsText(prog);
}

// ---- Concurrency helpers ----
async function runPool(items, worker, concurrency) {
  let i = 0;
  const n = Math.min(concurrency, items.length);
  const runners = Array.from({ length: n }, async () => {
    while (i < items.length) {
      const idx = i++;
      await worker(items[idx], idx);
    }
  });
  await Promise.all(runners);
}

// Crawl HN items breadth-first with bounded concurrency. Seeds are story ids;
// onItem returns an item's kid ids, which get enqueued — so one crawl walks
// every story AND its entire comment subtree.
async function crawlItems(seedIds, { concurrency, onItem, shouldStop }) {
  const queue = seedIds.slice();
  let active = 0;
  return new Promise((resolve) => {
    const pump = () => {
      if (shouldStop()) {
        if (active === 0) resolve();
        return;
      }
      while (active < concurrency && queue.length) {
        const id = queue.shift();
        active++;
        fetchJson(`${API}/item/${id}.json`)
          .then(async (item) => {
            if (item && !shouldStop()) {
              const kids = await onItem(item);
              if (kids) for (const k of kids) queue.push(k);
            }
          })
          .catch(() => {})
          .finally(() => {
            active--;
            if (queue.length === 0 && active === 0) resolve();
            else pump();
          });
      }
      if (queue.length === 0 && active === 0) resolve();
    };
    pump();
  });
}

// ---- The download job ----
async function startDownload(count, includeBookmarks) {
  const feed = currentDownloadFeed();
  const job = { aborted: false };
  downloadJob = job;
  renderDownloadProgress();

  const prog = {
    phase: "Preparing…", done: 0, total: 0,
    stories: 0, storiesTotal: 0, comments: 0, commentsTotal: 0,
    articles: 0, articlesTotal: 0, images: 0, bytes: 0,
  };
  downloadProg = prog; // exposed so the live banner can render on tab re-entry
  const update = () => updateDownloadProgress(prog);
  const stop = () => job.aborted;

  try {
    // 1. Resolve the set of story ids: top N of the feed ∪ bookmarks.
    let ids = [];
    try { ids = await fetchJson(`${API}/${feed.feed}.json`); } catch {}
    ids = (ids || []).slice(0, count);
    const seen = new Set(ids);
    const bmIds = includeBookmarks
      ? Object.keys(bookmarks).map(Number).filter((id) => !seen.has(id))
      : [];
    const order = ids.concat(bmIds);
    if (!order.length) {
      toast("Nothing to download — check your connection.");
      renderOfflinePanel(count);
      return;
    }
    prog.storiesTotal = order.length;
    prog.total = order.length;

    // Fresh snapshot each time (one snapshot at a time).
    await idbClearAll();

    const storedStories = new Set();
    const stories = [];          // the story item objects (for kids + descendants)
    const articleStories = [];

    // Write the offline snapshot meta from whatever's been stored so far.
    // Called at checkpoints throughout the download so an interrupted or
    // cancelled run still leaves a usable (partial) copy — the feed list,
    // comment threads, and any articles saved before the interruption all
    // keep working — instead of the whole thing being discarded. `complete`
    // marks whether the whole job finished.
    const commitSnapshot = async (complete) => {
      const finalOrder = order.filter((id) => storedStories.has(id));
      if (!finalOrder.length) return;
      offlineMeta = {
        key: "snapshot",
        feed: feed.feed, feedLabel: feed.label,
        order: finalOrder,
        count: finalOrder.length,
        comments: prog.comments,
        articles: prog.articles,
        articlesTotal: prog.articlesTotal,
        images: prog.images,
        bytes: prog.bytes,
        complete: !!complete,
        ts: Date.now(),
      };
      await idbPut("meta", offlineMeta).catch(() => {});
    };

    // 2. Fetch the story items themselves — fast (just N items, no comment
    //    crawl yet). This gives us each story's `kids` and `url` up front.
    prog.phase = "Fetching stories…";
    prog.done = 0;
    prog.total = order.length;
    update();
    await runPool(order, async (id) => {
      if (job.aborted) return;
      const item = await fetchJson(`${API}/item/${id}.json`).catch(() => null);
      if (!item) return;
      await idbPut("items", item);
      prog.bytes += JSON.stringify(item).length;
      storedStories.add(item.id);
      stories.push(item);
      prog.stories++;
      prog.done = prog.stories;
      if (item.url) articleStories.push(item);
      // Checkpoint after each story so a hard kill mid-phase is recoverable.
      await commitSnapshot(false);
      update();
    }, 12);
    if (job.aborted) {
      await commitSnapshot(false);
      finishDownload(job, count, storedStories.size > 0);
      return;
    }

    // Stories are all in — flip from the full-screen progress view to the live
    // list so the user can start reading while articles + comments stream in.
    // From here we only tick the banner text; the list DOM is never rebuilt
    // (that's what keeps scrolling smooth).
    if (state.feed === OFFLINE_FEED) await renderOffline();

    // 3. Fetch + extract each article (reader text + images) — the reading
    //    content, saved before comments so an interruption keeps it.
    prog.phase = "Saving articles…";
    prog.articlesTotal = articleStories.length;
    prog.done = 0;
    prog.total = articleStories.length || 1;
    update();
    await commitSnapshot(false); // record articlesTotal now that it's known
    await runPool(articleStories, async (story) => {
      if (job.aborted) return;
      const art = await buildArticle(story, prog, update, job);
      await idbPut("articles", art).catch(() => {});
      prog.articles++;
      prog.done = prog.articles;
      await commitSnapshot(false); // checkpoint each saved article
      update();
    }, 4);
    if (job.aborted) {
      await commitSnapshot(false);
      finishDownload(job, count, true);
      return;
    }

    // 4. Comments LAST — the slowest phase (thousands of items). Crawl each
    //    story's whole reply tree, seeded from the kids gathered in step 2.
    //    Because this runs last, an interruption here still leaves every
    //    story and article usable offline; only some threads are missing.
    prog.phase = "Fetching comments…";
    const commentSeeds = [];
    for (const s of stories) if (s.kids) commentSeeds.push(...s.kids);
    prog.commentsTotal = stories.reduce((n, s) => n + (s.descendants || 0), 0);
    prog.done = 0;
    prog.total = prog.commentsTotal || 1;
    update();
    let lastCommitAt = 0;
    await crawlItems(commentSeeds, {
      concurrency: 12,
      shouldStop: stop,
      onItem: async (item) => {
        await idbPut("items", item);
        prog.bytes += JSON.stringify(item).length;
        prog.comments++;
        prog.done = prog.comments;
        // Throttle snapshot writes across the (large) comment crawl.
        if (prog.comments - lastCommitAt >= 100) {
          lastCommitAt = prog.comments;
          await commitSnapshot(false);
        }
        update();
        return item.kids;
      },
    });
    if (job.aborted) {
      await commitSnapshot(false);
      finishDownload(job, count, true);
      return;
    }

    // 5. Commit the final, complete snapshot.
    await commitSnapshot(true);
    finishDownload(job, count, true);
  } catch (e) {
    toast("Download failed. Please try again.");
    if (state.feed === OFFLINE_FEED) renderOfflinePanel(count);
  }
}

function finishDownload(job, count, hasData) {
  downloadJob = null;
  downloadProg = null;
  if (state.feed !== OFFLINE_FEED) return;
  if (hasData) {
    // Completed, or interrupted with a partial snapshot already committed —
    // either way, show what we have.
    toast(job.aborted ? "Saved what was downloaded so far." : "Saved for offline.");
    renderOffline();
  } else {
    // Cancelled before any story was stored — nothing worth keeping.
    idbClearAll().catch(() => {});
    offlineMeta = null;
    renderOfflinePanel(count);
  }
}

// ---- Article extraction ----
function extractArticle(html, url) {
  const doc = new DOMParser().parseFromString(html, "text/html");
  // A <base> lets Readability absolutise the article's relative links + images.
  const base = doc.createElement("base");
  base.href = url;
  (doc.head || doc.documentElement).prepend(base);
  try {
    return new Readability(doc, { charThreshold: 200 }).parse();
  } catch {
    return null;
  }
}

async function buildArticle(story, prog, update, job) {
  const rec = {
    id: story.id, title: story.title || "", url: story.url,
    byline: "", excerpt: "", html: "", failed: false,
  };
  try {
    const res = await fetch(story.url, { headers: { Accept: "text/html" } });
    const html = await res.text();
    const parsed = extractArticle(html, story.url);
    if (!parsed || !parsed.content) { rec.failed = true; return rec; }
    rec.title = parsed.title || rec.title;
    rec.byline = parsed.byline || "";
    rec.excerpt = parsed.excerpt || "";
    rec.html = await processArticleHtml(parsed.content, prog, update, job);
    return rec;
  } catch {
    rec.failed = true;
    return rec;
  }
}

// Sanitise the extracted HTML and download its images into the assets store,
// swapping each <img src> for a data-asset reference resolved at read time.
// Pick the best real image URL. Lazy-loading markup often puts a blank/low-res
// placeholder in src and the actual image in data-src or the srcset — prefer the
// real one so we don't cache and render an empty placeholder box offline.
// Lazy-loading sites (e.g. BBC) ship a no-script "grey-placeholder.png" <img>
// alongside the real one. It's a valid PNG on an https URL, so it would be
// cached and rendered as an empty grey box offline. Detect and drop these by
// URL, class, or aria-label so only the real photo survives.
function isJunkImageUrl(url) {
  return /placeholder|\bspacer\b|blank\.(gif|png)|1x1\.|transparent\.(gif|png|webp)/i.test(
    url || ""
  );
}

function isPlaceholderImg(img, src) {
  if (isJunkImageUrl(src)) return true;
  const cls = (img.getAttribute("class") || "").toLowerCase();
  const aria = (img.getAttribute("aria-label") || "").toLowerCase();
  return (
    /hide-when-no-script|no-?script|placeholder/.test(cls) ||
    /image unavailable|placeholder/.test(aria)
  );
}

function pickImageSrc(img) {
  const direct = [
    img.getAttribute("data-src"),
    img.getAttribute("data-original"),
    img.getAttribute("data-lazy-src"),
    img.getAttribute("src"),
  ].find((s) => s && /^https?:\/\//i.test(s.trim()));
  if (direct) return direct.trim();
  const ss = img.getAttribute("srcset") || img.getAttribute("data-srcset") || "";
  const urls = ss
    .split(",")
    .map((p) => p.trim().split(/\s+/)[0])
    .filter((u) => /^https?:\/\//i.test(u));
  return urls.length ? urls[urls.length - 1] : "";
}

async function processArticleHtml(contentHtml, prog, update, job) {
  const wrap = new DOMParser().parseFromString(contentHtml, "text/html");
  wrap.querySelectorAll(
    "script,iframe,object,embed,link,meta,form,input,button,style,noscript,svg"
  ).forEach((el) => el.remove());
  wrap.querySelectorAll("*").forEach((el) => {
    [...el.attributes].forEach((a) => {
      // Drop event handlers, javascript: links, and inline styles. Inline styles
      // often encode remote background images or fixed-ratio placeholder boxes
      // that render as empty rectangles offline — our own reader CSS handles layout.
      if (
        /^on/i.test(a.name) ||
        a.name === "style" ||
        (a.name === "href" && /^javascript:/i.test(a.value))
      )
        el.removeAttribute(a.name);
    });
  });

  const imgs = Array.from(wrap.querySelectorAll("img"));
  let kept = 0;
  for (const img of imgs) {
    if (job.aborted) break;
    const src = pickImageSrc(img);
    img.removeAttribute("srcset");
    img.removeAttribute("loading");
    if (
      !/^https?:\/\//i.test(src) ||
      kept >= MAX_IMAGES_PER_ARTICLE ||
      isPlaceholderImg(img, src)
    ) {
      img.remove();
      continue;
    }
    try {
      const blob = await fetchImageBlob(src);
      if (!blob) { img.remove(); continue; }
      await idbPut("assets", { url: src, blob });
      img.removeAttribute("src");
      img.setAttribute("data-asset", src);
      kept++;
      prog.images++;
      prog.bytes += blob.size;
      update();
    } catch {
      img.remove();
    }
  }
  return wrap.body.innerHTML;
}

async function fetchImageBlob(src) {
  const res = await fetch(src);
  if (!res.ok) return null;
  const type = res.headers.get("content-type") || "";
  if (type && !/^image\//i.test(type)) return null;
  const blob = await res.blob();
  if (!blob || blob.size === 0 || blob.size > MAX_IMAGE_BYTES) return null;
  return blob;
}

// ---- Reader screen ----
function revokeReaderUrls() {
  while (readerObjectUrls.length) URL.revokeObjectURL(readerObjectUrls.pop());
}

// A prominent, tappable "open the original page" affordance pinned to the top
// of the reader. The reader-body click handler routes any a[href] to openUrl.
function readerSourceBar(url) {
  if (!url) return "";
  return `
    <a class="reader-source" href="${url}">
      <span class="reader-source-label">${escapeHtml(domainFromUrl(url) || "Open original")}</span>
      <span class="reader-source-open">Open original ↗</span>
    </a>`;
}

// Sanitise live-fetched article HTML for on-screen display. Unlike the offline
// path we keep image src pointing at the network (no blob caching) and don't
// rewrite links — the reader-body handler opens them externally on tap.
function sanitizeLiveArticleHtml(contentHtml) {
  const doc = new DOMParser().parseFromString(contentHtml, "text/html");
  doc.querySelectorAll(
    "script,iframe,object,embed,link,meta,form,input,button,style,noscript,svg"
  ).forEach((el) => el.remove());
  doc.querySelectorAll("*").forEach((el) => {
    [...el.attributes].forEach((a) => {
      if (
        /^on/i.test(a.name) ||
        a.name === "style" ||
        (a.name === "href" && /^javascript:/i.test(a.value))
      )
        el.removeAttribute(a.name);
    });
  });
  doc.querySelectorAll("img").forEach((img) => {
    const src = pickImageSrc(img);
    img.removeAttribute("srcset");
    img.removeAttribute("data-srcset");
    if (!src || isPlaceholderImg(img, src)) { img.remove(); return; }
    img.setAttribute("src", src);
    img.removeAttribute("width");
    img.removeAttribute("height");
    img.setAttribute("loading", "lazy");
  });
  return doc.body.innerHTML;
}

// Fetch + extract an article live (online reader). Cached per session.
async function fetchLiveArticle(story) {
  if (liveArticleCache.has(story.id)) return liveArticleCache.get(story.id);
  let rec;
  try {
    const res = await fetch(story.url, { headers: { Accept: "text/html" } });
    const html = await res.text();
    const parsed = extractArticle(html, story.url);
    if (!parsed || !parsed.content) rec = { failed: true };
    else rec = {
      title: parsed.title || story.title || "",
      byline: parsed.byline || "",
      html: sanitizeLiveArticleHtml(parsed.content),
    };
  } catch {
    rec = { failed: true };
  }
  liveArticleCache.set(story.id, rec);
  return rec;
}

async function openReader(story) {
  if (!story) return;
  const token = ++readerToken;
  const body = document.getElementById("reader-body");
  currentReaderStory = story;
  currentReaderUrl = story.url || `${HN}/item?id=${story.id}`;
  revokeReaderUrls();
  body.scrollTop = 0;
  body.innerHTML = `<div class="c-loading">Loading…</div>`;
  openOverlay(readerScreen);

  let art = await idbGet("articles", Number(story.id)).catch(() => null);
  const fromStore = !!(art && !art.failed && art.html);

  // Not in the offline snapshot — fetch and extract it live (unless we're in the
  // offline tab, where the radio is assumed off and we can't reach the network).
  if (!fromStore && story.url && !isOfflineCtx()) {
    const live = await fetchLiveArticle(story);
    if (token !== readerToken) return; // a newer reader opened while we fetched
    if (live && !live.failed) art = live;
  }

  if (!art || art.failed || !art.html) {
    // No record yet (vs. a fetch that permanently failed) while a download is
    // running or the snapshot is incomplete → it may still be on its way.
    const pending = story.url &&
      (!!downloadJob || (offlineMeta && offlineMeta.complete === false));
    body.innerHTML = `
      <div class="reader-fallback">
        ${readerSourceBar(story.url)}
        <h1 class="reader-title">${escapeHtml(story.title || "Article")}</h1>
        ${pending
          ? `<p>⏳ This article is still downloading…</p>
             <button class="btn-primary" id="reader-recheck">Check again</button>`
          : `<p>Couldn’t load a reader view for this ${story.url ? "article" : "post"}.${story.url ? " Try the original page." : ""}</p>
             ${story.url ? `<button class="btn-primary" id="reader-open-2">Open original ↗</button>` : ""}`}
      </div>`;
    const rc = document.getElementById("reader-recheck");
    if (rc) rc.addEventListener("click", () => openReader(story));
    const b = document.getElementById("reader-open-2");
    if (b) b.addEventListener("click", () => openUrl(story.url));
    return;
  }

  const host = document.createElement("div");
  host.innerHTML = art.html;
  await Promise.all(
    Array.from(host.querySelectorAll("img[data-asset]")).map(async (img) => {
      const asset = img.getAttribute("data-asset");
      // Drop placeholders that older downloads may have cached (fixes already-
      // saved articles without needing a re-download).
      if (isJunkImageUrl(asset)) {
        img.remove();
        return;
      }
      const rec = await idbGet("assets", asset).catch(() => null);
      if (rec && rec.blob) {
        const obj = URL.createObjectURL(rec.blob);
        readerObjectUrls.push(obj);
        img.removeAttribute("width");
        img.removeAttribute("height");
        img.src = obj;
        // Drop spacer/placeholder images that decode to tiny dimensions so they
        // don't render as empty stretched boxes.
        img.addEventListener("load", () => {
          if (img.naturalWidth < 40 || img.naturalHeight < 40) img.remove();
        });
      } else {
        img.remove();
      }
    })
  );

  if (token !== readerToken) return; // a newer reader opened during image work
  body.innerHTML = `
    ${readerSourceBar(story.url)}
    <h1 class="reader-title">${escapeHtml(art.title || story.title || "")}</h1>
    ${art.byline ? `<div class="reader-byline">${escapeHtml(art.byline)}</div>` : ""}
    <div class="reader-content"></div>`;
  body.querySelector(".reader-content").appendChild(host);
}

function closeReader() {
  closeOverlay(readerScreen);
  revokeReaderUrls();
  currentReaderUrl = null;
  currentReaderStory = null;
}

document.getElementById("reader-back").addEventListener("click", closeReader);
document.getElementById("reader-open").addEventListener("click", () => {
  if (currentReaderUrl) openUrl(currentReaderUrl);
});
document.getElementById("reader-share").addEventListener("click", () => {
  shareArticle(currentReaderStory);
});
document.getElementById("reader-copy").addEventListener("click", copyReaderText);
// Links inside saved article text open externally rather than navigating away.
document.getElementById("reader-body").addEventListener("click", (e) => {
  const link = e.target.closest("a[href]");
  if (link) {
    e.preventDefault();
    openUrl(link.getAttribute("href"));
  }
});

// Initial load
applyTheme(getTheme());
applyFeedVisibility();
loadFeed(state.feed);
