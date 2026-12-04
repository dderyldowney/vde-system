# Rebuild Guidelines
<!-- @shared-law (Sovereign Law) -->

When and how to rebuild containers in the **Sovereign Baseline (1.5.7)**.

[← Back to README](../../README.md)

---

## Rebuild Decision Matrix

| Scenario | Command | Why |
|----------|---------|-----|
| Daily development | No rebuild needed | Containers are stateless |
| Dockerfiles change | `vde rebuild <vm>` | Rebuild images with new Dockerfile |
| SSH keys change | `vde rebuild <vm>` | New keys need to be baked in |
| Environment variables change | `vde rebuild <vm>` | env-files are read at build time |
| Base images update | `vde rebuild --no-cache base <vm>` | A named-Spoke rebuild reuses vde-base; include `base` to re-forge it first, then the Spoke |
| Advance Python interpreter (pyenv) | `vde rebuild --no-cache python` | Re-resolves & recompiles the latest stable CPython; a plain rebuild keeps the pinned version while build inputs are unchanged |
| Installing system packages | `vde rebuild <vm>` | Packages install during build |

---

## Base Image or Spoke: Which One to Rebuild

Every Spoke image is built **on top of** the base image, `vde-base`. Knowing which layer a change lives in tells you what to rebuild.

- **`vde-base`** holds the operating system (Debian), the `devuser` account, zsh and oh-my-zsh, the Spoke SSH config (`configs/ssh/config.spoke`), and the scripts every Spoke starts with: `scripts/vde-entrypoint.zsh`, `scripts/vde-motd.zsh`, `scripts/vde-usb-map.zsh`.
- **A Spoke** is `FROM vde-base`, plus `lib/` and its own `scripts/setup/<spoke>-init.zsh` hydration script.

Two facts follow from that:

1. **A Spoke keeps the base it was built on.** Rebuilding the base does not touch your existing Spokes; each one must be rebuilt to pick the new base up.
2. **A plain `vde rebuild <spoke>` reuses the base image already on your machine.** It never refreshes the base. To refresh the base, name `base` first.

| What changed | Rebuild | Command |
|--------------|---------|---------|
| `vde-base.Dockerfile`, `vde-entrypoint.zsh`, `vde-motd.zsh`, `vde-usb-map.zsh` or `config.spoke` | The base, **then every Spoke you use** | `vde rebuild base <spoke> [<spoke> ...]` |
| `lib/`, a `scripts/setup/<spoke>-init.zsh`, a Spoke Dockerfile | Only the Spokes you use | `vde rebuild <spoke> [<spoke> ...]` |
| Documentation or tests only | Nothing | |
| You want newer operating-system packages | The base from scratch, then your Spokes | `vde rebuild --no-cache --pull base <spoke> [<spoke> ...]` |

Naming `base` before the Spokes rebuilds the base once, then each Spoke in order. `--no-cache` ignores Docker's layer cache; `--pull` also asks Docker for a newer Debian image.

### After `vde upgrade`

`vde upgrade` reads the Dockerfiles in the version you just installed and tells you which case you are in:

- **"REBUILD YOUR BASE IMAGE"**: the update changed something baked into `vde-base`. Rebuild the base and then every Spoke you use. Until you do, your Spokes keep running the old base, and a running Spoke keeps its old image until it is rebuilt and restarted.
- **"REBUILD YOUR SPOKES"**: the update changed how Spokes are built but not the base. Rebuild the Spokes you use; a plain `vde rebuild <spoke>` is right here.
- **"nothing to rebuild"**: the update touched no image inputs.

When in doubt after an upgrade, rebuild the base and your Spokes: `vde rebuild base <spoke> [<spoke> ...]`. It costs time, never correctness.

---

## Rebuild Commands

### Single VM

```zsh
# Rebuild single VM
vde rebuild python

# Full clean rebuild
vde rebuild --no-cache python
```

### Multiple VMs

```zsh
# Rebuild multiple VMs
vde rebuild python go rust

# Rebuild all VMs
vde rebuild all
```

---

## What Rebuild Affects

### Preserved Across Rebuilds

- Source code in `$HOME/workspace/` (synced to `projects/<name>/` on Hub)
- Data in `data/<name>/` (for services)
- SSH configuration entries
- Environment files (unless you edit them)

### Rebuilt

- Docker images
- Container filesystem (outside of workspace/data)
- Installed system packages
- User configuration inside container (outside of persisted volumes)

---

## Common Rebuild Scenarios

### After Changing vde-base.Dockerfile

```zsh
# Rebuild all VMs that use the base image
vde rebuild all
```

### After Adding System Packages

```zsh
# Rebuild specific VM
vde rebuild python
```

### After Updating SSH Keys

```zsh
# Rebuild to bake in new keys
vde rebuild all
```

### After Base Image Update

```zsh
# Full clean rebuild
vde rebuild --no-cache all
```

---

## Troubleshooting Rebuilds

### Rebuild Takes Too Long

If you are iterating quickly and want to use cache:

```zsh
# Start with rebuild (inherits Docker cache)
vde start python --rebuild
```

**The build cache is kept warm, and trimmed when it grows too big.** Docker's build
cache grows by tens of gigabytes over a few `--no-cache` rebuilds and can fill the
disk, so once every build in a command has succeeded VDE looks at the cache and the disk:

- The cache is **kept** while it fits **7722MB** and the disk holding Docker's data is
  under its usage limit (90% by default; `VDE_DISK_HINT_THRESHOLD` changes it). 7722MB is
  the measured cache of `vde-base`, python, postgres, rust and redis (6.722 GB) plus 1 GB,
  and the 1 GB is only room for those images to change size when their `apt update`
  layer runs again. Because these are the images the tests and most students use, the
  next rebuild of any of them is warm (a normal rebuild of `python` right after its
  create took 16 s instead of 297 s when the cache was kept).
- Over the cap, or with the disk over its limit, VDE drops the cache that was unused
  longest first (7 days, then 3 days, 1 day, 6 hours, 1 hour) and stops as soon as the
  cache fits and the disk is under its limit. If even the last hour of cache is too much,
  it empties the cache, as older versions always did.
- A Docker whose cache size cannot be read gets the full empty, as before.
- `VDE_BUILD_CACHE_MAX` (for example `12GB`) changes the cap; a value that is not a size
  is refused with a warning and 7722MB is used. A `VDE_DISK_HINT_THRESHOLD` that is not a
  whole number from 1 to 100 is refused with a warning and 90 is used.
- If a full empty cannot free the cache because a running build holds it, VDE says the
  limit was not reached instead of reporting an empty cache; the next build trims again.
- A change to `vde-base` rebuilds every image built from it. That is by design: the old
  base layers are never reused, and they are the first to age out of the cache.

The trim never touches images, containers or volumes. BuildKit cannot scope it to VDE: it
applies to **all unused build cache on the selected Docker daemon, including cache that
belongs to your other projects**. VDE prints which Docker context it is cleaning, the cache
size and the disk percentage. To keep ALL of the cache, or to empty ALL of it, use:

```zsh
vde rebuild --keep-cache python     # keep Docker's build cache after this build
vde clean --dry-run                 # how much would be freed?
vde clean                           # free it (the same cleanup, on demand)
```

A build that fails keeps its cache so the retry is fast.

### Rebuild Doesn't Pick Up Changes

Ensure you are using the standard ritual:

```zsh
vde rebuild <vm>
```

#### Python interpreter does not advance (pyenv)

`vde-python`'s CPython is compiled from source by pyenv when the image's hydration
layer is built. The version installed is whatever pyenv resolves as the newest
stable CPython **at the moment that layer actually builds** — there is no pinned
version file.

Whether a plain `vde rebuild python` keeps the CPython you already have depends on
whether Docker still holds the cached hydration layer. Reuse of that layer holds only
while the build inputs are unchanged (the `python-init.zsh` hydration script, anything
under `lib/`, and the `vde-base` image) **and** the cached layer is still present.
VDE keeps Docker's build cache of the frequently used images warm (see "Rebuild Takes
Too Long"), so **by default the layer is kept** and a plain rebuild reuses it: the
CPython you have stays, as long as the inputs above are unchanged and the cache has not
been trimmed or emptied (over its size cap, with the disk over its limit, after `vde clean`,
or on a fresh host). Editing those inputs or updating `vde-base` re-runs the layer, and
pyenv then resolves the newest stable CPython, so the interpreter can advance as a side
effect. To see what you actually have, run `python --version` inside the Spoke.

To advance `vde-python` to the latest stable CPython deliberately, force a clean
build so the resolver always re-runs:

```zsh
vde rebuild --no-cache python
```

This recompiles CPython from source (slower). Use it when you intend to move the
interpreter forward.

### Container Won't Start After Rebuild

```zsh
# Check logs
vde logs <alias>

# Check container info
vde info <alias>
```

---

[← Back to README](../../README.md)
**This is the Way.**
