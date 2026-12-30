# The landing page

Plain HTML, CSS and JavaScript. Open [`../index.html`](../index.html) through any local server that supports range requests.

| File | What it is |
|---|---|
| `main.js` | Everything you can touch on the page |
| `style.css` | The look |
| `models.js` | The 3D viewer, bundled with three.js from `src/models.js` |
| `fonts/` | Anybody, Instrument Sans and Martian Mono (SIL Open Font License) |
| `media/` | Footage and models from the trailer |

To rebuild the 3D viewer:

```sh
npm i three@0.188.0 esbuild
npx esbuild src/models.js --bundle --minify --format=esm --legal-comments=inline --outfile=models.js
```
