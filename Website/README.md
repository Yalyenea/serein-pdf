# Serein Website

Static HTML, CSS, and JavaScript, with English/Chinese copy and light/dark themes.

- `index.html`: features, screenshots, installation questions, and download.
- `guide.html`: bilingual user guide. Keep the Chinese instructions in sync with `docs/guide.md`.
- `assets/`: styles, language and theme controls, fonts, screenshots, and 1200 × 630 share images.

Run `just website` from the repository root and open http://127.0.0.1:4173/.
Run `just website-check` to validate pages, translations, navigation, and local links.

The Website checks workflow validates pull requests and changes on `main`.
Cloudflare Workers Builds deploys https://serein.yfff.me/ automatically when
`main` changes `Website/**`, `Scripts/check-website.py`, or `wrangler.website.jsonc`.
The production trigger runs the site checks before publishing with
`npx wrangler@4.152.0 deploy --config wrangler.website.jsonc`.
`Website/.assetsignore` limits uploads to `index.html`, `guide.html`, and `assets/`.
