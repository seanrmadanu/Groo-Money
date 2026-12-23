#!/bin/zsh
# Puts the friends' made-up bank server online and gives each friend two accounts.
# It never touches the live bank server, tender-bank-bridge.
set -eu
cd "${0:A:h}/../backend"
export PATH="/Users/sean/.nvm/versions/node/v22.22.1/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"
export WRANGLER_SEND_METRICS=false
config=wrangler.test-bank.jsonc

export FRIEND_LOGINS_FILE="${FRIEND_LOGINS_FILE:-$HOME/Documents/Groo Money friend logins.json}"
if [[ ! -f "$FRIEND_LOGINS_FILE" ]]; then
  echo "Save the friends' logins file as:"
  echo "  $FRIEND_LOGINS_FILE"
  echo "Then open this again. Nothing was changed."
  exit 1
fi

echo "Plaid Sandbox keys (Plaid Dashboard, Developers, Keys). What you paste stays hidden."
read -rs "PLAID_CLIENT_ID?Client ID: "; echo
read -rs "PLAID_SANDBOX_SECRET?Sandbox secret: "; echo
export PLAID_CLIENT_ID PLAID_SANDBOX_SECRET
[[ -n "$PLAID_CLIENT_ID" && -n "$PLAID_SANDBOX_SECRET" ]] || { echo "Both keys are needed. Nothing was changed."; exit 1; }

[[ -x node_modules/.bin/wrangler ]] || npm ci
npx wrangler deploy --config $config

# The storage key is made once. Replacing it would lock the saved test banks.
saved=$(npx wrangler secret list --config $config)
SAVED_SECRETS="$saved" node -e '
  const { randomBytes } = require("node:crypto");
  const names = JSON.parse(process.env.SAVED_SECRETS).map(secret => secret.name);
  const values = { PLAID_CLIENT_ID: process.env.PLAID_CLIENT_ID, PLAID_SECRET: process.env.PLAID_SANDBOX_SECRET };
  if (!names.includes("TENDER_API_TOKEN")) values.TENDER_API_TOKEN = randomBytes(32).toString("hex");
  if (!names.includes("TENDER_ENCRYPTION_KEY")) values.TENDER_ENCRYPTION_KEY = randomBytes(32).toString("base64");
  process.stdout.write(JSON.stringify(values));
' | npx wrangler secret bulk --config $config

echo "Waiting for the test bank to come online..."
sleep 15
node ../scripts/friend-accounts.mjs banks
echo "Done. Every friend has two made-up bank accounts."
