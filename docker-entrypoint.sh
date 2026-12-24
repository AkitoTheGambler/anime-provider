#!/bin/sh
# Starts the provider as PUID:PGID (default 1000:1000) and makes that user the owner of the cache,
# so a bind-mounted ./cache folder works without changing its permissions on the host (Linux / NAS).
set -e

CACHE_DIR="${CACHE_DIR:-/app/cache}"

# started with --user / "user:" → keep that user, there is nothing to switch
if [ "$(id -u)" != "0" ]; then
  exec "$@"
fi

PUID="${PUID:-1000}"
PGID="${PGID:-1000}"
case "$PUID$PGID" in
  '' | *[!0-9]*)
    echo "PUID and PGID must be numbers (got PUID=$PUID, PGID=$PGID)" >&2
    exit 1
    ;;
esac

mkdir -p "$CACHE_DIR"
# only walk the cache when something in it belongs to someone else
if [ -n "$(find "$CACHE_DIR" \( ! -user "$PUID" -o ! -group "$PGID" \) -print 2>/dev/null | head -n 1)" ]; then
  if ! chown -R "$PUID:$PGID" "$CACHE_DIR" 2>/dev/null; then
    echo "Warning: could not make $PUID:$PGID the owner of $CACHE_DIR. If the provider can't write its cache, check the folder's permissions on the host." >&2
  fi
fi

exec su-exec "$PUID:$PGID" "$@"
