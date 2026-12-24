#!/bin/zsh
# Saves Nova's Anthropic key in this Mac's Keychain, then tries made-up questions.
# The key and the made-up questions go only to Anthropic. The key is never shown or written to a file.
set -u
cd "${0:A:h}/backend"
export PATH="/Users/sean/.nvm/versions/node/v22.22.1/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"
service="groo-money-nova-anthropic-key"

if ! security find-generic-password -a "$USER" -s "$service" >/dev/null 2>&1; then
  echo "Paste the Anthropic key when asked, then press Return. It asks twice, and what you paste stays hidden."
  if ! security add-generic-password -a "$USER" -s "$service" -w; then
    echo "The key was not saved."
    read -r "?Press Return to close."
    exit 1
  fi
fi
echo "The key is in your Keychain. To replace it, delete $service in Keychain Access and open this again."
read -r "?Press Return to try some made-up questions. This costs 5 cents at most. "
[[ -d node_modules/@anthropic-ai/sdk ]] || npm ci
ANTHROPIC_API_KEY="$(security find-generic-password -a "$USER" -s "$service" -w)" node nova-real-check.mjs
read -r "?Press Return to close."
