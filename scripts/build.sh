#!/usr/bin/env bash
# Compile mongod + mongos inside the builder image.
#   /bazel-cache  persistent Bazel disk + repository cache (bind-mounted by CI)
#   /out          receives mongod and mongos on success
# Env: BUILD_TIMEOUT (e.g. 290m, optional), NUM_JOBS (optional)
# Exit codes: 0 done, 124/137 build hit BUILD_TIMEOUT (cache is valid, run again), other = failure.
set -euo pipefail

cd /src
export PATH="$HOME/.local/bin:$PATH"

args=(bazel build --config=psmdb_opt_release
    "--define=MONGO_VERSION=${PSMDB_VERSION}"
    --disk_cache=/bazel-cache/disk
    --repository_cache=/bazel-cache/repo)
if [ -n "${NUM_JOBS:-}" ] && [ "${NUM_JOBS}" -gt 0 ]; then
    args+=("--jobs=${NUM_JOBS}")
fi
args+=(install-mongod install-mongos)

if [ -n "${BUILD_TIMEOUT:-}" ]; then
    # SIGINT lets Bazel stop cleanly; finished actions are already in the disk cache.
    timeout -s INT -k 300 "${BUILD_TIMEOUT}" "${args[@]}"
else
    "${args[@]}"
fi

mkdir -p /out
for b in mongod mongos; do
    src="$(find -L bazel-bin -maxdepth 4 -type f -path "*/bin/$b" | head -n1)"
    test -n "$src"
    cp -L "$src" "/out/$b"
    strip --strip-debug "/out/$b"
    # Must start on a CPU without AVX: catches AVX code from prebuilt static libraries, which -march misses.
    qemu-x86_64 -cpu Nehalem "/out/$b" --version > /dev/null
done
