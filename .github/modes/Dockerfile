# What run.sh builds and tests in: the compilers and LLVM the checkout pins, for all three modes.
# image.sh gives the build arguments, read from the files that pin them.
ARG BASE
ARG LIVE_COMPILER
ARG SUSPEND_COMPILER

FROM ${LIVE_COMPILER} AS live
FROM ${SUSPEND_COMPILER} AS suspend

FROM ${BASE}
ARG BLOOD_VERSION
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git jq libc6-dev libgcc-13-dev libnss3-tools lld xz-utils
COPY llvm.sh /tmp/llvm.sh
# Rootless Podman 3.4's tar cannot change the mode of a folder or a link. With no owner or
# permission restored it has none to change; the chmod takes back what the umask leaves open.
RUN umask 000 && export TAR_OPTIONS='--no-same-owner --no-same-permissions' && \
    sh /tmp/llvm.sh /opt/llvm && chmod -R go-w /opt/llvm
RUN umask 000 && mkdir /opt/blood && \
    curl -sSfL "https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION/blood-$BLOOD_VERSION-linux-x86_64.tar.gz" | \
    tar -xz --no-same-owner --no-same-permissions -C /opt/blood && chmod -R go-w /opt/blood
COPY --from=live /opt/blood-suspend /opt/blood-live
COPY --from=suspend /opt/blood-suspend /opt/blood-suspend
ENV PATH=/opt/blood:/opt/llvm/bin:$PATH
ENV BLOOD_TOOLCHAIN=local
