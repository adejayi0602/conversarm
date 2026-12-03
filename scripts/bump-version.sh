#!/usr/bin/env bash
# Sets the same version in backend and frontend package.json (and their lockfiles).
# Usage: ./scripts/bump-version.sh 0.2.0
set -euo pipefail
VERSION="${1:?usage: scripts/bump-version.sh <version, e.g. 0.2.0>}"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then echo "Version must look like 1.2.3" >&2; exit 1; fi
for dir in backend frontend; do
  (cd "$dir" && npm version "$VERSION" --no-git-tag-version --allow-same-version >/dev/null)
done
echo "backend and frontend are now $VERSION. Update CHANGELOG.md, then commit: git commit -am \"chore: release v$VERSION\""
