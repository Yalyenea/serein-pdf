# Serein Website

Static HTML, CSS, and JavaScript, with English/Chinese copy and light/dark themes.

- `index.html`: features, screenshots, a 34-second [video tour](https://serein.yfff.me/#film), installation questions, and download.
- `guide.html`: bilingual user guide. Keep the Chinese instructions in sync with `docs/guide.md`.
- `assets/`: styles, language and theme controls, fonts, screenshots, and 1200 × 630 share images.

`video-worker.js` handles byte ranges for `/assets/serein-intro.mp4` so browsers can seek during the first playback. The other files use static asset delivery. Use `npx wrangler@4.152.0 dev --local --config wrangler.website.jsonc` to test range responses locally.

The hero dialog and the inline player at `#film` share `assets/serein-intro.mp4` and load it on demand. When replacing the video, update both WebP previews and upload the same MP4 as a new GitHub attachment for the root README.

Run `just website` from the repository root and open http://127.0.0.1:4173/.
Run `just website-check` to validate pages, translations, navigation, and local links.

The Website checks workflow validates pull requests and changes on `main`.
Cloudflare Workers Builds deploys https://serein.yfff.me/ automatically when
`main` changes `Website/**`, `Scripts/check-website.py`, or `wrangler.website.jsonc`.
The production trigger runs the site checks before publishing with
`npx wrangler@4.152.0 deploy --config wrangler.website.jsonc`.
`Website/.assetsignore` limits uploads to `index.html`, `guide.html`, and `assets/`.
