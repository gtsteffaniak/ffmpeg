#!/bin/bash
# Extract ffmpeg/ffprobe from a Linux Docker image and package as tar.gz.
set -euo pipefail

IMAGE="${1:?Docker image reference required}"
VERSION="${2:?Version required (e.g. 8.1.1)}"
ARCH="${3:?Architecture required (amd64 or arm64)}"
VARIANT="${4:-}"  # empty = full build, "decode" = decode-only
# Optional: PLATFORM=linux/amd64 to pull a single arch from a multi-arch manifest tag.
PLATFORM="${PLATFORM:-}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

OUTPUT_DIR="${OUTPUT_DIR:-./release-artifacts}"
mkdir -p "${OUTPUT_DIR}"
OUTPUT_DIR="$(cd "${OUTPUT_DIR}" && pwd)"

NAME_PREFIX="ffmpeg"
if [ "${VARIANT}" = "decode" ]; then
    NAME_PREFIX="ffmpeg-decode"
fi

BASENAME="${NAME_PREFIX}-${VERSION}-linux-${ARCH}"
WORKDIR="$(mktemp -d)"
CONTAINER="ffmpeg-pkg-$$"

cleanup() {
    docker rm -f "${CONTAINER}" >/dev/null 2>&1 || true
    rm -rf "${WORKDIR}"
}
trap cleanup EXIT

echo "Pulling ${IMAGE}${PLATFORM:+ (platform ${PLATFORM})}"
if [ -n "${PLATFORM}" ]; then
    docker pull --platform "${PLATFORM}" "${IMAGE}"
else
    docker pull "${IMAGE}"
fi

# Copy the binaries straight out of the pulled image. The image is never run,
# so this works for any platform on any host.
#
# This used to build docker/dockerfile.alpine from SOURCE_IMAGE and copy the
# binaries out of that. The build had no --platform, so on the amd64 release
# runner BuildKit resolved the multi-arch SOURCE_IMAGE for amd64, and the
# linux-arm64 tarballs contained the x86-64 binaries.
echo "Extracting binaries"
CREATE_ARGS=()
if [ -n "${PLATFORM}" ]; then
    CREATE_ARGS=(--platform "${PLATFORM}")
fi
docker create --name "${CONTAINER}" "${CREATE_ARGS[@]}" "${IMAGE}" >/dev/null
docker cp "${CONTAINER}:/ffmpeg" "${WORKDIR}/ffmpeg"
docker cp "${CONTAINER}:/ffprobe" "${WORKDIR}/ffprobe"
docker rm "${CONTAINER}" >/dev/null
CONTAINER=""

chmod +x "${WORKDIR}/ffmpeg" "${WORKDIR}/ffprobe"

# Fail if an extracted binary is not built for the requested architecture.
expected_machine=62 # x86-64
expected_name="x86-64"
if [ "${ARCH}" = "arm64" ]; then
    expected_machine=183 # aarch64
    expected_name="aarch64"
fi
for bin in ffmpeg ffprobe; do
    hex=$(od -An -tx1 -j18 -N2 "${WORKDIR}/${bin}" | tr -d ' \n')
    machine=$((16#${hex:2:2}${hex:0:2}))
    if [ "${machine}" != "${expected_machine}" ]; then
        echo "ERROR: ${bin} extracted from ${IMAGE}${PLATFORM:+ (platform ${PLATFORM})} for linux-${ARCH} has ELF e_machine ${machine}, expected ${expected_machine} (${expected_name})" >&2
        exit 1
    fi
done

# Never overwrite a tarball another packaging run already wrote.
OUT="${OUTPUT_DIR}/${BASENAME}.tar.gz"
if [ -e "${OUT}" ]; then
    echo "ERROR: ${OUT} already exists; refusing to overwrite it" >&2
    exit 1
fi
tar -czf "${OUT}" -C "${WORKDIR}" ffmpeg ffprobe

echo "Created ${OUT}"
