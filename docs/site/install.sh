#!/bin/sh
# Installs the clermont command: curl -fsSL https://rh-albergoni.github.io/clermont/install.sh | sh
# It writes one file, ~/.local/bin/clermont, and downloads the Docker image. Nothing runs as root.
set -eu
fail() { printf '%s\n' "$@" >&2; exit 1; }

main() {
  if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ]; then fail "Clermont runs on Linux x86-64. On Windows, use WSL."; fi
  command -v docker >/dev/null 2>&1 || fail "Clermont needs Docker. Install it and run this again:" "  https://docs.docker.com/engine/install"
  docker info >/dev/null 2>&1 || fail "Docker is installed but is not answering. Start it with:" "  sudo systemctl start docker" \
    "If it says permission denied, run this, log out and back in:" "  sudo usermod -aG docker \$USER"
  BIN="$HOME/.local/bin"
  mkdir -p "$BIN"
  write > "$BIN/clermont.new"
  chmod +x "$BIN/clermont.new"
  mv "$BIN/clermont.new" "$BIN/clermont"
  echo "Downloading the image (about 110 MB)..."
  "$BIN/clermont" update
  echo
  echo "Done. Create your first project:"
  echo
  case ":$PATH:" in *":$BIN:"*) ;; *)
    case "${SHELL:-}" in */zsh) RC="$HOME/.zshrc";; */bash) RC="$HOME/.bashrc";; *) RC="$HOME/.profile";; esac
    LINE='export PATH="$HOME/.local/bin:$PATH"'
    grep -qxF "$LINE" "$RC" 2>/dev/null || printf '\n# clermont\n%s\n' "$LINE" >> "$RC"
    echo "  . $RC      # only in this terminal. New ones already know the command";;
  esac
  echo "  clermont new tasks"
}

write() { cat <<'CLERMONT'
#!/bin/sh
# clermont new NAME [--mysql]   creates a project
# clermont update               downloads the latest version of the framework
# clermont COMMAND              inside a project, the same as ./clermont COMMAND
set -eu
IMAGE="${CLERMONT_IMAGE:-ghcr.io/rh-albergoni/clermont:latest}"
fail() { printf '%s\n' "$@" >&2; exit 1; }
case "${1:-}" in
  new)
    shift
    command -v docker >/dev/null 2>&1 || fail "Docker not found. Install it: https://docs.docker.com/engine/install"
    docker info >/dev/null 2>&1 || fail "Docker is not answering. Start it with: sudo systemctl start docker"
    for NAME; do case "$NAME" in /*|..|../*|*/../*) fail "Go to the folder where you keep your projects and give only the name.";; esac; done
    HERE="$(pwd)"
    mkdir -p "$HOME/.clermont"
    # same paths and same user as outside, so that the files are yours and the editor finds them
    exec docker run --rm --init --network host --security-opt label=disable --user "$(id -u):$(id -g)" \
      -v "$HERE:$HERE" -w "$HERE" -v "$HOME/.clermont:$HOME/.clermont" -e "CLERMONT_EDITOR=$HOME/.clermont" \
      "$IMAGE" sh /opt/clermont/bin/new-project "$@";;
  update)
    docker pull -q "$IMAGE" >/dev/null || fail "Could not download $IMAGE"
    if [ -f ./clermont ] && [ -f bootstrap/app.pas ] && [ -d .vscode ]; then ./clermont vscode; fi;;
  *)
    if [ -f ./clermont ] && [ -f bootstrap/app.pas ]; then exec ./clermont "$@"; fi
    if [ $# -gt 0 ] && [ "$1" != help ] && [ "$1" != --help ]; then
      echo "This is not a project folder. Go into your project, or create one:" >&2; echo >&2
      sed -n '2,4s/^# /  /p' "$0" >&2; exit 1
    fi
    sed -n '2,4s/^# /  /p' "$0";;
esac
CLERMONT
}

# the whole file arrives before anything runs
main
