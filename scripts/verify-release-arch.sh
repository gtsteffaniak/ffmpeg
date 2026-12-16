#!/bin/bash
# Verify that every Linux release tarball holds ffmpeg and ffprobe built for
# the architecture in its file name, and that the amd64 and arm64 tarballs of
# each variant are different files.
#
# Usage: scripts/verify-release-arch.sh [release-artifacts-dir] [version]
# Without a version, every ffmpeg[-decode]-<version>-linux-<arch>.tar.gz in the
# directory is checked. Exits non-zero with a clear message on any mismatch.
set -euo pipefail

DIR="${1:-./release-artifacts}"
VERSION="${2:-}"

# elf_machine prints the ELF e_machine of a 64-bit little-endian ELF file.
elf_machine() {
	local hex
	hex=$(od -An -tx1 -j18 -N2 "$1" 2>/dev/null | tr -d ' \n')
	if [[ ${#hex} -ne 4 ]]; then
		echo ""
		return 0
	fi
	printf '%d\n' "$((16#${hex:2:2}${hex:0:2}))"
}

machine_name() {
	case "$1" in
	62) echo "x86-64" ;;
	183) echo "aarch64" ;;
	"") echo "not an ELF binary" ;;
	*) echo "ELF e_machine $1" ;;
	esac
}

expected_machine() {
	case "$1" in
	amd64) echo 62 ;;
	arm64) echo 183 ;;
	esac
}

fail=0
checked=0
shopt -s nullglob
for tarball in "$DIR"/ffmpeg-*-linux-*.tar.gz; do
	base=$(basename "$tarball")
	if [[ ! "$base" =~ ^ffmpeg(-decode)?-(.+)-linux-(amd64|arm64)\.tar\.gz$ ]]; then
		echo "FAIL: $base does not match ffmpeg[-decode]-<version>-linux-<amd64|arm64>.tar.gz" >&2
		fail=1
		continue
	fi
	ver="${BASH_REMATCH[2]}"
	arch="${BASH_REMATCH[3]}"
	if [[ -n "$VERSION" && "$ver" != "$VERSION" ]]; then
		continue
	fi
	want=$(expected_machine "$arch")
	tmp=$(mktemp -d)
	if ! tar -xzf "$tarball" -C "$tmp"; then
		echo "FAIL: cannot extract $base" >&2
		fail=1
		rm -rf "$tmp"
		continue
	fi
	for bin in ffmpeg ffprobe; do
		if [[ ! -f "$tmp/$bin" ]]; then
			echo "FAIL: $base has no $bin" >&2
			fail=1
			continue
		fi
		got=$(elf_machine "$tmp/$bin")
		if [[ "$got" != "$want" ]]; then
			echo "FAIL: $base is named linux-$arch but its $bin is $(machine_name "$got"), expected $(machine_name "$want")" >&2
			fail=1
		else
			echo "OK: $base $bin is $(machine_name "$got")"
		fi
	done
	rm -rf "$tmp"
	checked=$((checked + 1))
done

# Both architectures of each variant and version must be present and distinct.
# Pairs are collected from every checked archive, whichever architecture it is.
declare -A pairs=()
for tarball in "${DIR}"/ffmpeg-*-linux-*.tar.gz; do
	base=$(basename "${tarball}")
	if [[ "${base}" =~ ^ffmpeg(-decode)?-(.+)-linux-(amd64|arm64)\.tar\.gz$ ]]; then
		ver="${BASH_REMATCH[2]}"
		if [[ -z "${VERSION}" || "${ver}" == "${VERSION}" ]]; then
			pairs["${base%-linux-${BASH_REMATCH[3]}.tar.gz}"]=1
		fi
	fi
done
if [[ -n "${VERSION}" ]]; then
	# A release always publishes the full and decode builds.
	pairs["ffmpeg-${VERSION}"]=1
	pairs["ffmpeg-decode-${VERSION}"]=1
fi
for stem in "${!pairs[@]}"; do
	amd="${DIR}/${stem}-linux-amd64.tar.gz"
	arm="${DIR}/${stem}-linux-arm64.tar.gz"
	if [[ ! -f "${amd}" ]]; then
		echo "FAIL: ${stem}-linux-amd64.tar.gz is missing" >&2
		fail=1
	elif [[ ! -f "${arm}" ]]; then
		echo "FAIL: ${stem}-linux-arm64.tar.gz is missing" >&2
		fail=1
	elif cmp -s "${amd}" "${arm}"; then
		echo "FAIL: ${stem}-linux-amd64.tar.gz and ${stem}-linux-arm64.tar.gz are identical files" >&2
		fail=1
	fi
done

if [[ $checked -eq 0 ]]; then
	echo "FAIL: no Linux release tarballs found in $DIR${VERSION:+ for version $VERSION}" >&2
	exit 1
fi
if [[ $fail -ne 0 ]]; then
	echo "Release architecture verification failed" >&2
	exit 1
fi
echo "Release architecture verification passed ($checked tarballs)"
