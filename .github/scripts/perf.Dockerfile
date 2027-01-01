# What perf.sh builds and measures in: the compilers and LLVM that one checkout pins, and wrk.
# perf.sh reads the four build arguments from that checkout.
ARG BASE
ARG LIVE_COMPILER
ARG SUSPEND_COMPILER

FROM ${LIVE_COMPILER} AS live
FROM ${SUSPEND_COMPILER} AS suspend

FROM ${BASE}
ARG BLOOD_VERSION
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git jq libc6-dev libgcc-13-dev wrk xz-utils
COPY llvm.sh /tmp/llvm.sh
RUN sh /tmp/llvm.sh /opt/llvm
RUN mkdir /opt/blood && curl -sSfL "https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION/blood-$BLOOD_VERSION-linux-x86_64.tar.gz" | tar -xz -C /opt/blood
COPY --from=live /opt/blood-suspend /opt/blood-live
COPY --from=suspend /opt/blood-suspend /opt/blood-suspend
ENV PATH=/opt/blood:/opt/llvm/bin:$PATH
ENV BLOOD_TOOLCHAIN=local
