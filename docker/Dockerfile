ARG BASE_IMAGE=ubuntu:24.04
FROM ${BASE_IMAGE}

ENV DEBIAN_FRONTEND=noninteractive \
    LIBGUESTFS_BACKEND=direct \
    LIBGUESTFS_BACKEND_SETTINGS=force_tcg

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        ipxe-qemu \
        isc-dhcp-client \
        libguestfs-tools \
        linux-image-virtual \
        qemu-utils \
        zstd \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /workspace
