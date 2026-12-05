# Juice Shop: a seeded web calibration

[OWASP Juice Shop](https://github.com/juice-shop/juice-shop) is a public,
open-source web shop. This example runs it with a handful of planted usability
defects and measures how many of them a persona-lab session finds: the same
seeded calibration as `examples/web-demo`, on a real app of realistic size.

Nothing is rebuilt. `start.sh` takes two of the image's own frontend files,
patches them and mounts them over it:

- `seed/en.jq`: the English texts the defects change;
- `seed/styles.css`: styles appended to the shop's own;
- `seed/persona.yml`: the shop's settings for a plain shop (no welcome
  banner, tutorial or solved-challenge notices; `NODE_ENV=persona`).

The defects themselves are listed in `config/seeded.json`. The personas never
see this README, `seed/` or `seeded.json`; the synthesis reads only
`config/brief.md`.

## Run

Docker is needed, and the web driver (`cd engine/web && npm ci`).

```bash
bash examples/juiceshop/start.sh
```

```bash
bash engine/run.sh examples/juiceshop/config --count 6 --runs 1 \
  --seeded examples/juiceshop/config/seeded.json
```

Each run starts with `docker restart`: the shop builds its database anew at
every start, so no account, basket or order carries over from the run before.
Output goes to `examples/juiceshop/runs/` (git-ignored). Stop the shop with
`docker rm -f pl-juice-seeded`.

## Caveats

- **The model may know the app.** Juice Shop is a well-known training app, and
  a persona or the synthesis may recognise it. The config drops the "OWASP"
  name and the banners that say what it is, but product names and pictures stay.
- **Upstream quirks are noise.** Juice Shop has its own deliberate oddities. A
  finding that matches no planted defect is not automatically a false one:
  check it against the plain image (the same `docker run` without the mounts)
  before counting it as such.
- **Some feedback survives the defects.** The basket count in the top bar
  still goes up when a product is added (J3 hides only the messages), and the
  empty-search picture keeps its alt text, "No results found", which
  `UI_HINTS=full` would show next to J1's wording.
