# syntax=docker/dockerfile:1.7
#
# Image for illsample, consumed by GoReleaser dockers_v2.
#
# GoReleaser pre-builds the illsample binary for every target platform
# and lays it out under linux/<arch>/illsample in the build context.
# This Dockerfile does the final COPY; it does not build Go code
# itself (see the goreleaser warning "Don't build binaries in your
# Dockerfile" for why we avoid that).
#
# Runtime base: gcr.io/distroless/static:nonroot — no shell, no package
# manager, runs as uid 65532. The binary is statically linked
# (CGO_ENABLED=0 in the goreleaser build), so no libc is needed.
#
# Multi-arch notes:
#   - $TARGETARCH is the per-arch identifier (amd64 / arm64) used to
#     pick the matching binary out of the build context.
#   - The base image is a manifest list, so buildx pulls the right arch
#     variant automatically.
FROM gcr.io/distroless/static:nonroot

ARG TARGETARCH
COPY linux/${TARGETARCH}/illsample /usr/local/bin/illsample

# The GPL requires the license text to travel with the work. GoReleaser
# adds LICENSE to the build context (see extra_files in .goreleaser.yml).
COPY LICENSE /usr/share/doc/illsample/LICENSE

USER nonroot:nonroot

# OCI exec form so the binary gets argv[0] rather than "sh -c".
ENTRYPOINT ["/usr/local/bin/illsample"]
CMD ["help"]
