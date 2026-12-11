#!/usr/bin/env bash
# Dispatch the existing parallel GitHub Actions build for Windows, Linux, and
# Android. CI handles platform toolchains, signing secrets, packaging, and
# uploads; this machine only needs GitHub CLI access.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: tool/build_all.sh [--ref BRANCH_OR_TAG] [--prerelease]

Build and upload Windows, Linux, and Android through .github/workflows/build.yml.
The selected ref must already be pushed to GitHub; local uncommitted changes
are not included.

On branches, CI uploads release files to the update server when its admin-token
secret is configured. On v* tags, CI also creates a GitHub Release.

Requires gh authenticated with permission to dispatch GitHub Actions workflows.
EOF
}

ref=""
prerelease=false
while (($#)); do
  case "$1" in
    --ref)
      if (($# < 2)) || [[ -z "$2" ]]; then
        echo "--ref requires a branch or tag." >&2
        exit 2
      fi
      ref="$2"
      shift 2
      ;;
    --prerelease)
      prerelease=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(git -C "$script_dir/.." rev-parse --show-toplevel)"
cd "$repo_root"

if [[ -z "$ref" ]]; then
  ref="$(git symbolic-ref --quiet --short HEAD || true)"
fi
if [[ -z "$ref" ]]; then
  echo "Could not infer a branch; pass --ref BRANCH_OR_TAG." >&2
  exit 2
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "GitHub CLI (gh) is required to dispatch the CI build." >&2
  exit 127
fi
if ! gh auth status --hostname github.com >/dev/null 2>&1; then
  echo "Authenticate first with: gh auth login" >&2
  exit 1
fi

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Warning: local changes are not pushed and will not be included in this CI build." >&2
fi

args=(build.yml --ref "$ref")
if [[ "$prerelease" == true ]]; then
  args+=(--field prerelease=true)
fi

echo "Dispatching parallel Windows, Linux, and Android builds for '$ref'..."
gh workflow run "${args[@]}"

echo "CI will package the builds and upload them to the update server when configured."
if [[ "$ref" == v* ]]; then
  echo "Because this is a version tag, CI will also attach the artifacts to a GitHub Release."
fi
echo "Track progress with: gh run list --workflow build.yml"
