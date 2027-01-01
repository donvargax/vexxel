# One image: the Vexxel server with the live way, the Blood compiler it works with, Devour beside it
# (collector and read API), and the sample apps.
# The image that holds the compiler; see `live-compiler` below. A `FROM` sees only what is declared
# before the first one.
ARG LIVE_COMPILER=ghcr.io/donvargax/blood-live-edit:b088780f5c055c14f16cb7c603fce3cd6aeca95d@sha256:c0c58b91701c91ae6ec6abfd14e0a9a79543341b91ac8bd738fa1de859470411
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS base
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libc6-dev libgcc-13-dev && \
    rm -rf /var/lib/apt/lists/*

# The clang and lld the server and the compiler build apps with, and no other.
FROM base AS llvm-download
RUN apt-get update && apt-get install -y --no-install-recommends curl xz-utils
COPY native/llvm.sh /src/native/
RUN sh /src/native/llvm.sh /opt/llvm

FROM base AS llvm
COPY --from=llvm-download /opt/llvm /opt/llvm
ENV PATH=/opt/llvm/bin:$PATH

# The one compiler: it builds the server, checks and tries the live way's edits, and builds each
# native app. An image with it under /opt/blood-suspend: `blood`, `share`, `std-store`, `src`,
# `v1/pkgs/native` and its licenses. It is the `live-edit` branch of github.com/donvargax/blood,
# published by its commit, and workspace.blood pins the Blood version it forks. LIVE_COMPILER above
# names it; `--build-arg LIVE_COMPILER=IMAGE` takes another with the same layout.
FROM ${LIVE_COMPILER} AS live-compiler

# It, with what a build needs beside LLVM.
FROM llvm AS toolchain
RUN apt-get update && apt-get install -y --no-install-recommends curl git
COPY --from=live-compiler /opt/blood-suspend /opt/blood-live

# What the server is given: the compiler with its packages patched for apps that run as processes.
FROM toolchain AS compiler
COPY native/procs.sh /src/native/
COPY native/packages-procs /src/native/packages-procs
RUN COMPILER=/opt/blood-live sh /src/native/procs.sh /opt/vexxel/compiler

FROM toolchain AS build
ENV PATH=/opt/blood-live:$PATH
WORKDIR /src
COPY . .
RUN mkdir /out && blood pkg fetch && \
    sh live/workspace.sh /tmp/live pkg fetch && \
    sh live/workspace.sh /tmp/live build live.main --release -o /out/vexxeld
RUN cd examples/hello && BLOOD_CPU=-mno-simd128 blood build hello.main --target wasm32-wasip1 -o /out/hello.wasm
RUN curl -sSfL -o /out/devour https://github.com/fahmiirsyadk/devour/releases/download/v0.1.3/devour-linux-x86_64 && \
    chmod +x /out/devour && \
    curl -sSfL -o /out/devour.LICENSE https://raw.githubusercontent.com/fahmiirsyadk/devour/v0.1.3/LICENSE

# The live way's scenarios, both ways, with the compiler the image ships. A failure stops the build.
FROM build AS live-test
COPY --from=compiler /opt/vexxel /opt/vexxel
RUN sh live/test.sh /tmp/live-test /opt/vexxel/compiler/blood && touch /out/live-tests-passed

FROM llvm
COPY --from=compiler /opt/vexxel /opt/vexxel
COPY --from=build /out/vexxeld /out/devour /usr/local/bin/
COPY --from=build /out/hello.wasm /out/devour.LICENSE /src/LICENSE /usr/share/vexxel/
COPY live/examples/greet /usr/share/vexxel/greet
COPY examples/processes /usr/share/vexxel/processes
# From the test stage, so that no image is made without it.
COPY --from=live-test /out/live-tests-passed /usr/share/vexxel/
COPY docker/entrypoint.sh /usr/local/bin/vexxel-entrypoint
# The server and Devour run as this user, not root. A new named volume takes /data's owner from here.
# The chmod: a checkout made under a strict umask would leave these readable by root alone.
RUN chmod 755 /usr/local/bin/vexxel-entrypoint && chmod -R a+rX /usr/share/vexxel && \
    mkdir /data && chown 10001:10001 /data
USER 10001:10001
VOLUME /data
EXPOSE 443 8080 8081
ENTRYPOINT ["vexxel-entrypoint"]
