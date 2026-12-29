# Shared by the scripts in this repository's scripts/ and by those of the apps that use the package;
# sourced, never run. `root` is the checkout whose script runs, `lib` the folder of this file.
# Everything a build writes stays in that checkout's build/, so two checkouts can build at the same
# time.
root=$(cd "$(dirname "$0")/.." && pwd)
lib=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$root"
build="$root/build"
logs="$build/logs"
mkdir -p "$logs"
export PYTHONDONTWRITEBYTECODE=1
source "$lib/python.sh"
find_python || { echo "error: this needs $python_needed" >&2; exit 1; }

# keep_failure <log name>: puts what a failed step said where the next run does not overwrite it,
# as failed-<time>-<log name>.txt with every error and .log with the whole log. Prints the first.
keep_failure() {
  local kept number=1
  kept="$logs/failed-$(date +%Y%m%d-%H%M%S)-$1"
  local free=$kept
  while [ -e "$free.txt" ]; do number=$((number + 1)); free="$kept-$number"; done
  cp "$logs/$1.log" "$free.log"
  "$python" "$lib/errors.py" --all "$free.log" "$root" >"$free.txt"
  echo "$free.txt"
}

# step <name> <log> <command…>: one line when it passes; its errors and the log's path when not, and
# then the script ends.
step() { step_result "$@" || exit 1; }

# The same, for a script that goes on to its other steps.
step_result() {
  local name=$1 log="$logs/$2.log" start=$SECONDS
  shift 2
  if "$@" >"$log" 2>&1; then
    echo "ok    $name ($((SECONDS - start))s)"
  else
    # One write, so that steps running together do not mix their lines.
    local kept
    kept=$(keep_failure "$(basename "$log" .log)")
    printf 'FAIL  %s\n%s\nlog: %s\nkept: %s\n' "$name" \
      "$("$python" "$lib/errors.py" "$log" "$root")" "${log#"$root"/}" "${kept#"$root"/}"
    return 1
  fi
}

swift_files() {
  # Tracked and new files alike. PurserAPI is generated and keeps its generator's format.
  git ls-files -z --cached --others --exclude-standard -- '*.swift' \
    ':(exclude)Sources/PurserAPI' |
    while IFS= read -r -d '' file; do
      if [ -f "$file" ]; then printf '%s\0' "$file"; fi
    done
}

format_lint() { swift_files | xargs -0 swift format lint --strict --parallel; }

# start_watching, then the tests, then watches: two steps that fail when the tests left preference
# files on this Mac or had a window on a screen. Not in a subshell: a shell can wait only for its
# own children.
start_watching() {
  "$python" "$lib/preferences.py" $$ >"$logs/watch.log" 2>&1 & files=$!
  "$python" "$lib/windows.py" $$ "$build" >"$logs/watch-windows.log" 2>&1 & screen=$!
}
stop_watching() {  # <process id> <what it wrote>
  local status=0
  kill -TERM "$1"
  wait "$1" || status=$?
  cat "$2"
  return $status
}
watches() {
  local bad=0 log
  step_result "no preference files left" preferences stop_watching $files "$logs/watch.log" || bad=1
  step_result "no window on a screen" windows stop_watching $screen "$logs/watch-windows.log" || bad=1
  for log in preferences windows; do grep '^note' "$logs/$log.log" || true; done
  return $bad
}
