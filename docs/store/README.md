# App Store submission kit — Hacker Client

Everything needed for the Phase-3 listing. Files:

- **app-store-listing.md** — name, subtitle, description, keywords, category,
  price, age rating. Paste into App Store Connect's App Store tab.
- **privacy-policy.md** — host this and use its URL as the Privacy Policy URL
  (required). Hosting options below.
- **app-privacy-answers.md** — how to answer the App Privacy questionnaire and
  what to put in Review Notes.
- **../../store/screenshots/** — 6.9" App Store screenshots (1320 × 2868).

## Hosting the privacy policy (pick one)

**Option A — GitHub Pages (free, gives a clean URL):**
1. Push this repo (or a docs repo) to GitHub.
2. Settings ▸ Pages ▸ deploy from branch. Point it at a folder containing an
   HTML/Markdown version of the policy.
3. Use the resulting `https://<user>.github.io/.../privacy` URL.

**Option B — GitHub Gist (fastest):**
1. Create a public gist with the contents of `privacy-policy.md`.
2. Use the gist's URL. (Apple accepts a gist URL.)

**Option C — any page you control** (a Notion public page, a personal site,
etc.). It just needs to be a stable public URL showing the policy text.

## Contact email
The listing and privacy policy currently use merrin101@gmail.com as the
support/contact address. Change it in both files if you'd rather use a
dedicated address.

## Screenshot requirements
Apple currently requires **6.9-inch** iPhone screenshots (1320 × 2868 or
2868 × 1320). The ones in `../../store/screenshots/` are captured at that size from an
iPhone 16 Pro Max simulator. You need 1–10; 3–5 is typical. Upload under the
"iPhone 6.9\" Display" slot — Apple reuses them for smaller sizes.
