#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT HUP INT TERM
mkdir -p "$fixture/agents"
printf '%s\n' \
  'model = "old-model"' \
  'model_provider = "openai"' \
  '' \
  '[projects."/tmp/example"]' \
  'trust_level = "trusted"' \
  '' \
  '[model_providers.deepseek]' \
  'name = "old"' \
  'experimental_bearer_token = "placeholder-not-a-key"' \
  > "$fixture/config.toml"

# GPT mode does not require a DeepSeek credential.
CODEX_HOME="$fixture" CODEX_SWITCHER_SKIP_VALIDATION=1 "$root/scripts/codex-provider-switch" gpt
grep -q '^model_provider = "openai"$' "$fixture/config.toml"
grep -q '^env_key = "DEEPSEEK_API_KEY"$' "$fixture/config.toml"
if grep -q 'experimental_bearer_token' "$fixture/config.toml"; then
  echo "Legacy plaintext credential field survived rewrite" >&2
  exit 1
fi
echo "Switch tests passed."
