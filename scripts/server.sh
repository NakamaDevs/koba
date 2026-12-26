#!/bin/sh
# Starts Koba. A token can be a reference to 1Password (op://vault/item/field). Then only the
# environment of this process gets its value, and no file has it.
set -eu
case "${OSHABERI_API_TOKEN:-}" in
  op://*)
    echo "Approve the request of 1Password, so that Koba can publish to Discord."
    if token="$(op read "$OSHABERI_API_TOKEN")"; then
      export OSHABERI_API_TOKEN="$token"
    else
      echo "Koba starts without the token of Oshaberi, so it cannot publish." >&2
      unset OSHABERI_API_TOKEN
    fi
    unset token
    ;;
esac
mix ecto.create --quiet
mix ecto.migrate --quiet
exec mix phx.server
