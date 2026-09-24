const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const root = path.join(__dirname, "..");
const html = fs.readFileSync(path.join(root, "www/index.html"), "utf8");
const app = fs.readFileSync(process.env.APP_JS_PATH || path.join(root, "www/app.js"), "utf8");

function response(body) {
  return {
    ok: true,
    json: async () => body,
    text: async () => body,
  };
}

function setup(fetcher, user = null) {
  const dom = new JSDOM(html, { runScripts: "outside-only", url: "https://local.test" });
  if (user) dom.window.localStorage.setItem("hn_user", user);
  dom.window.fetch = fetcher;
  dom.window.eval(app);
  return dom;
}

async function until(check) {
  for (let i = 0; i < 100; i++) {
    if (check()) return;
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
  assert.fail("Timed out waiting for the expected UI state");
}

const story = (kids) => ({ id: 100, type: "story", title: "Story", by: "alice", score: 12, descendants: kids.length, kids });
const comment = (id, time) => ({ id, type: "comment", by: `author${id}`, text: `<p>Comment ${id}</p>`, time });

test("pulling down refreshes the feed count and opening uses current comments", async () => {
  let kids = [1];
  const requests = [];
  const dom = setup(async (url, options) => {
    requests.push({ url, options });
    if (url.endsWith("/topstories.json")) return response([100]);
    if (url.endsWith("/item/100.json")) return response(story(kids));
    if (url.endsWith("/item/1.json")) return response(comment(1, 10));
    if (url.endsWith("/item/2.json")) return response(comment(2, 20));
    throw new Error(`Unexpected request: ${url}`);
  });
  try {
    await until(() => dom.window.document.querySelector(".comments-link")?.textContent.trim() === "1");
    kids = [1, 2];
    const touch = (type, y) => {
      const event = new dom.window.Event(type, { bubbles: true, cancelable: true });
      Object.defineProperty(event, "touches", { value: [{ clientY: y }] });
      dom.window.dispatchEvent(event);
    };
    touch("touchstart", 0);
    touch("touchmove", 150);
    touch("touchend", 150);
    await until(() => dom.window.document.querySelector(".comments-link")?.textContent.trim() === "2");
    assert.ok(requests.some((r) => r.url.endsWith("/topstories.json") && r.options?.cache === "no-store"));
    assert.ok(requests.some((r) => r.url.endsWith("/item/100.json") && r.options?.cache === "no-store"));
    dom.window.document.querySelector(".comments-link").click();
    await until(() => dom.window.document.querySelectorAll("#comments-tree > .comment .c-text").length === 2);
    assert.equal(dom.window.document.querySelector("[data-comment-count]").textContent, "2 comments");
  } finally {
    dom.window.close();
  }
});

test("refresh fetches the current top-level comments instead of reusing stale story kids", async () => {
  let kids = [1];
  const requests = [];
  const dom = setup(async (url, options) => {
    requests.push({ url, options });
    if (url.endsWith("/topstories.json")) return response([]);
    if (url.endsWith("/item/100.json")) return response(story(kids));
    if (url.endsWith("/item/1.json")) return response(comment(1, 10));
    if (url.endsWith("/item/2.json")) return response(comment(2, 20));
    throw new Error(`Unexpected request: ${url}`);
  });
  try {
    dom.window.openComments(story([1]));
    await until(() => dom.window.document.querySelectorAll("#comments-tree > .comment .c-text").length === 1);
    kids = [1, 2];
    dom.window.document.getElementById("comments-refresh").click();
    await until(() => dom.window.document.querySelectorAll("#comments-tree > .comment .c-text").length === 2);
    assert.equal(dom.window.document.querySelector("[data-comment-count]").textContent, "2 comments");
    assert.equal(requests.filter((r) => r.url.endsWith("/item/100.json")).length, 2);
    assert.ok(requests.filter((r) => /\/item\/[12]\.json$/.test(r.url)).every((r) => r.options?.cache === "no-store"));
  } finally {
    dom.window.close();
  }
});

test("sorts comments and replies by HN order, newest, and oldest", async () => {
  const times = { 1: 10, 2: 30, 3: 20, 4: 40, 5: 50 };
  const dom = setup(async (url) => {
    if (url.endsWith("/topstories.json")) return response([]);
    if (url.endsWith("/item/100.json")) return response(story([1, 2, 3]));
    const id = Number(url.match(/\/item\/(\d+)\.json$/)?.[1]);
    if (id in times) return response({ ...comment(id, times[id]), ...(id === 1 ? { kids: [4, 5] } : {}) });
    throw new Error(`Unexpected request: ${url}`);
  });
  const ids = () => Array.from(dom.window.document.querySelectorAll("#comments-tree > .comment .c-text"))
    .filter((el) => el.closest(".comment").parentElement.id === "comments-tree")
    .map((el) => Number(el.textContent.match(/\d+/)[0]));
  const replies = () => Array.from(dom.window.document.querySelectorAll('#comments-tree > .comment[data-rank="0"] > .c-kids > .comment > .c-text'))
    .map((el) => Number(el.textContent.match(/\d+/)[0]));
  try {
    dom.window.openComments(story([1, 2, 3]));
    await until(() => ids().length === 3);
    assert.deepEqual(ids(), [1, 2, 3]);
    dom.window.document.querySelector('#comments-tree > .comment[data-rank="0"] .c-toggle').click();
    await until(() => replies().length === 2);
    assert.deepEqual(replies(), [4, 5]);
    const sort = dom.window.document.getElementById("comments-sort");
    sort.value = "newest";
    sort.dispatchEvent(new dom.window.Event("change", { bubbles: true }));
    assert.deepEqual(ids(), [2, 3, 1]);
    assert.deepEqual(replies(), [5, 4]);
    sort.value = "oldest";
    sort.dispatchEvent(new dom.window.Event("change", { bubbles: true }));
    assert.deepEqual(ids(), [1, 3, 2]);
    assert.deepEqual(replies(), [4, 5]);
    assert.equal(dom.window.localStorage.getItem("hn_comment_sort"), "oldest");
  } finally {
    dom.window.close();
  }
});

test("a late refresh cannot replace a different story's comments", async () => {
  let finishFirst;
  const firstStory = new Promise((resolve) => { finishFirst = resolve; });
  const dom = setup(async (url) => {
    if (url.endsWith("/topstories.json")) return response([]);
    if (url.endsWith("/item/100.json")) return firstStory;
    if (url.endsWith("/item/200.json")) return response({ ...story([2]), id: 200, title: "Second" });
    if (url.endsWith("/item/2.json")) return response(comment(2, 20));
    throw new Error(`Unexpected request: ${url}`);
  });
  try {
    dom.window.openComments(story([1]));
    dom.window.closeComments();
    dom.window.openComments({ ...story([2]), id: 200, title: "Second" });
    await until(() => dom.window.document.querySelector("#comments-tree .c-text")?.textContent.includes("Comment 2"));
    finishFirst(response(story([1])));
    await new Promise((resolve) => setTimeout(resolve, 20));
    assert.equal(dom.window.document.querySelector("#comments-story .story-title").textContent, "Second");
    assert.equal(dom.window.document.querySelector("#comments-tree .c-text").textContent, "Comment 2");
  } finally {
    dom.window.close();
  }
});

test("a comment upvote can be undone using HN's signed vote links", async () => {
  let voted = false;
  const actions = [];
  const dom = setup(async (url) => {
    if (url.endsWith("/topstories.json")) return response([]);
    if (url.endsWith("/item/100.json") && url.startsWith("https://hacker-news")) return response(story([1]));
    if (url.endsWith("/item/1.json")) return response(comment(1, 10));
    if (url.startsWith("https://news.ycombinator.com/item?id=1")) {
      const how = voted ? "un" : "up";
      return response(`<a id="me" href="user?id=alice">alice</a><a id="${voted ? "un" : "up"}_1" href="vote?id=1&amp;how=${how}&amp;auth=test">${how}</a>`);
    }
    if (url.startsWith("https://news.ycombinator.com/vote?")) {
      const how = new URL(url).searchParams.get("how");
      actions.push(how);
      voted = how === "up";
      return response("ok");
    }
    throw new Error(`Unexpected request: ${url}`);
  }, "alice");
  try {
    dom.window.openComments(story([1]));
    await until(() => !!dom.window.document.querySelector("#comments-tree [data-vote]"));
    const button = dom.window.document.querySelector("#comments-tree [data-vote]");
    button.click();
    await until(() => button.getAttribute("aria-pressed") === "true");
    button.click();
    await until(() => button.getAttribute("aria-pressed") === "false");
    assert.deepEqual(actions, ["up", "un"]);
    assert.deepEqual(JSON.parse(dom.window.localStorage.getItem("hn_voted")), []);
  } finally {
    dom.window.close();
  }
});
