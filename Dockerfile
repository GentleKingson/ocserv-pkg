ARG IMAGE=debian:bookworm
FROM ${IMAGE}
ENV DEBIAN_FRONTEND=noninteractive
WORKDIR /build
COPY debian/control debian/control
RUN apt-get update && apt-get install -y --no-install-recommends build-essential ca-certificates curl \
    && apt-get build-dep -y --no-install-recommends ./
COPY debian debian
COPY VERSION scripts/build.sh ./
CMD ["bash", "build.sh"]
