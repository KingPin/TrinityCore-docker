# syntax=docker/dockerfile:1
ARG TC_REPO=https://github.com/TrinityCore/TrinityCore.git
ARG TC_BRANCH=3.3.5

FROM debian:13 AS build
ARG TC_REPO
ARG TC_BRANCH
ARG TC_REF
ARG TC_REVISION=""
ARG BUILD_JOBS=""
# TrinityCore uses precompiled headers; ccache caches them only with this sloppiness.
ENV DEBIAN_FRONTEND=noninteractive CCACHE_DIR=/ccache CCACHE_MAXSIZE=1G \
    CCACHE_SLOPPINESS=pch_defines,time_macros,include_file_mtime,include_file_ctime
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential cmake ccache git 7zip curl jq ca-certificates \
      libboost-all-dev libssl-dev libmariadb-dev libreadline-dev libbz2-dev zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

RUN test -n "$TC_REF" || { echo "Set --build-arg TC_REF=<sha, tag or branch>." >&2; exit 1; }
RUN git clone --branch "$TC_BRANCH" --single-branch "$TC_REPO" /src \
    && git -C /src checkout "$TC_REF" \
    && mkdir -p /opt/trinitycore/bin \
    && git -C /src log -1 --format='%H %ct' > /opt/trinitycore/REVISION
RUN if [ -n "$TC_REVISION" ] && [ "$TC_REVISION" != "$(git -C /src rev-parse HEAD)" ]; then \
      echo "TC_REVISION $TC_REVISION does not match checked-out $(git -C /src rev-parse HEAD). Fix the build arguments." >&2; exit 1; fi

# TDB: find the release asset, patch the filename compiled into the updater, download the SQL.
# RUN uses dash (no pipefail), so curl and jq run as separate steps to report each failure.
RUN --mount=type=secret,id=github_token \
    set -eu; \
    cd /src; \
    TDB_TAG=$(git describe --tags --abbrev=0 --match 'TDB335.*') \
      || { echo "No TDB335.* tag is reachable from TC_REF $TC_REF on branch $TC_BRANCH. Set TC_BRANCH/TC_REF to a 3.3.5 ref." >&2; exit 1; }; \
    API="https://api.github.com/repos/TrinityCore/TrinityCore/releases/tags/$TDB_TAG"; \
    AUTH=""; [ -s /run/secrets/github_token ] && AUTH="Authorization: Bearer $(cat /run/secrets/github_token)"; \
    JSON=$(curl -fsSL ${AUTH:+-H "$AUTH"} "$API") \
      || { echo "Cannot read $API. Check the network or pass a github_token secret." >&2; exit 1; }; \
    ASSET=$(printf '%s' "$JSON" | jq -r '[.assets[].name | select(test("^TDB_full_world_.*\\.7z$"))][0] // empty') \
      || { echo "Unexpected response from $API." >&2; exit 1; }; \
    [ -n "$ASSET" ] || { echo "No TDB_full_world_*.7z asset at $API." >&2; exit 1; }; \
    URL="https://github.com/TrinityCore/TrinityCore/releases/download/$TDB_TAG/$ASSET"; \
    SQL="${ASSET%.7z}.sql"; \
    sed -i -E "s|(#define DATABASE_FULL_DATABASE +)\"[^\"]*\"|\1\"$SQL\"|" revision_data.h.in.cmake; \
    grep -q "DATABASE_FULL_DATABASE .*\"$SQL\"" revision_data.h.in.cmake \
      || { echo "Cannot patch DATABASE_FULL_DATABASE in revision_data.h.in.cmake." >&2; exit 1; }; \
    mkdir /tdb && curl -fsSL -o "/tdb/$ASSET" "$URL" \
      || { echo "Cannot download $URL." >&2; exit 1; }; \
    7z x -y -o/tdb "/tdb/$ASSET" >/dev/null \
      || { echo "Cannot extract $URL." >&2; exit 1; }; \
    cp "/tdb/$SQL" /opt/trinitycore/bin/ \
      || { echo "Archive from $URL has no $SQL." >&2; exit 1; }

RUN --mount=type=cache,target=/ccache \
    cmake -S /src -B /build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/trinitycore \
      -DMYSQL_INCLUDE_DIR=/usr/include/mariadb -DMYSQL_LIBRARY=/usr/lib/$(dpkg-architecture -qDEB_HOST_MULTIARCH)/libmariadb.so \
      -DSERVERS=1 -DTOOLS=1 -DSCRIPTS=static -DWITH_WARNINGS=0 \
      -DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
    && cmake --build /build -j"${BUILD_JOBS:-$(nproc)}" \
    && cmake --install /build \
    && ccache -s \
    && find /opt/trinitycore/bin -type f -perm -u+x -exec strip {} + \
    && cp -r /src/sql /opt/trinitycore/sql

COPY docker/tc-account.c /tmp/tc-account.c
RUN cc -O2 -o /opt/trinitycore/bin/tc-account /tmp/tc-account.c -lcrypto && strip /opt/trinitycore/bin/tc-account

FROM debian:13-slim
ARG TC_REPO
ARG TC_BRANCH
ARG TC_REVISION=""
ARG TC_REVISION_DATE=""
ARG IMAGE_VERSION=""
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      mariadb-client libmariadb3 libssl3t64 libreadline8t64 libbz2-1.0 zlib1g ca-certificates \
      libboost-filesystem1.83.0 libboost-program-options1.83.0 libboost-iostreams1.83.0 \
      libboost-locale1.83.0 libboost-regex1.83.0 libboost-thread1.83.0 libboost-system1.83.0 \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /opt/trinitycore /opt/trinitycore
RUN for f in /opt/trinitycore/etc/*.conf.dist; do cp "$f" "${f%.dist}"; done \
    && groupadd -g 1000 trinity && useradd -u 1000 -g 1000 -M -s /usr/sbin/nologin trinity \
    && mkdir /data /logs /backups /wow
LABEL org.opencontainers.image.revision="$TC_REVISION" \
      org.opencontainers.image.source="https://github.com/KingPin/TrinityCore-docker" \
      org.opencontainers.image.version="$IMAGE_VERSION" \
      org.opencontainers.image.licenses="GPL-2.0-only" \
      io.github.kingpin.trinitycore.upstream.source="https://github.com/TrinityCore/TrinityCore" \
      io.github.kingpin.trinitycore.upstream.branch="$TC_BRANCH" \
      io.github.kingpin.trinitycore.upstream.date="$TC_REVISION_DATE"
ENV PATH=/opt/trinitycore/bin:$PATH
WORKDIR /opt/trinitycore/bin
COPY docker/*.sh /usr/local/bin/
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
