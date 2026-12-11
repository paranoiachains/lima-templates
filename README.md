# Lima base templates

Terminal Linux VM templates and images for (primarily) MacOS host.

## Building images

The base image is built first. The red image is then built from the base image,
so it inherits the base toolchain and adds the pentest stack.

CI (`.github/workflows/build-image.yml`) builds both types for `amd64` and
`arm64` and uploads the images directly to S3-compatible storage.

Uploaded assets per architecture:

- `image-base-<arch>.img.zst` / `image-base-<arch>.qcow2`
- `image-red-<arch>.img.zst` / `image-red-<arch>.qcow2`
