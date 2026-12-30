#!/bin/sh
set -eu
# Disable globbing: fingerprints and args are split on whitespace below.
set -f

# Keep key material out of $HOME: in Docker actions $HOME (/github/home) is
# mounted from the runner host and survives this container.
umask 077
WORKDIR=$(mktemp -d)
cleanup() {
  rm -rf "$WORKDIR"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

KEY_FILE="$WORKDIR/id_key"
KNOWN_HOSTS_FILE="$WORKDIR/known_hosts"

fail() {
  echo "❌ Error: $*" >&2
  exit 1
}

# Quote a string for safe use in the remote POSIX shell.
sq() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

matches() {
  printf '%s' "$1" | grep -Eq "$2"
}

has_newline() {
  case "$1" in
    *'
'*) return 0 ;;
  esac
  return 1
}

# --- INPUTS ---
REMOTE_HOST=${INPUT_REMOTE_DOCKER_HOST:-}
REMOTE_PORT=${INPUT_REMOTE_DOCKER_PORT:-}
SSH_PRIVATE_KEY=${INPUT_SSH_PRIVATE_KEY:-}
SERVICE_NAME=${INPUT_SERVICE_NAME:-}
DEPLOY_PATH=${INPUT_DEPLOY_PATH:-}
DEPLOY_ARGS=${INPUT_ARGS:-}
STACK_FILE_NAME=${INPUT_STACK_FILE_NAME:-}
PULL_IMAGES_FIRST=${INPUT_PULL_IMAGES_FIRST:-}
HOST_FINGERPRINTS=${INPUT_REMOTE_HOST_FINGERPRINT:-}
INSECURE_SKIP_HOST_KEY_CHECK=${INPUT_INSECURE_SKIP_HOST_KEY_CHECK:-}

[ -n "$REMOTE_PORT" ] || REMOTE_PORT=22
[ -n "$STACK_FILE_NAME" ] || STACK_FILE_NAME=docker-compose.yml
[ -n "$PULL_IMAGES_FIRST" ] || PULL_IMAGES_FIRST=false
[ -n "$INSECURE_SKIP_HOST_KEY_CHECK" ] || INSECURE_SKIP_HOST_KEY_CHECK=false

# --- INPUT VALIDATION ---
[ -n "$REMOTE_HOST" ] || fail "remote_docker_host input is required!"
[ -n "$SSH_PRIVATE_KEY" ] || fail "ssh_private_key input is required!"
[ -n "$SERVICE_NAME" ] || fail "service_name input is required!"
[ -n "$DEPLOY_PATH" ] || fail "deploy_path input is required!"
[ -n "$DEPLOY_ARGS" ] || fail "args input is required!"

# user@host, neither part may start with '-' (would be parsed as an ssh option).
matches "$REMOTE_HOST" '^[A-Za-z0-9_][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9.-]*$' \
  || fail "remote_docker_host must have the form user@host (letters, digits, '.', '_', '-')."
REMOTE_HOSTNAME=${REMOTE_HOST#*@}

matches "$REMOTE_PORT" '^[0-9]{1,5}$' && [ "$REMOTE_PORT" -ge 1 ] && [ "$REMOTE_PORT" -le 65535 ] \
  || fail "remote_docker_port must be a number between 1 and 65535."

for value in "$SERVICE_NAME" "$DEPLOY_PATH" "$STACK_FILE_NAME" "$DEPLOY_ARGS"; do
  has_newline "$value" && fail "inputs must not contain newlines."
done

matches "$SERVICE_NAME" '^[A-Za-z0-9][A-Za-z0-9._-]*$' \
  || fail "service_name may only contain letters, digits, '.', '_' and '-' and must not start with '-'."

case "$STACK_FILE_NAME" in
  -*) fail "stack_file_name must not start with '-'." ;;
esac

# args are passed to docker compose unquoted, so every word is restricted to
# characters without special meaning in a shell.
for word in $DEPLOY_ARGS; do
  matches "$word" '^[A-Za-z0-9][A-Za-z0-9._:/=,@+-]*$|^--?[A-Za-z0-9][A-Za-z0-9._:/=,@+-]*$' \
    || fail "args contains an unsupported word: only letters, digits, flags and '._:/=,@+-' are allowed."
done

case "$PULL_IMAGES_FIRST" in
  true|false) ;;
  *) fail "pull_images_first must be 'true' or 'false'." ;;
esac

case "$INSECURE_SKIP_HOST_KEY_CHECK" in
  true|false) ;;
  *) fail "insecure_skip_host_key_check must be 'true' or 'false'." ;;
esac

# --- PRIVATE KEY ---
printf '%s\n' "$SSH_PRIVATE_KEY" | tr -d '\r' > "$KEY_FILE"
chmod 600 "$KEY_FILE"

# --- HOST KEY VERIFICATION ---
# Only host keys whose fingerprint matches an allowed fingerprint are written to
# known_hosts. The ssh connection below accepts nothing else.
if [ -n "$HOST_FINGERPRINTS" ]; then
  echo "🖖 Verifying remote host key..."
  WANTED_FINGERPRINTS=$(printf '%s' "$HOST_FINGERPRINTS" | tr ',\t\r\n' '    ')
  : > "$KNOWN_HOSTS_FILE"
  SCANNED_KEYS="$WORKDIR/scanned_keys"
  ssh-keyscan -p "$REMOTE_PORT" "$REMOTE_HOSTNAME" > "$SCANNED_KEYS" 2>/dev/null || true

  SERVER_FINGERPRINTS=""
  while IFS= read -r line; do
    case "$line" in
      ''|'#'*) continue ;;
    esac
    fp=$(printf '%s\n' "$line" | ssh-keygen -lf - 2>/dev/null | awk '{print $2}') || continue
    [ -n "$fp" ] || continue
    SERVER_FINGERPRINTS="$SERVER_FINGERPRINTS $fp"
    for wanted in $WANTED_FINGERPRINTS; do
      if [ "$fp" = "$wanted" ]; then
        printf '%s\n' "$line" >> "$KNOWN_HOSTS_FILE"
        break
      fi
    done
  done < "$SCANNED_KEYS"

  if [ ! -s "$KNOWN_HOSTS_FILE" ]; then
    echo "❌ Error: Fingerprint mismatch! None of the host keys offered by $REMOTE_HOSTNAME:$REMOTE_PORT matches remote_host_fingerprint." >&2
    if [ -n "$SERVER_FINGERPRINTS" ]; then
      echo "Host key fingerprints offered by the server:" >&2
      for fp in $SERVER_FINGERPRINTS; do
        echo "  $fp" >&2
      done
    else
      echo "The server did not return any host keys." >&2
    fi
    exit 1
  fi
  echo "✅ Host key matches one of the allowed fingerprints."
  HOST_KEY_OPTIONS="-o StrictHostKeyChecking=yes -o UserKnownHostsFile=$KNOWN_HOSTS_FILE -o GlobalKnownHostsFile=/dev/null"
elif [ "$INSECURE_SKIP_HOST_KEY_CHECK" = true ]; then
  echo "⚠️  Warning: insecure_skip_host_key_check is enabled. The identity of the remote host is NOT verified." >&2
  HOST_KEY_OPTIONS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null"
else
  fail "remote_host_fingerprint is required. Set insecure_skip_host_key_check: true to connect without verifying the host (not recommended)."
fi

SSH_OPTIONS="-F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none -o ForwardAgent=no $HOST_KEY_OPTIONS"

run_remote() {
  description=$1
  command=$2
  echo "🖥️  $description"
  rc=0
  # shellcheck disable=SC2086
  ssh -i "$KEY_FILE" $SSH_OPTIONS -p "$REMOTE_PORT" -- "$REMOTE_HOST" "$command" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "❌ Error: $description failed with exit code $rc." >&2
    exit "$rc"
  fi
}

Q_DEPLOY_PATH=$(sq "$DEPLOY_PATH")
Q_STACK_FILE_NAME=$(sq "$STACK_FILE_NAME")
Q_SERVICE_NAME=$(sq "$SERVICE_NAME")

if [ "$PULL_IMAGES_FIRST" = true ]; then
  run_remote "Pulling image for service $SERVICE_NAME" \
    "cd -- $Q_DEPLOY_PATH && docker compose -f $Q_STACK_FILE_NAME pull $Q_SERVICE_NAME && echo 'Pull finished. ✅'"
fi

run_remote "Deploying service $SERVICE_NAME (docker compose $DEPLOY_ARGS)" \
  "cd -- $Q_DEPLOY_PATH && docker compose -f $Q_STACK_FILE_NAME $DEPLOY_ARGS $Q_SERVICE_NAME 2>&1 && echo 'Deploy finished. ✅'"

echo "🚀 Deployment successful."
