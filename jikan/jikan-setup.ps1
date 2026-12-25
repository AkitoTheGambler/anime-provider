<#
Self-hosted Jikan REST API (v4) on Windows: Jikan + MongoDB + Redis + Typesense.
Same setup as jikan-nas.sh, as one PowerShell script that creates every file it needs.
Based on jikan-me/jikan-rest docker-compose.yml (MIT).

  .\jikan-setup.ps1 setup          first install: passwords, config files, start, test
  .\jikan-setup.ps1 start | stop   start / stop all containers (data is kept)
  .\jikan-setup.ps1 status         containers + last lines of the indexer log
  .\jikan-setup.ps1 index          build the anime search index (once, takes a day or more)
  .\jikan-setup.ps1 resume         continue the index after a PC / Docker restart
  .\jikan-setup.ps1 update-index   add new / changed anime to the index (e.g. weekly)
  .\jikan-setup.ps1 update         rewrite the config, pull newer images and restart
  .\jikan-setup.ps1 logs           follow the Jikan log (Ctrl+C to stop)
  .\jikan-setup.ps1 test           test lookup + search

Provider (.env): JIKAN_BASE_URL=http://localhost:8080/v4
Requires Docker Desktop. Existing passwords in .\secrets\ are never replaced, so running
setup again in a folder that already has data keeps that data.
#>
param(
    [Parameter(Position = 0)]
    [ValidateSet('setup', 'start', 'stop', 'status', 'index', 'resume', 'update-index', 'update', 'logs', 'test', 'help')]
    [string]$Command = 'help',

    [int]$Port = 8080,              # port on this PC
    [string]$MongoCacheGB = '1.0'   # MongoDB memory cache
)
$ErrorActionPreference = 'Stop'

# --- settings -----------------------------------------------------------------
$Project = 'jikan-api'   # docker compose project name; the volumes are named after it
# image versions: the ones jikan-rest's own docker-compose.yml uses
$JikanImage     = 'docker.io/jikanme/jikan-rest:latest'
$MongoImage     = 'docker.io/mongo:focal'
$RedisImage     = 'docker.io/redis:6-alpine'
$TypesenseImage = 'docker.io/typesense/typesense:0.24.1'
# ------------------------------------------------------------------------------

Set-Location $PSScriptRoot

function Invoke-Compose {
    & docker compose -p $Project @args
    if ($LASTEXITCODE -ne 0) { throw "docker compose $($args -join ' ') failed (see output above)." }
}

# UTF-8 without BOM and with LF line endings, so the containers read the files exactly as written.
function Write-TextFile([string]$Path, [string]$Content) {
    $dir = Split-Path -Parent $Path
    if ($dir) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $full = Join-Path $PSScriptRoot $Path
    [IO.File]::WriteAllText($full, ($Content -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
}

function New-Secret([int]$Length = 24) {
    $chars = [char[]](48..57 + 65..90 + 97..122)
    $bytes = New-Object byte[] $Length
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

function Write-Secrets {
    $secrets = [ordered]@{
        db_username       = 'jikan'
        db_admin_username = 'jikan_admin'
        db_password       = $null
        db_admin_password = $null
        redis_password    = $null
        typesense_api_key = $null
    }
    foreach ($name in $secrets.Keys) {
        $file = "secrets\$name.txt"
        if (-not (Test-Path $file)) {
            $value = if ($secrets[$name]) { $secrets[$name] } else { New-Secret }
            Write-TextFile $file $value   # no trailing newline
            Write-Host "created $file"
        }
    }
    Write-TextFile '.gitignore' "secrets/`n"
}

function Write-Config {
    Write-TextFile 'docker\config\jikan-settings.conf' @'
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

'@

    Write-TextFile 'docker\mongo-init.js' @'
const userToCreate = fs.readFileSync('/run/secrets/db_username', 'utf8');
const userPassword = fs.readFileSync('/run/secrets/db_password', 'utf8');
db = db.getSiblingDB("admin");
db.createUser({ user: userToCreate, pwd: userPassword, roles: [{ role: "readWrite", db: "jikan" }] });
db = db.getSiblingDB("jikan");
db.createUser({ user: userToCreate, pwd: userPassword, roles: [{ role: "readWrite", db: "jikan" }] });

'@

    # MongoDB, Redis and Typesense are only reachable inside the Docker network
    # (only Jikan talks to them); only Jikan's port is published.
    $compose = @'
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

'@
    $values = [ordered]@{
        '__JIKAN_IMAGE__'     = $JikanImage
        '__MONGO_IMAGE__'     = $MongoImage
        '__REDIS_IMAGE__'     = $RedisImage
        '__TYPESENSE_IMAGE__' = $TypesenseImage
        '__JIKAN_PORT__'      = [string]$Port
        '__MONGO_CACHE_GB__'  = $MongoCacheGB
    }
    foreach ($key in $values.Keys) { $compose = $compose.Replace($key, $values[$key]) }
    Write-TextFile 'docker-compose.yml' $compose
}

function Assert-Docker {
    # Windows PowerShell 5.1 turns redirected stderr of a program into an error under 'Stop'.
    $ErrorActionPreference = 'Continue'
    docker info *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Docker Desktop is not running. Start it and run this script again.' }
}

function Wait-Ready {
    Write-Host "Waiting for Jikan on http://localhost:$Port ..."
    for ($i = 0; $i -lt 60; $i++) {
        try {
            $r = Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 "http://localhost:$Port/"
            if ($r.StatusCode -eq 200) { Write-Host 'Jikan is up.'; return }
        } catch { }
        Start-Sleep -Seconds 5
    }
    throw "Jikan did not come up within 5 minutes. Check: .\jikan-setup.ps1 logs"
}

function Invoke-Test {
    Write-Host 'Lookup MAL 34437 (fetched from MyAnimeList on the first call):'
    try {
        $a = Invoke-RestMethod -TimeoutSec 90 "http://localhost:$Port/v4/anime/34437"
        Write-Host "  OK: $($a.data.title)"
    } catch { Write-Warning "  lookup failed: $($_.Exception.Message)" }

    Write-Host "Search 'code geass' (needs the index, see: .\jikan-setup.ps1 index):"
    try {
        $s = Invoke-RestMethod -TimeoutSec 90 "http://localhost:$Port/v4/anime?q=code%20geass&limit=3"
        if ($s.data.Count -gt 0) { $s.data | ForEach-Object { Write-Host "  $($_.title)" } }
        else { Write-Host '  no search results yet (index not built?)' }
    } catch { Write-Warning "  search failed: $($_.Exception.Message)" }
}

function Start-Jikan {
    Invoke-Compose up -d
    Wait-Ready
}

if ($Command -ne 'help') { Assert-Docker }

switch ($Command) {
    'setup' {
        Write-Secrets
        Write-Config
        Invoke-Compose pull
        Start-Jikan
        Invoke-Test
        Write-Host ''
        Write-Host 'Next: build the search index once with: .\jikan-setup.ps1 index'
        Write-Host "Provider (.env): JIKAN_BASE_URL=http://localhost:$Port/v4"
    }
    'start' { Start-Jikan }
    'stop' { Invoke-Compose stop }
    'status' {
        Invoke-Compose ps
        Write-Host ''
        Write-Host '--- indexer log (last 10 lines) ---'
        & docker compose -p $Project exec jikan_rest sh -c "tail -n 10 /tmp/indexer.log 2>/dev/null || echo 'no indexer running / log empty'"
    }
    'index' {
        Invoke-Compose exec -d jikan_rest sh -c 'php /app/artisan indexer:anime >> /tmp/indexer.log 2>&1'
        Write-Host 'Indexer started in the background (takes a day or more). Progress: .\jikan-setup.ps1 status'
    }
    'resume' {
        Invoke-Compose exec -d jikan_rest sh -c 'php /app/artisan indexer:anime --resume >> /tmp/indexer.log 2>&1'
        Write-Host 'Indexer resumed in the background. Progress: .\jikan-setup.ps1 status'
    }
    'update-index' { Invoke-Compose exec jikan_rest php /app/artisan indexer:incremental anime }
    'update' {
        Write-Config
        Invoke-Compose pull
        Start-Jikan
    }
    'logs' { & docker compose -p $Project logs -f jikan_rest }
    'test' { Invoke-Test }
    'help' { Get-Content $PSCommandPath | Select-Object -Skip 1 -First 18 | ForEach-Object { Write-Host $_ } }
}
