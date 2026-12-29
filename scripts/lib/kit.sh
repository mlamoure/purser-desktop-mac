# Sourced by every script here, never run. Finds the checkout of the PurserKit package that the app
# is built with, as `kit`, and brings in the shell functions the two repositories share.
#
# It is the revision that project.yml pins, fetched once into build/purser-kit, or the checkout that
# PURSERKIT_PATH names, for work on both at once:
#
#   PURSERKIT_PATH=../purser-kit-swift scripts/check
#
# The published source has the package inside, in PurserKit/, and uses that.
app=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)

find_kit() {
  if [ -n "${PURSERKIT_PATH:-}" ]; then
    kit=$(cd "$PURSERKIT_PATH" 2>/dev/null && pwd) && [ -f "$kit/scripts/lib/common.sh" ] ||
      { echo "error: PURSERKIT_PATH is no checkout of purser-kit-swift: $PURSERKIT_PATH" >&2; return 1; }
    export PURSERKIT_PATH=$kit
    return
  fi
  if [ -d "$app/PurserKit" ]; then kit="$app/PurserKit"; return; fi
  local address revision
  address=$(sed -n 's/^ *url: *\([^ ]*purser-kit-swift[^ ]*\) *$/\1/p' "$app/project.yml")
  revision=$(sed -n 's/^ *revision: *\([0-9a-f]\{40\}\) *$/\1/p' "$app/project.yml")
  [ -n "$address" ] && [ -n "$revision" ] ||
    { echo "error: project.yml does not pin PurserKit to an address and a full commit id" >&2; return 1; }
  kit="$app/build/purser-kit"
  [ "$(git -C "$kit" rev-parse HEAD 2>/dev/null)" != "$revision" ] || return 0
  [ -d "$kit/.git" ] || git init -q --template= "$kit"
  GIT_TERMINAL_PROMPT=0 git -C "$kit" fetch -q "$address" main 2>/dev/null ||
    { echo "error: the PurserKit package cannot be fetched from $address" >&2; return 1; }
  git -C "$kit" merge-base --is-ancestor "$revision" FETCH_HEAD 2>/dev/null ||
    { echo "error: project.yml pins PurserKit to $revision, which is not on that package's main" >&2; return 1; }
  git -C "$kit" checkout -q --force "$revision"
}
find_kit || exit 1
source "$kit/scripts/lib/common.sh"

# Without the package's files where it is inside: its own check covers those.
format_lint() {
  swift_files | tr '\0' '\n' | grep -v '^PurserKit/' | tr '\n' '\0' |
    xargs -0 swift format lint --strict --parallel
}

generate_project() {
  local spec=project.yml
  [ -z "${PURSERKIT_PATH:-}" ] || spec=project-local-kit.yml
  xcodegen generate --spec "$spec"
}

# Git itself fetches the package, so a person's SSH settings count.
xcode() {
  xcodebuild -project Purser.xcodeproj -destination 'platform=macOS,arch=arm64' \
    -scmProvider system -derivedDataPath "$build/DerivedData" \
    -packageCachePath "$build/PackageCache/xcode" "$@"
}
