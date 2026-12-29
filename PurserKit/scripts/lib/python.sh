# Sourced by every script that runs Python: finds one of 3.10 or later on the path, as `python`.
# The one that comes with Xcode is 3.9.
python_needed="Python 3.10 or later on the path (Xcode's own is 3.9): brew install python"

find_python() {
  local name
  for name in python3 python3.{30..10}; do
    if "$name" -c 'import sys; sys.exit(sys.version_info < (3, 10))' >/dev/null 2>&1; then
      python=$(command -v "$name")
      return
    fi
  done
  return 1
}
