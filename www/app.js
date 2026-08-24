const API = "https://hacker-news.firebaseio.com/v0";
const PAGE_SIZE = 20;
const BOOKMARK_KEY = "hn_bookmarks";

const state = {
  feed: "topstories",
  ids: [],
  shown: 0,
  loading: false,
  // cache of fetched story objects, so opening comments / bookmarking is instant
  stories: {},
};

// Per-tab memory: leaving a feed remembers its loaded ids, how many were paged
// in, and the scroll position, so switching back lands you exactly where you
// were (re-rendered from the story cache above — no network). Pull-to-refresh
// and the retry button clear a feed's entry so it reloads fresh.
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

// ---- Upvotes (remember which items we've voted on, so the UI stays consistent) ----
const VOTE_KEY = "hn_voted";
let votedIds = new Set(JSON.parse(localStorage.getItem(VOTE_KEY) || "[]"));
const hasVoted = (id) => votedIds.has(Number(id));
function markVoted(id) {
  votedIds.add(Number(id));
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

// ---- DOM ----
const listEl = document.getElementById("list");
const loadMoreEl = document.getElementById("load-more");
const mainHeader = document.getElementById("main-header");
const commentsScreen = document.getElementById("comments-screen");
const commentsStoryEl = document.getElementById("comments-story");
const commentsTreeEl = document.getElementById("comments-tree");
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
    settingsScreen.hidden && searchScreen.hidden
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

async function fetchJson(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
}

async function fetchStory(id) {
  if (state.stories[id]) return state.stories[id];
  if (bookmarks[id]) return bookmarks[id];
  const s = await fetchJson(`${API}/item/${id}.json`);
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

async function hnGet(path) {
  const res = await fetch(`${HN}${path}`, { headers: { Accept: "text/html" } });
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

// Upvote a story: scrape its one-time vote token from the item page, then cast.
// HN encodes the token in the up-arrow link as vote?id=ID&how=up&auth=TOKEN.
async function upvoteStory(id) {
  const html = await hnGet(`/item?id=${id}`);
  // Already upvoted → the subline carries an "unvote" link.
  if (new RegExp(`unvote\\?id=${id}\\b`).test(html)) return "already";
  // HN renders these anchors with single quotes: href='vote?id=..&amp;auth=TOKEN'
  const m = html.match(
    new RegExp(`href=['"]vote\\?id=${id}&amp;how=up&amp;auth=([^'"&]+)`)
  );
  if (!m) {
    if (!parseLoggedInUser(html))
      throw new Error("Session expired. Please sign in again.");
    throw new Error("Voting isn't available for this item.");
  }
  await hnGet(`/vote?id=${id}&how=up&auth=${m[1]}`);
  return "ok";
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
  `<button class="vote-btn ${voted ? "voted" : ""}" data-vote data-id="${id}" aria-label="Upvote">${voteIcon()}</button>`;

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
  if (btn.classList.contains("voted") || btn.classList.contains("voting")) return;
  btn.classList.add("voting");
  try {
    const result = await upvoteStory(id);
    markVoted(id);
    btn.classList.add("voted");
    if (result === "ok" && scoreScope) {
      const pts = scoreScope.querySelector(".points");
      if (pts) {
        const n = (parseInt(pts.dataset.score, 10) || 0) + 1;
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
    const stories = await Promise.all(slice.map((id) => fetchStory(id)));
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

// Remember the current feed's position before navigating away from it.
function cacheCurrentFeed() {
  if (state.feed === "saved") return; // Saved is always rebuilt from bookmarks.
  feedCache[state.feed] = {
    ids: state.ids,
    shown: state.shown,
    scrollY: window.scrollY,
  };
}

// Re-render a previously-visited feed from memory and restore its scroll.
async function restoreFeed(feed, cache) {
  state.feed = feed;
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

async function loadFeed(feed) {
  delete feedCache[feed]; // a fresh load supersedes any remembered position
  state.feed = feed;
  state.shown = 0;
  state.ids = [];
  state.loading = false;

  if (feed === "saved") {
    renderSaved();
    return;
  }

  showSkeletons();
  loadMoreEl.hidden = true;
  try {
    state.ids = await fetchJson(`${API}/${feed}.json`);
    listEl.innerHTML = "";
    await renderMore();
  } catch (e) {
    showError();
  }
}

// ---- Comments screen ----
let currentStory = null;

function updateDetailBookmark() {
  if (!currentStory) return;
  const saved = isBookmarked(currentStory.id);
  detailBookmarkBtn.innerHTML = bookmarkIcon(saved);
  detailBookmarkBtn.classList.toggle("saved-detail", saved);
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
      <span>${commentCount} comments</span>
    </div>
    ${story.text ? `<div class="self-text">${story.text}</div>` : ""}
    ${story.url ? `<a class="open-link" data-open href="${story.url}">Open article ↗</a>` : ""}
    ${isLoggedIn() ? composerHtml(story.id, false, "Add a comment…") : ""}
  `;
  commentsTreeEl.innerHTML = (story.kids && story.kids.length)
    ? `<div class="c-loading">Loading comments…</div>`
    : `<div class="c-loading">No comments yet.</div>`;

  updateDetailBookmark();
  openOverlay(commentsScreen);

  if (story.kids && story.kids.length) {
    commentsTreeEl.innerHTML = "";
    story.kids.forEach((id) => renderComment(id, commentsTreeEl));
  }
}

function closeComments() {
  closeOverlay(commentsScreen);
  currentStory = null;
}

async function renderComment(id, container) {
  // placeholder keeps sibling order stable while fetching in parallel
  const node = document.createElement("div");
  node.className = "comment";
  container.appendChild(node);

  let c;
  try {
    c = await fetchJson(`${API}/item/${id}.json`);
  } catch {
    node.remove();
    return;
  }
  if (!c || c.dead) {
    node.remove();
    return;
  }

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
      ${isLoggedIn() && !deleted ? `<button class="c-reply" data-reply-to="${id}">↳ reply</button>` : ""}
      ${kidCount ? `<button class="c-toggle" data-loaded="0">▶ ${kidCount} repl${kidCount > 1 ? "ies" : "y"}</button>` : ""}
    </div>
    <div class="c-kids"></div>
  `;
  node._kids = c.kids || [];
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
  if (article) openUrl(article.dataset.url);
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
  const cached = feed !== "saved" && feedCache[feed];
  if (cached) {
    restoreFeed(feed, cached);
  } else {
    window.scrollTo({ top: 0 });
    loadFeed(feed);
  }
});

loadMoreEl.addEventListener("click", renderMore);

// Comments screen taps
document.getElementById("back-btn").addEventListener("click", closeComments);

detailBookmarkBtn.addEventListener("click", () => {
  if (!currentStory) return;
  toggleBookmark(currentStory);
  updateDetailBookmark();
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
      commentsTreeEl.insertBefore(makeOwnCommentNode(text), commentsTreeEl.firstChild);
    });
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
      kids.appendChild(makeOwnCommentNode(text));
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
      node._kids.forEach((kid) => renderComment(kid, kidsEl));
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
    settingsScreen.hidden && searchScreen.hidden;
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
      : loadFeed(state.feed);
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

// Initial load
applyTheme(getTheme());
applyFeedVisibility();
loadFeed(state.feed);
