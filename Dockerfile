# Percona Server for MongoDB (psmdb) built without AVX.
#
# Two stages:
#   builder  - Debian + build deps + psmdb sources + no-AVX patch. Running it compiles
#              mongod/mongos with Bazel and writes them to /out. It is run by CI as a
#              container (not as a RUN step) so the Bazel cache can live outside the image
#              and survive a build timeout.
#   runtime  - slim image that only copies the compiled binaries from ./out.

FROM debian:12 AS builder

RUN apt-get update -y && apt-get install -y \
        build-essential \
        libcurl4-openssl-dev \
        libexpat1-dev \
        libkrb5-dev \
        libldap2-dev \
        liblzma-dev \
        libncurses6 \
        libsasl2-dev \
        libssl-dev \
        libstdc++-12-dev \
        python-dev-is-python3 \
        python3-pip \
        python3-venv \
        patchelf \
        curl \
        git \
        pkg-config \
        qemu-user \
    && rm -rf /var/lib/apt/lists/*

# Percona release as <mongo version>-<percona release>, e.g. 8.0.38-16 (git tag psmdb-8.0.38-16)
ARG PSMDB_VERSION=8.0.38-16
ENV PSMDB_VERSION=${PSMDB_VERSION}

RUN mkdir /src && \
    curl -fsSL -o /tmp/psmdb.tar.gz "https://github.com/percona/percona-server-mongodb/archive/refs/tags/psmdb-${PSMDB_VERSION}.tar.gz" && \
    tar xaf /tmp/psmdb.tar.gz --strip-components=1 -C /src && \
    rm /tmp/psmdb.tar.gz

WORKDIR /src

# No-AVX patch (see psmdb_no_avx_patch.diff):
# 1. toolchain: -march=sandybridge -> -march=nehalem
# 2. mozjs: drop -mavx2 / SIMD_avx2.cpp
# 3. aws-sdk-cpp: drop -mavx*, AVX2/AVX512/CLMUL intrinsics
COPY psmdb_no_avx_patch.diff /psmdb_no_avx_patch.diff
RUN patch -p1 < /psmdb_no_avx_patch.diff

# libstdc++: MongoDB's prebuilt toolchain (GCC 11.3) ships a libstdc++.a compiled with AVX and links it
# statically, so mongod dies at startup whatever -march says. Put Debian's baseline x86-64 libstdc++
# (GCC 12, compatible with the 11.3 headers) first in the toolchain's -L list; both ship only the .a.
RUN mkdir -p /opt/stdcxx && \
    cp "$(g++ -print-file-name=libstdc++.a)" "$(g++ -print-file-name=libsupc++.a)" /opt/stdcxx/ && \
    sed -i 's|^COMMON_LINK_FLAGS = |COMMON_LINK_FLAGS = ["/opt/stdcxx"] + |' \
        bazel/toolchains/cc/mongo_linux/mongo_toolchain_flags_v4.bzl && \
    grep -c '^COMMON_LINK_FLAGS = \["/opt/stdcxx"\]' bazel/toolchains/cc/mongo_linux/mongo_toolchain_flags_v4.bzl

# Bazel's execroot links src -> /src and the Mongo GCC resolves mlib/user-check.h to that real
# path, which Bazel rejects (absolute path inclusion). Declare the workspace root as a builtin
# include dir so the check accepts it.
RUN for f in bazel/toolchains/cc/mongo_linux/mongo_toolchain_flags_v4.bzl \
             bazel/toolchains/cc/mongo_linux/mongo_toolchain_flags_v5.bzl; do \
        if [ -f "$f" ]; then \
            sed -i "0,/^    \"\/usr\/include\",\$/s##&\n    \"$(pwd)\",#" "$f"; \
        fi; \
    done && \
    grep -c "\"$(pwd)\"" bazel/toolchains/cc/mongo_linux/mongo_toolchain_flags_v4.bzl

# Install Bazelisk and pre-fetch the pinned Bazel so it is baked into the image layer.
RUN python3 buildscripts/install_bazel.py && \
    export PATH="$HOME/.local/bin:$PATH" && bazel --version

COPY scripts/build.sh /usr/local/bin/build.sh
RUN chmod +x /usr/local/bin/build.sh

VOLUME ["/bazel-cache", "/out"]
ENTRYPOINT ["/usr/local/bin/build.sh"]

# ---------------------------------------------------------------------------------------------
FROM debian:12-slim AS runtime

ARG PSMDB_VERSION
LABEL org.opencontainers.image.description="Percona Server for MongoDB ${PSMDB_VERSION} compiled without AVX/AVX2 CPU requirements"
LABEL org.opencontainers.image.licenses=SSPL-1.0

RUN apt-get update -y && \
    apt-get install -y --no-install-recommends \
        libcurl4 \
        libssl3 \
        liblzma5 \
        libexpat1 \
        libsasl2-2 \
        libldap-2.5-0 \
        libgssapi-krb5-2 \
        ca-certificates \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

COPY out/mongod out/mongos /usr/local/bin/

RUN groupadd -r mongodb --gid=999 && \
    useradd -r -g mongodb --uid=999 mongodb && \
    mkdir -p /data/db /data/configdb && \
    chmod -R 750 /data && \
    chown -R 999:999 /data

VOLUME ["/data/db", "/data/configdb"]
EXPOSE 27017
USER mongodb
ENTRYPOINT ["/usr/local/bin/mongod"]
CMD ["--bind_ip_all"]
