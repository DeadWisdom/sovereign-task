#!/bin/bash
set -euo pipefail

NAME="${1:?Usage: ./setup-sprite.sh <sprite-name>}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Error: .env file not found at $ENV_FILE"
  exit 1
fi

# Load .env
source "$ENV_FILE"

echo "=== Creating sprite: $NAME ==="
sprite create "$NAME" --skip-console

run() {
  echo "--- $1 ---"
  shift
  sprite exec -s "$NAME" -- "$@"
}

# Install tooling
run "Install bun"  bash -c 'curl -fsSL https://bun.com/install | bash'
run "Install uv"   bash -c 'curl -LsSf https://astral.sh/uv/install.sh | sh'

# Clone repo
run "Clone repo"  git clone https://github.com/DeadWisdom/sovereign-task.git /app

# Write .env file
run "Write .env" bash -c "cat > /app/.env << 'ENVEOF'
$(cat "$ENV_FILE")
ENVEOF"

# Install dependencies
run "Install JS deps"     bash -c "cd /app && export WEBAWESOME_TOKEN=$WEBAWESOME_TOKEN && ~/.bun/bin/bun install"
run "Install Python deps" bash -c 'cd /app && ~/.local/bin/uv sync'

# Expose publicly
echo "=== Exposing URL ==="
sprite -s "$NAME" url update --auth public

echo ""
echo "=== Done ==="
sprite -s "$NAME" url show
