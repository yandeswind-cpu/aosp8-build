# aosp8-build

Android 8.1 (Oreo) source parts downloaded shallowly, plus a GitHub Actions workflow that fetches them on the runner and attempts a build.

## What this repo contains

- `.github/workflows/build-aosp8.yml` - workflow.
- No full AOSP source is stored here; the runner downloads the needed parts.

## Parts downloaded (shallow, tag android-8.1.0_r1)

build, bionic, system/core, frameworks/base, frameworks/native, libcore, art, dalvik.

## Limits

- Free GitHub runner: ~7 GB RAM, ~84 GB disk, 6 h job limit.
- Full AOSP needs ~100+ GB and ~16 GB RAM and a full manifest; a partial tree cannot complete a full build.
- The build step is best-effort and may fail; logs and the source archive are uploaded as an artifact.
