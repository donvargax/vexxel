# One image: the Vexxel server, Devour beside it (collector and read API), and the built sample app.
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 AS build
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates clang curl git lld
WORKDIR /src
# The compiler workspace.blood pins, so a new pin needs no change here.
COPY workspace.blood ./
RUN version=$(sed -n 's/^ *toolchain: *"\([^"]*\)".*/\1/p' workspace.blood) && mkdir /opt/blood && \
    curl -sSfL "https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-linux-x86_64.tar.gz" | tar -xz -C /opt/blood
ENV PATH=/opt/blood:$PATH
COPY . .
RUN mkdir /out && blood pkg fetch && blood build vexxeld.main --release -o /out/vexxeld
RUN cd examples/hello && BLOOD_CPU=-mno-simd128 blood build hello.main --target wasm32-wasip1 -o /out/hello.wasm
RUN curl -sSfL -o /out/devour https://github.com/fahmiirsyadk/devour/releases/download/v0.1.3/devour-linux-x86_64 && \
    chmod +x /out/devour

FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09
COPY --from=build /out/vexxeld /out/devour /usr/local/bin/
COPY --from=build /out/hello.wasm /usr/share/vexxel/
COPY docker/entrypoint.sh /usr/local/bin/vexxel-entrypoint
# The server and Devour run as this user, not root. A new named volume takes /data's owner from here.
# The chmod: a checkout made under a strict umask would leave the script readable by root alone.
RUN chmod 755 /usr/local/bin/vexxel-entrypoint && mkdir /data && chown 10001:10001 /data
USER 10001:10001
VOLUME /data
EXPOSE 8080 8081
ENTRYPOINT ["vexxel-entrypoint"]
