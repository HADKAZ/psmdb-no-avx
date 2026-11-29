# psmdb-no-avx

[Percona Server for MongoDB](https://github.com/percona/percona-server-mongodb) (psmdb) compiled **without AVX/AVX2**, for CPUs and virtual machines that do not expose AVX (pre-2011 CPUs, some hypervisors, some low-power SoCs). Stock MongoDB 5.0+ and Percona builds crash with `Illegal instruction` on those machines.

The repository contains:

- `psmdb_no_avx_patch.diff` - the patch applied to the psmdb sources:
  - toolchain `-march=sandybridge` becomes `-march=nehalem`
  - mozjs: AVX2 flags and `SIMD_avx2.cpp` removed
  - aws-sdk-cpp / aws-c-common: AVX, AVX2, AVX512 and CLMUL code paths removed
- `Dockerfile` and `scripts/build.sh` - Bazel build of `mongod` and `mongos`, and a slim runtime image. The build links Debian's libstdc++ instead of the AVX-compiled static one in MongoDB's toolchain, and fails unless both binaries start on an emulated Nehalem CPU (QEMU)
- `.github/workflows/build.yml` - the build and release pipeline

Requires an x86-64 CPU with SSE4.2 (Intel Nehalem / 2008 or newer, AMD Bulldozer / 2011 or newer).

## Pull the images

Images are published to GitHub Container Registry from [HADKAZ/psmdb-no-avx](https://github.com/HADKAZ/psmdb-no-avx):

```bash
docker pull ghcr.io/hadkaz/psmdb-no-avx:8.0.38-16   # exact Percona release
docker pull ghcr.io/hadkaz/psmdb-no-avx:8.0.38      # latest release of that MongoDB version
docker pull ghcr.io/hadkaz/psmdb-no-avx:8.0         # latest 8.0.x
docker pull ghcr.io/hadkaz/psmdb-no-avx:8           # latest 8.x
docker pull ghcr.io/hadkaz/psmdb-no-avx:latest      # most recently built release
```

Run it:

```bash
docker run -d --name mongodb -p 27017:27017 \
  -v mongodb-data:/data/db \
  ghcr.io/hadkaz/psmdb-no-avx:8.0.38-16
```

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
