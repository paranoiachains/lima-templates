ARG BASE_IMAGE=ubuntu:24.04
FROM ${BASE_IMAGE}

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        libguestfs-tools \
        linux-image-virtual \
        qemu-utils \
        zstd \
        ipxe-qemu \
        isc-dhcp-client \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /workspace
