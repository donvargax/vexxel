# One image: the Vexxel server with the live way, the Blood compiler that makes state machines and what
# it needs, Devour beside it (collector and read API), and the sample apps.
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

# The stock compiler workspace.blood pins, so a new pin needs no change here.
FROM llvm AS toolchain
RUN apt-get update && apt-get install -y --no-install-recommends curl git
COPY workspace.blood ./
RUN version=$(sed -n 's/^ *toolchain: *"\([^"]*\)".*/\1/p' workspace.blood) && mkdir /opt/blood && \
    curl -sSfL "https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-linux-x86_64.tar.gz" | tar -xz -C /opt/blood

# The compiler that makes state machines and has the live way's commands: the `suspend` branch of
# github.com/donvargax/blood, published by its commit. native/compiler.sh builds the same from source.
FROM ghcr.io/donvargax/blood-suspend:467d0cdbca0228ca41e3e22d305bea4a467859d2@sha256:571ef735a2532cb2de24c53adf0453a38bceed59b9aa3132b9014d07681fe1e9 AS suspend

# What native apps need beside it: a few seconds, so any change to native/ may build it again.
FROM toolchain AS compiler
COPY --from=suspend /opt/blood-suspend /opt/blood-suspend
COPY native /src/native
RUN COMPILER=/opt/blood-suspend sh /src/native/build.sh /opt/vexxel/compiler

# What `--procs` needs: the stock toolchain and its release's source, patched. It builds each app
# that runs as a child process of the server.
FROM toolchain AS procs
COPY native/procs.sh /src/native/
COPY native/packages-procs /src/native/packages-procs
RUN version=$(sed -n 's/^ *toolchain: *"\([^"]*\)".*/\1/p' workspace.blood) && mkdir /src/blood && \
    curl -sSfL "https://github.com/anomalyco/blood/archive/refs/tags/v$version.tar.gz" | \
        tar -xz -C /src/blood --strip-components=1 "blood-$version/std" "blood-$version/pkg" "blood-$version/package.blood" && \
    STOCK=/opt/blood BLOOD_SRC=/src/blood sh /src/native/procs.sh /opt/vexxel/procs

FROM toolchain AS build
ENV PATH=/opt/blood:$PATH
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
COPY --from=procs /opt/vexxel/procs /opt/vexxel/procs
COPY --from=suspend /opt/blood-suspend/LICENSE /opt/blood-suspend/LICENSE-suspend \
    /opt/blood-suspend/THIRD-PARTY-NOTICES.md /opt/blood-suspend/UNICODE-LICENSE.txt /opt/vexxel/compiler/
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
