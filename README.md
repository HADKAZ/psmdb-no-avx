# psmdb-no-avx

[Percona Server for MongoDB](https://github.com/percona/percona-server-mongodb) (psmdb) compiled **without AVX/AVX2**, for CPUs and virtual machines that do not expose AVX (pre-2011 CPUs, some hypervisors, some low-power SoCs). Stock MongoDB 5.0+ and Percona builds crash with `Illegal instruction` on those machines.

The repository contains:

- `psmdb_no_avx_patch.diff` - the patch applied to the psmdb sources:
  - toolchain `-march=sandybridge` becomes `-march=nehalem`
  - mozjs: AVX2 flags and `SIMD_avx2.cpp` removed
  - aws-sdk-cpp / aws-c-common: AVX, AVX2, AVX512 and CLMUL code paths removed
- `Dockerfile` and `scripts/build.sh` - Bazel build of `mongod` and `mongos`, and a slim runtime image
- `.github/workflows/build.yml` - the build and release pipeline

Requires an x86-64 CPU with SSE4.2 (Intel Nehalem / 2008 or newer, AMD Bulldozer / 2011 or newer).

## Pull the images

Images are published to GitHub Container Registry. Replace `<owner>` with the owner of this repository (lowercase):

```bash
docker pull ghcr.io/<owner>/psmdb-no-avx:8.0.38-16   # exact Percona release
docker pull ghcr.io/<owner>/psmdb-no-avx:8.0.38      # latest release of that MongoDB version
docker pull ghcr.io/<owner>/psmdb-no-avx:8.0         # latest 8.0.x
docker pull ghcr.io/<owner>/psmdb-no-avx:8           # latest 8.x
docker pull ghcr.io/<owner>/psmdb-no-avx:latest      # most recently built release
```

If the package is private, log in first with a token that has `read:packages`:

```bash
echo "$GITHUB_TOKEN" | docker login ghcr.io -u <github-user> --password-stdin
```

Run it:

```bash
docker run -d --name mongodb -p 27017:27017 \
  -v mongodb-data:/data/db \
  ghcr.io/<owner>/psmdb-no-avx:8.0.38-16
```

The entrypoint is `mongod --bind_ip_all`; extra arguments replace the default `CMD`. Data lives in `/data/db`, runs as uid/gid 999, and port 27017 is exposed.

Each release also has a `psmdb-no-avx-<version>-linux-amd64.tar.gz` (`mongod` and `mongos`) and `SHA256SUMS` on the GitHub Releases page.

## Releasing a version

Push a tag in **Percona's own tag format**, `psmdb-<mongo version>-<percona release>`:

```bash
git tag psmdb-8.0.38-16
git push origin psmdb-8.0.38-16
```

The workflow downloads `percona-server-mongodb` at the tag of the same name, applies the patch, builds, then pushes the image tags above and creates the GitHub release. Moving to a new Percona version is just a new tag. If the patch no longer applies, update `psmdb_no_avx_patch.diff` first.

You can also start a build from the Actions tab (`workflow_dispatch`) with the version, with or without the `psmdb-` prefix.

### How long builds survive

A full psmdb build takes longer than the 6 hour GitHub Actions job limit on a standard runner, so the pipeline is resumable:

1. Bazel runs inside a builder container. Its disk cache, repository cache and output base are bind-mounted from `/mnt` (the runner's large disk).
2. Bazel is stopped after `BUILD_TIMEOUT_MIN` (290 min), leaving time to upload the cache before the job limit.
3. The cache is uploaded to GHCR at `ghcr.io/<owner>/psmdb-no-avx/bazel-cache` after every run, including failed and timed-out ones. Only the entries **added by that run** are uploaded (a delta, zstd level 1, split into 2 GiB parts), tagged `<version>.<run id>`. A run that added nothing uploads nothing.
4. A run restores every delta of its version in order. A new Percona version with no cache of its own is seeded from the newest other version's chain, and its first delta is a full snapshot so its chain stays complete. Unchanged third-party objects are reused across versions.
5. If the build timed out, the workflow dispatches itself again (up to `MAX_ATTEMPTS`, default 6) and continues from the cache.
6. When Bazel finishes, the runtime image is pushed and the release created.

The builder image layers (sources, patch, Bazelisk) are cached in GHCR at `.../builder-cache:<version>`.

Not done on purpose: splitting the build across parallel jobs. The `mongod` dependency graph has about 1300 libraries but a dependency depth above 100 with only a few wide levels, so shards would mostly rebuild each other's dependencies or need many sequential stages that each pay a cache transfer. A larger runner (`RUNNER_LABEL`) or a shared remote Bazel cache would be the way to go faster.

Tuning: set the repository variable `RUNNER_LABEL` to a larger runner; set `NUM_JOBS` in the workflow `env` to limit Bazel parallelism if you hit memory limits. Old deltas are never deleted automatically; prune old tags of the `bazel-cache` package if storage matters.

## Building locally

```bash
VERSION=8.0.38-16
docker build --target builder --build-arg PSMDB_VERSION=$VERSION -t psmdb-builder .
mkdir -p bazel-cache out
docker run --rm --init -v "$PWD/bazel-cache:/bazel-cache" -v "$PWD/out:/out" psmdb-builder
docker build --target runtime --build-arg PSMDB_VERSION=$VERSION -t psmdb-no-avx:$VERSION .
```

Add `-e BUILD_TIMEOUT=300m` or `-e NUM_JOBS=4` to the `docker run` if needed. Re-running the same `docker run` after an interruption resumes from `bazel-cache`. Plan for 16 GB+ RAM and 100 GB+ free disk.

## License

MongoDB / Percona Server for MongoDB are licensed under SSPL-1.0 (Percona's sources under their respective licences). See `LICENSE` for this repository.
