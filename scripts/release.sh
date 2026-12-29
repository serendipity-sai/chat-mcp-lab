#!/usr/bin/env bash
# Gives the version that just went to prod a name, such as v0.2.0. CI runs this
# (.github/workflows/release.yml): scripts/release.sh COMMIT patch|minor|major
# The images are not rebuilt. The name is added to the ones that are already there.
set -euo pipefail
commit=$1 bump=$2
: "${REPO:?for example ghcr.io/someone}"
[[ $commit =~ ^[0-9a-f]{40}$ ]] || { echo "not a commit: $commit" >&2; exit 1; }
git merge-base --is-ancestor "$commit" origin/main || { echo "$commit is not on main" >&2; exit 1; }

versions() { git tag --list "$@" | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' || true; }
have=$(versions --points-at "$commit")
if [ -n "$have" ]; then echo "$commit is already $have"; exit 0; fi

last=$(versions --sort=-v:refname | head -1)
if [ -z "$last" ]; then
    next=v0.1.0
else
    IFS=. read -r major minor patch <<<"${last#v}"
    case $bump in
        major) next=v$((major + 1)).0.0 ;;
        minor) next=v$major.$((minor + 1)).0 ;;
        patch) next=v$major.$minor.$((patch + 1)) ;;
        *) echo "unknown step: $bump" >&2; exit 1 ;;
    esac
fi

fingerprint() { docker buildx imagetools inspect --raw "$1" | sha256sum; }
for part in backend mcp-server ui; do
    image=$REPO/chat-$part
    docker buildx imagetools create --prefer-index=false -t "$image:$next" "$image:$commit"
    [ "$(fingerprint "$image:$next")" = "$(fingerprint "$image:$commit")" ] ||
        { echo "$image:$next is not the same image as $commit" >&2; exit 1; }
done

# Last, because this also creates the Git tag: if a step above fails, running again is safe.
gh release create "$next" --target "$commit" --title "$next" --generate-notes ${last:+--notes-start-tag "$last"}
echo "$commit is now $next"
