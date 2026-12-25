#!/usr/bin/env bash
# Self-hosted Jikan REST API (v4) on a NAS: Jikan + MongoDB + Redis + Typesense.
# Based on jikan-me/jikan-rest docker-compose.yml (MIT).
#
#   ./jikan-nas.sh setup          first install: passwords, config files, start, test
#   ./jikan-nas.sh start | stop   start / stop all containers
#   ./jikan-nas.sh status         containers + last lines of the indexer log
#   ./jikan-nas.sh index          build the anime search index (once, takes a day or more)
#   ./jikan-nas.sh resume         continue the index after a NAS / Docker restart
#   ./jikan-nas.sh update-index   add new / changed anime to the index (e.g. weekly)
#   ./jikan-nas.sh update         pull newer images and restart
#   ./jikan-nas.sh logs           follow the Jikan log (Ctrl+C to stop)
#   ./jikan-nas.sh test           test lookup + search
#
# Provider (.env): JIKAN_BASE_URL=http://<NAS-IP>:8085/v4
# Keep the port in your home network only - Jikan has no login.
set -euo pipefail

# --- settings -----------------------------------------------------------------
JIKAN_PORT="${JIKAN_PORT:-8085}"            # port on the NAS (8080 is often taken)
PROJECT="jikan-api"                         # docker compose project name
MONGO_CACHE_GB="${MONGO_CACHE_GB:-1.0}"     # MongoDB memory cache
# image versions: the ones jikan-rest's own docker-compose.yml uses
JIKAN_IMAGE="docker.io/jikanme/jikan-rest:latest"
MONGO_IMAGE="docker.io/mongo:focal"
REDIS_IMAGE="docker.io/redis:6-alpine"
TYPESENSE_IMAGE="docker.io/typesense/typesense:0.24.1"
# ------------------------------------------------------------------------------

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

# docker / docker compose (with sudo when the user can't reach Docker, e.g. Synology)
SUDO=""
if ! docker info >/dev/null 2>&1; then
    if sudo -n true 2>/dev/null || [ -t 0 ]; then SUDO="sudo"; fi
    if ! $SUDO docker info >/dev/null 2>&1; then
        echo "Docker is not running or not reachable (try: sudo $0 $*)" >&2
        exit 1
    fi
fi
if $SUDO docker compose version >/dev/null 2>&1; then
    COMPOSE="$SUDO docker compose -p $PROJECT"
elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE="$SUDO docker-compose -p $PROJECT"
else
    echo "Neither 'docker compose' nor 'docker-compose' found." >&2
    exit 1
fi

http_get() {   # http_get URL -> body on stdout, fails on error
    if command -v curl >/dev/null 2>&1; then curl -fsS --max-time 90 "$1"
    else wget -qO- -T 90 "$1"; fi
}

write_secrets() {
    mkdir -p secrets
    [ -f secrets/db_username.txt ]       || printf '%s' 'jikan'       > secrets/db_username.txt
    [ -f secrets/db_admin_username.txt ] || printf '%s' 'jikan_admin' > secrets/db_admin_username.txt
    for f in db_password db_admin_password redis_password typesense_api_key; do
        if [ ! -f "secrets/$f.txt" ]; then
            printf '%s' "$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 24)" > "secrets/$f.txt"
            echo "created secrets/$f.txt"
        fi
    done
    # Jikan runs as user 10001 in its container and must be able to read them
    chmod 755 secrets
    chmod 644 secrets/*.txt
}

write_config() {
    mkdir -p docker/config

    cat > docker/config/jikan-settings.conf <<'EOF'
APP_DEBUG=false
LOG_LEVEL=info
APP_ENV=production
CACHING=true
CACHE_DRIVER=redis
REDIS_HOST=redis
REDIS_PASSWORD__FILE=/run/secrets/redis_password
DB_CONNECTION=mongodb
DB_HOST=mongodb
DB_DATABASE=jikan
DB_USERNAME__FILE=/run/secrets/db_username
DB_ADMIN__FILE=/run/secrets/db_username
DB_PASSWORD__FILE=/run/secrets/db_password
SCOUT_DRIVER=typesense
SCOUT_QUEUE=false
TYPESENSE_HOST=typesense
TYPESENSE_PORT=8108
TYPESENSE_API_KEY__FILE=/run/secrets/typesense_api_key
CORS_MIDDLEWARE=true
MICROCACHING=true
MICROCACHING_EXPIRE=60
EOF

    cat > docker/mongo-init.js <<'EOF'
const userToCreate = fs.readFileSync('/run/secrets/db_username', 'utf8');
const userPassword = fs.readFileSync('/run/secrets/db_password', 'utf8');
db = db.getSiblingDB("admin");
db.createUser({ user: userToCreate, pwd: userPassword, roles: [{ role: "readWrite", db: "jikan" }] });
db = db.getSiblingDB("jikan");
db.createUser({ user: userToCreate, pwd: userPassword, roles: [{ role: "readWrite", db: "jikan" }] });
EOF

    # MongoDB, Redis and Typesense are only reachable inside the Docker network
    # (only Jikan talks to them); only Jikan's port is published on the NAS.
    cat > docker-compose.yml <<'EOF'
volumes:
  mongo-data: {}
  redis-data: {}
  typesense-data: {}

networks:
  jikan_network: {}

secrets:
  db_username:       { file: ./secrets/db_username.txt }
  db_password:       { file: ./secrets/db_password.txt }
  db_admin_username: { file: ./secrets/db_admin_username.txt }
  db_admin_password: { file: ./secrets/db_admin_password.txt }
  redis_password:    { file: ./secrets/redis_password.txt }
  typesense_api_key: { file: ./secrets/typesense_api_key.txt }

services:
  jikan_rest:
    restart: unless-stopped
    image: "__JIKAN_IMAGE__"
    user: "10001:10001"
    networks: [jikan_network]
    secrets: [db_username, db_password, typesense_api_key, redis_password]
    env_file: [./docker/config/jikan-settings.conf]
    ports:
      - '__JIKAN_PORT__:8080/tcp'
    hostname: jikan-rest-api
    healthcheck:
      test: ['CMD-SHELL', 'wget --spider -q "http://127.0.0.1:2114/health?plugin=http"']
      interval: 2s
      timeout: 2s
    depends_on:
      mongodb: { condition: service_healthy }
      redis: { condition: service_healthy }
      typesense: { condition: service_started }

  mongodb:
    restart: unless-stopped
    image: "__MONGO_IMAGE__"
    hostname: mongodb
    volumes:
      - mongo-data:/data/db
      - ./docker/mongo-init.js:/docker-entrypoint-initdb.d/mongo-init.js:ro
    command: "--wiredTigerCacheSizeGB __MONGO_CACHE_GB__"
    networks: [jikan_network]
    secrets: [db_username, db_password, db_admin_username, db_admin_password]
    environment:
      MONGO_INITDB_ROOT_USERNAME_FILE: /run/secrets/db_admin_username
      MONGO_INITDB_ROOT_PASSWORD_FILE: /run/secrets/db_admin_password
      MONGO_INITDB_DATABASE: jikan_admin
    healthcheck:
      test: ['CMD-SHELL', 'mongosh mongodb://localhost:27017 --quiet --eval "db.runCommand(\"ping\").ok"']
      interval: 30s
      timeout: 10s
      retries: 5

  redis:
    restart: unless-stopped
    image: "__REDIS_IMAGE__"
    hostname: redis
    secrets: [redis_password]
    networks: [jikan_network]
    command: ['/bin/sh', '-c', 'redis-server --requirepass "$$(cat /run/secrets/redis_password)"']
    volumes:
      - redis-data:/data:rw
    healthcheck:
      test: ['CMD-SHELL', 'redis-cli -a "$$(cat /run/secrets/redis_password)" ping | grep -q PONG']
      interval: 500ms
      timeout: 1s

  typesense:
    restart: unless-stopped
    image: "__TYPESENSE_IMAGE__"
    hostname: typesense
    entrypoint: /bin/sh
    secrets: [typesense_api_key]
    networks: [jikan_network]
    command: ['-c', 'TYPESENSE_API_KEY="$$(cat /run/secrets/typesense_api_key)" /opt/typesense-server --data-dir /data']
    volumes:
      - typesense-data:/data
EOF
    sed -i \
        -e "s|__JIKAN_IMAGE__|$JIKAN_IMAGE|" \
        -e "s|__MONGO_IMAGE__|$MONGO_IMAGE|" \
        -e "s|__REDIS_IMAGE__|$REDIS_IMAGE|" \
        -e "s|__TYPESENSE_IMAGE__|$TYPESENSE_IMAGE|" \
        -e "s|__JIKAN_PORT__|$JIKAN_PORT|" \
        -e "s|__MONGO_CACHE_GB__|$MONGO_CACHE_GB|" \
        docker-compose.yml
}

wait_ready() {
    echo "Waiting for Jikan on http://localhost:$JIKAN_PORT ..."
    for _ in $(seq 1 60); do
        if http_get "http://localhost:$JIKAN_PORT/" >/dev/null 2>&1; then
            echo "Jikan is up."
            return 0
        fi
        sleep 5
    done
    echo "Jikan did not come up within 5 minutes. Check: $0 logs" >&2
    return 1
}

run_test() {
    echo "Lookup MAL 34437 (fetched from MyAnimeList on the first call):"
    if http_get "http://localhost:$JIKAN_PORT/v4/anime/34437" | grep -o '"title":"[^"]*"' | head -1; then :
    else echo "  lookup failed"; fi
    echo "Search 'code geass' (needs the index, see: $0 index):"
    if http_get "http://localhost:$JIKAN_PORT/v4/anime?q=code%20geass&limit=3" | grep -o '"title":"[^"]*"' | head -3; then :
    else echo "  no search results yet (index not built?)"; fi
}

start() {
    $COMPOSE up -d
    wait_ready
}

case "${1:-}" in
    setup)
        write_secrets
        write_config
        $COMPOSE pull
        start
        run_test
        echo
        echo "Next: build the search index once with: $0 index"
        echo "Provider (.env): JIKAN_BASE_URL=http://<NAS-IP>:$JIKAN_PORT/v4"
        ;;
    start)
        start
        ;;
    stop)
        $COMPOSE down
        ;;
    status)
        $COMPOSE ps
        echo
        echo "--- indexer log (last 10 lines) ---"
        $COMPOSE exec jikan_rest sh -c "tail -n 10 /tmp/indexer.log 2>/dev/null || echo 'no indexer running / log empty'"
        ;;
    index)
        $COMPOSE exec -d jikan_rest sh -c "php /app/artisan indexer:anime >> /tmp/indexer.log 2>&1"
        echo "Indexer started in the background (takes a day or more). Progress: $0 status"
        ;;
    resume)
        $COMPOSE exec -d jikan_rest sh -c "php /app/artisan indexer:anime --resume >> /tmp/indexer.log 2>&1"
        echo "Indexer resumed in the background. Progress: $0 status"
        ;;
    update-index)
        $COMPOSE exec jikan_rest php /app/artisan indexer:incremental anime
        ;;
    update)
        write_config
        $COMPOSE pull
        start
        ;;
    logs)
        $COMPOSE logs -f jikan_rest
        ;;
    test)
        run_test
        ;;
    *)
        sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
        exit 1
        ;;
esac
