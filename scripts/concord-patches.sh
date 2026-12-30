# shellcheck shell=bash
# Validate the pinned Concord checkout and leave only the reviewed patches
# applied. Shared by scripts/build-concord-ohos.sh and build-tsnet-ohos.sh.
prepare_concord_patches() {
  local root="$1" core="$2" pin="$3"
  local patches=("$root"/core/patches/*.patch)
  local tmp expected untracked expected_new patch f
  [[ "$(git -C "$core" rev-parse HEAD)" == "$pin" ]] ||
    { echo "wrong Concord revision (expected $pin)" >&2; return 1; }
  git -C "$core" diff --cached --quiet ||
    { echo "staged Concord edits" >&2; return 1; }
  if [ ! -d "$core/.git" ] || [ "${#patches[@]}" -eq 0 ]; then
    echo "missing Concord checkout or patches" >&2; return 1
  fi

  tmp="$(mktemp -d)"
  expected="$tmp/index"
  (
    cd "$core"
    GIT_INDEX_FILE="$expected" git read-tree HEAD
    for patch in "${patches[@]}"; do
      GIT_INDEX_FILE="$expected" git apply --cached "$patch" ||
        { echo "cannot stage patch $patch" >&2; exit 1; }
    done
  ) || { rm -rf "$tmp"; return 1; }

  if ! (cd "$core" && GIT_INDEX_FILE="$expected" git diff --quiet); then
    for patch in "${patches[@]}"; do
      if ! (cd "$core" && git apply --reverse --check "$patch" >/dev/null 2>&1); then
        (cd "$core" && git apply "$patch") ||
          { echo "unexpected Concord edits or conflict applying $patch" >&2; rm -rf "$tmp"; return 1; }
      fi
    done
  fi

  if ! (cd "$core" && GIT_INDEX_FILE="$expected" git diff --exit-code --stat); then
    echo "unexpected Concord edits" >&2
    rm -rf "$tmp"; return 1
  fi
  untracked="$(git -C "$core" ls-files --others --exclude-standard)"
  expected_new="$(cd "$core" && GIT_INDEX_FILE="$expected" git diff --cached --name-only --diff-filter=A HEAD)"
  if [ -n "$untracked" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if ! grep -qxF "$f" <<< "$expected_new"; then
        echo "untracked Concord source: $f" >&2
        rm -rf "$tmp"; return 1
      fi
    done <<< "$untracked"
  fi
  rm -rf "$tmp"
  return 0
}
