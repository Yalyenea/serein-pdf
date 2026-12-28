# Serein Website

Static HTML, CSS, and JavaScript, with English/Chinese copy and light/dark themes.

- `index.html`: features, screenshots, a 34-second [intro](https://serein.yfff.me/#film) and a 17-second [split view demo](https://serein.yfff.me/#split-demo), installation questions, and download.
- `guide.html`: bilingual user guide. Keep the Chinese instructions in sync with `docs/guide.md`. The six-color example uses the 2× native captures `assets/serein-highlight.webp` and `assets/serein-highlight-dark.webp`.
- `assets/`: styles, language and theme controls, fonts, screenshots, and 1200 × 630 share images.

## Video

The homepage shows both videos at `#film`. Link to `#split-demo` for the split view player. The hero dialog shares the intro with the inline player. Section 5 of the guide shares the split view video with the homepage. Videos load on demand. Starting playback pauses any other video on the page.

| Video | Website assets | Local export script |
| --- | --- | --- |
| Intro | `serein-intro.mp4`, `serein-cover.webp`, `serein-thumb.webp` | `video/Project/web.sh` |
| Split view | `serein-split-demo.mp4`, `serein-split-cover.webp` | `video/Project/Split-View/web.sh` |

Keep masters, capture files, music and scripts in the local, Git-ignored `video/` directory. Run the matching script from the repository root to regenerate the web files. The root README embeds the intro as a GitHub attachment and links to the split demo on the homepage.

Both MP4 paths are listed in `assets.run_worker_first` in `wrangler.website.jsonc`. The worker handles byte ranges so a viewer can seek on first playback. Use `npx wrangler@4.152.0 dev --local --config wrangler.website.jsonc` to check seeking. A request for `bytes=0-127` should return status 206 and 128 bytes for either video.

## Development

Run `just website` from the repository root and open http://127.0.0.1:4173/.
Run `just website-check` to validate pages, translations, navigation, and local links.
When replacing a share image, update the `?v=` value in both `og:image` and `twitter:image` to the first eight characters of the image’s SHA-256 digest. The check prints the expected URL if the image changes.

The Website checks workflow validates pull requests and changes on `main`.
Cloudflare Workers Builds deploys https://serein.yfff.me/ automatically when
`main` changes `Website/**`, `Scripts/check-website.py`, or `wrangler.website.jsonc`.
The production trigger runs the site checks before publishing with
`npx wrangler@4.152.0 deploy --config wrangler.website.jsonc`.
`Website/.assetsignore` limits uploads to `index.html`, `guide.html`, and `assets/`.
