#!/usr/bin/env bash
# Resolves the version a CI build carries and writes it to the step environment.
#
# A tag wins: tagging v1.3.0 builds exactly 1.3.0. An untagged build falls back
# to the version in pubspec.yaml, so main always produces something installable.
# The build number is the workflow run number, which is what makes an update
# check see a newer build.
set -euo pipefail

ref="${1:-}"

if [[ "$ref" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
  major="${BASH_REMATCH[1]}"
  minor="${BASH_REMATCH[2]}"
  patch="${BASH_REMATCH[3]}"
  name="${major}.${minor}.${patch}"
else
  name="$(sed -n 's/^version:[[:space:]]*\([0-9][0-9.]*\)+.*/\1/p' pubspec.yaml)"
  IFS=. read -r major minor patch <<< "$name"
fi

if [ -z "$name" ]; then
  echo "::error::Could not read a version from '$ref' or pubspec.yaml."
  exit 1
fi

# Android refuses to install an APK whose versionCode is lower than the
# installed app's ("App not installed"), so the code must only ever grow. A
# fixed shape for the semantic version plus the workflow run means a newer
# version always outranks an older one, and a later CI build outranks earlier
# CI builds and a local build from the same pubspec.
build=$(( ${major:-0} * 1000000 + ${minor:-0} * 1000 + ${patch:-0} + ${GITHUB_RUN_NUMBER:-0} ))

version="$name+$build"
echo "Resolved APP_VERSION=$version"

if [ -n "${GITHUB_ENV:-}" ]; then
  {
    echo "APP_VERSION_NAME=$name"
    echo "APP_BUILD_NUMBER=$build"
    echo "APP_VERSION=$version"
  } >> "$GITHUB_ENV"
fi
