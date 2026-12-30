# One image: the Vexxel server with the live way, our patched Blood compiler and what it needs,
# Devour beside it (collector and read API), and the sample apps.
# The clang and lld the server and the compiler build apps with, and no other: the pass in
# native/compiler is loaded into lld, so both must be the LLVM it was built with.
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS llvm
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates clang-20 lld-20 libc6-dev && \
    rm -rf /var/lib/apt/lists/*
ENV PATH=/usr/lib/llvm-20/bin:$PATH

# The stock compiler workspace.blood pins, so a new pin needs no change here.
FROM llvm AS toolchain
RUN apt-get update && apt-get install -y --no-install-recommends curl git
COPY workspace.blood ./
RUN version=$(sed -n 's/^ *toolchain: *"\([^"]*\)".*/\1/p' workspace.blood) && mkdir /opt/blood && \
    curl -sSfL "https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-linux-x86_64.tar.gz" | tar -xz -C /opt/blood

# The patched compiler: Blood v0.0.25 with the patches of live/compiler and native/compiler. About
# 8 GiB of memory at the peak. Only a change to those folders builds it again.
FROM toolchain AS compiler
RUN apt-get update && apt-get install -y --no-install-recommends g++ llvm-20-dev
RUN git init -q /src/blood && cd /src/blood && \
    git fetch -q --depth 1 https://github.com/anomalyco/blood 427981f4d5a53da52eaa1f70b75170bd23c2de46 && \
    git checkout -q FETCH_HEAD
COPY live/compiler /patches/live
COPY native /patches/native
RUN sh /patches/live/apply.sh /src/blood && \
    BLOOD_SRC=/src/blood STOCK=/opt/blood sh /patches/native/build.sh /opt/vexxel/compiler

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
COPY --from=toolchain /opt/blood/LICENSE /opt/blood/THIRD-PARTY-NOTICES.md /opt/blood/UNICODE-LICENSE.txt /opt/vexxel/compiler/
COPY --from=build /out/vexxeld /out/devour /usr/local/bin/
COPY --from=build /out/hello.wasm /out/devour.LICENSE /src/LICENSE /usr/share/vexxel/
COPY live/examples/greet /usr/share/vexxel/greet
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
