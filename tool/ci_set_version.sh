#!/usr/bin/env bash
# Resolves the version a CI build carries and writes it to the step environment.
#
# A tag wins: tagging v1.3.0 builds exactly 1.3.0. An untagged build falls back
# to the version in pubspec.yaml, so main always produces something installable.
# The build number is the workflow run number, which is what makes an update
# check see a newer build.
set -euo pipefail

ref="${1:-}"
build="${GITHUB_RUN_NUMBER:-0}"

if [[ "$ref" =~ ^v([0-9]+\.[0-9]+\.[0-9]+) ]]; then
  name="${BASH_REMATCH[1]}"
else
  name="$(sed -n 's/^version:[[:space:]]*\([0-9][0-9.]*\)+.*/\1/p' pubspec.yaml)"
fi

if [ -z "$name" ]; then
  echo "::error::Could not read a version from '$ref' or pubspec.yaml."
  exit 1
fi

version="$name+$build"
echo "Resolved APP_VERSION=$version"

if [ -n "${GITHUB_ENV:-}" ]; then
  {
    echo "APP_VERSION_NAME=$name"
    echo "APP_BUILD_NUMBER=$build"
    echo "APP_VERSION=$version"
  } >> "$GITHUB_ENV"
fi
