# App Privacy questionnaire — how to answer

In App Store Connect ▸ your app ▸ **App Privacy** ▸ **Get Started**. This is
the "privacy nutrition label." Answer honestly; the guiding facts:

- The app has **no backend of yours**. You (the developer) collect nothing.
- Everything is stored **on-device only**.
- No analytics, no ads, no third-party tracking SDKs.

## The main question
> "Do you or your third-party partners collect data from this app?"

**Answer: No** — *provided* you read Apple's definition of "collect": data is
only "collected" if it is **transmitted off the device** to you or a partner
in a way that leaves the device. Data that stays on the device (saved stories,
preferences, the session cookie) does **not** count as collected.

The app does send your credentials to Hacker News when you sign in, but:
- That goes to **Hacker News**, a service the user chooses to log into — not
  to you, and not to a partner you've integrated for your own purposes.
- Apple's guidance treats this like a browser logging into a site: the app is
  a conduit, and this is not "data collection by the developer."

So the correct, defensible answer is **"No, we do not collect data from this
app."**

## If a reviewer pushes back
Be ready to explain (in Review Notes or a reply): "The app is an unofficial
Hacker News client with no developer-operated backend. All user data is
stored locally. Sign-in credentials are transmitted only to
news.ycombinator.com over HTTPS at the user's request, and only the resulting
session cookie is retained, on-device. The developer collects nothing."

## Review Notes (paste into the 'App Review Information ▸ Notes' box)
```
Hacker Client is an independent, unofficial client for Hacker News. It has no
developer-operated backend; all data is stored on-device. To review sign-in
features, you can create a free account at https://news.ycombinator.com/login
and sign in via Settings ▸ Account. Sign-in is optional — browsing, comments,
search, and bookmarks all work without an account.

"Hacker News" is used only to describe the third-party service this client
connects to. The app is not affiliated with or endorsed by Y Combinator.
```

## Demo account
Sign-in is optional, so you can leave the demo-account fields blank and note
that in Review Notes (as above). If the reviewer wants one, create a throwaway
Hacker News account and put its credentials in the demo fields.
