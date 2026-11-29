#!/usr/bin/env bash
# Decides what the build workflow builds and publishes.
# Env: EVENT (schedule|workflow_dispatch|push|pull_request), INPUT_REF, INPUT_TAG,
#      GH_TOKEN (for gh), DRY_RUN=1 (print instead of writing $GITHUB_OUTPUT).
set -euo pipefail

IMAGE=ghcr.io/kingpin/trinitycore
UPSTREAM=TrinityCore/TrinityCore
BRANCH=3.3.5
EVENT=${EVENT:?EVENT is required}

# One spot for the platform list. Drop arm64 here to build amd64 only.
PLATFORMS='[{"platform":"linux/amd64","runner":"ubuntu-24.04"},{"platform":"linux/arm64","runner":"ubuntu-24.04-arm"}]'
if [ "$EVENT" = push ] || [ "$EVENT" = pull_request ]; then
  PLATFORMS=$(jq -c '[.[0]]' <<<"$PLATFORMS")
fi

die() { echo "$*" >&2; exit 1; }

# Prints "<sha> <unix time>" for a ref (tag, branch or sha).
commit_info() {
  local out
  out=$(gh api "repos/$UPSTREAM/commits/$1" --jq '.sha + " " + (.commit.committer.date | fromdateiso8601 | tostring)') \
    || die "Cannot read upstream commit $1. Check the ref and the network."
  echo "$out"
}

newest_tdb_tag() {
  git ls-remote --tags --refs "https://github.com/$UPSTREAM.git" 'TDB335.*' \
    | sed 's|.*refs/tags/||' | sort -V | tail -n 1
}

# 0 if the tag exists, 1 if it is missing. Any other failure stops the job.
tag_exists() {
  local out
  if out=$(docker buildx imagetools inspect "$IMAGE:$1" 2>&1); then return 0; fi
  if grep -qi 'not found' <<<"$out"; then return 1; fi
  # Local dry runs have no registry login; treat any failure as a free tag.
  if [ "${DRY_RUN:-}" = 1 ]; then return 1; fi
  die "Registry check for $IMAGE:$1 failed: $out"
}

ymd() { date -u -d "@$1" +%Y%m%d; }

# build <ref> <sha> <unix> <push> <tags...>  -> one JSON object
build() {
  local ref=$1 sha=$2 unix=$3 push=$4; shift 4
  printf '%s\n' "$@" | jq -R . | jq -sc --arg ref "$ref" --arg sha "$sha" --argjson unix "$unix" --argjson push "$push" \
    '{id: .[0], ref: $ref, revision: $sha, date: ($unix | tostring), version: .[-1], tags: ., push: $push}'
}

builds=()
tdb=$(newest_tdb_tag)
[ -n "$tdb" ] || die "No TDB335 tag found upstream. Check the network."

case "$EVENT" in
  schedule)
    read -r sha unix < <(commit_info "$tdb")
    tag="$BRANCH-$tdb"
    tag_exists "$tag" || builds+=("$(build "$tdb" "$sha" "$unix" true "$tag")")
    read -r sha unix < <(commit_info "$BRANCH")
    imm="$BRANCH-$(ymd "$unix")-${sha:0:7}"
    tag_exists "$imm" || builds+=("$(build "$sha" "$sha" "$unix" true "$BRANCH-edge" "$imm")")
    ;;
  workflow_dispatch)
    ref=${INPUT_REF:?INPUT_REF is required}
    status=$(gh api "repos/$UPSTREAM/compare/$BRANCH...$ref" --jq .status) \
      || die "Cannot compare $ref with upstream $BRANCH. Check the ref."
    case "$status" in behind | identical) ;; *) die "Ref $ref is not in upstream $BRANCH history. Use a commit or tag on $BRANCH." ;; esac
    read -r sha unix < <(commit_info "$ref")
    if [ -n "${INPUT_TAG:-}" ]; then
      [[ $INPUT_TAG =~ ^3\.3\.5-[A-Za-z0-9._-]+$ ]] || die "Tag $INPUT_TAG is not allowed. Use the form 3.3.5-<letters, digits, dot, dash>."
      [ "$INPUT_TAG" != "$BRANCH-edge" ] || die "Tag $BRANCH-edge is reserved for the scheduled edge build. Pick another tag."
      tags=("$INPUT_TAG")
    elif [[ $ref =~ ^TDB335\.[0-9]+$ ]]; then
      tags=("$BRANCH-$ref")
    else
      tags=("$BRANCH-$(ymd "$unix")-${sha:0:7}")
    fi
    for t in "${tags[@]}"; do
      if tag_exists "$t"; then die "Tag $IMAGE:$t already exists. Tags are immutable; pick another tag."; fi
    done
    builds+=("$(build "$ref" "$sha" "$unix" true "${tags[@]}")")
    ;;
  push | pull_request)
    read -r sha unix < <(commit_info "$tdb")
    builds+=("$(build "$tdb" "$sha" "$unix" false "$BRANCH-$tdb")")
    ;;
  *) die "Unknown EVENT $EVENT." ;;
esac

if [ ${#builds[@]} -gt 0 ]; then
  builds_json=$(printf '%s\n' "${builds[@]}" | jq -sc .)
else
  builds_json='[]'
fi
pushes_json=$(jq -c 'map(select(.push))' <<<"$builds_json")

if [ "${DRY_RUN:-}" = 1 ]; then
  echo "$builds_json"
  echo "$PLATFORMS" >&2
else
  {
    echo "builds=$builds_json"
    echo "pushes=$pushes_json"
    echo "platforms=$PLATFORMS"
    echo "platform_count=$(jq length <<<"$PLATFORMS")"
  } >>"$GITHUB_OUTPUT"
fi
