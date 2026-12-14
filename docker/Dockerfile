ARG BASE_IMAGE=ubuntu:24.04
ARG HTTP_PROXY
ARG HTTPS_PROXY
ARG NO_PROXY
FROM ${BASE_IMAGE}

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        cloud-guest-utils \
        curl \
        e2fsprogs \
        git \
        qemu-utils \
        util-linux \
        zstd \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /workspace
