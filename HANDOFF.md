# HANDOFF: TheRock-gfx906

State on 2026-12-24. Read this, then `GFX906.md` (build recipe, measured times).

## What this is

Fork of ROCm/TheRock that builds ROCm 10 for gfx906 only. It produces the SDK and runtime images the llama.cpp and whisper.cpp forks build on. Default branch: `main`. The fork's own files are `GFX906.md`, `build-gfx906-docker.sh` and `dockerfiles/gfx906-sdk.Dockerfile`.

## State

- `main` = `49de92297`. PR 5 was merged 2026-12-24: upstream to `fc68693a`, compiler ww51 (`amd-compiler-2026-12-14-COT`).
- **The ww51 SDK has not been confirmed to build.** The build was still running at the last report (2026-12-21). It broke the build script three times, and all three fixes are in: ccache 4.12.1, requirements reinstalled on every run, CMake 3.31.12.
- Last main before this merge: `955d9c093` (ww49). Go back to it if ww51 fails.

## Next tasks, in order

1. Find out how the ww51 build ended, or run it: `JOBS=16 ./build-gfx906-docker.sh`. Needs about 250 GB free. The first build takes most of a day, and re-running resumes.
2. Check the image: `rocminfo` must list `gfx906:sramecc+:xnack-` for each card, and `hipcc` must run. Note any register-spill warnings.
3. Build mx-llama.cpp-Rocm10 (`0f30951f8`, the last commit tested on hardware apart from docs) on the new SDK and compare against the old one: `test-backend-ops -b ROCm0`, then `llama-bench` on a daily model.
4. If it is as fast or faster, publish new SDK and runtime images. If not, stay on the old images and write down why.

## Traps

- Do not pin to the ROCm 10.2 release. It is older than this main for gfx906 and lacks the scheduler spill fix `5eaa4e7e0`.
- Never add gfx906 to rocBLAS's `ROCBLAS_TENSILE_ARCH_SKIPLIST`.
- After a compiler pin change on an old checkout, delete `.gfx906-sources-fetched` so sources are fetched again.
- Red CI that is normal here: Manifest Diff (no AMD S3 credentials), pr-bot, CodeQL alerts in upstream workflows (the owner chose to leave them), and cancelled release stages (no runners).
- `amd-compiler-*-COT` branches show up daily. They are not fork work, so leave them alone.

## Rules

- Merge upstream with a merge commit. No IP addresses, server paths or tokens in this public repo.
