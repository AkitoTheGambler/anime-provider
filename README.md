# Anime Metadata Provider for Plex

Gets titles, descriptions, episodes and artwork for your anime library in Plex, and groups
the shows of a franchise into collections. In Plex it shows up as the agent **Anime**.

## Choose a metadata source

Set `METADATA_SOURCE` in `.env` to one of these:

| `METADATA_SOURCE` | Data from | What you need |
|---|---|---|
| `jikan` | MyAnimeList, through [Jikan](https://jikan.moe) | your own Jikan server, its address in `JIKAN_BASE_URL` |
| `mal` | the official MyAnimeList API (no episode titles, no cast) | a MAL client ID in `MAL_CLIENT_ID` |
| `anidb` | AniDB (specials, tags, titles in many languages) | a [registered AniDB client](https://anidb.net/software/add) in `ANIDB_CLIENT` |

## Set up Jikan (only for `METADATA_SOURCE=jikan`)

The public Jikan API was shut down, so you need your own Jikan server. The `jikan` folder has a
helper script that sets up the official Jikan containers (Jikan, MongoDB, Redis and Typesense)
with Docker, including passwords and config files. It isn't part of the Jikan project.

**Windows** (port 8080):

```powershell
mkdir jikan-api; cd jikan-api
curl.exe -LO https://raw.githubusercontent.com/AkitoTheGambler/anime-provider/main/jikan/jikan-setup.ps1
.\jikan-setup.ps1 setup
```

If PowerShell refuses to run the script, allow scripts once with
`Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

**Linux or a NAS** (port 8085):

```bash
mkdir jikan-api && cd jikan-api
curl -LO https://raw.githubusercontent.com/AkitoTheGambler/anime-provider/main/jikan/jikan-nas.sh
chmod +x jikan-nas.sh
./jikan-nas.sh setup
```

`setup` creates the passwords and config files, starts Jikan and tests it. Then set
`JIKAN_BASE_URL` in the provider's `.env` to `http://host.docker.internal:8080/v4` (Windows) or
`http://<NAS IP>:8085/v4` (NAS).

Shows with an ID in the folder name work right away. Searching by title needs the search index,
which you build with the same script:

| Command | Runs | What it does | Takes |
|---|---|---|---|
| `index` | `indexer:anime` | Fetches **every** anime from MyAnimeList, from the very beginning | a day or more |
| `resume` | `indexer:anime --resume` | The same full run, but continues **where it stopped** instead of starting over | the rest of the run |
| `update-index` | `indexer:incremental anime` | Fetches only anime that are **new** since the last run | minutes |

Run `index` once after `setup`. If it gets interrupted (PC, NAS or Docker restart), run `resume`
instead, or it starts from zero. After that, run `update-index` now and then, e.g. weekly.

Two more commands of the script:

| Command | What it does |
|---|---|
| `status` | Shows whether the containers are running, plus the last lines of the index log, so you can see the progress of `index` |
| `update` | Downloads newer versions of the Jikan, MongoDB, Redis and Typesense images and restarts with them |

Don't run `update` while `index` is running, or `resume` starts from zero.

## Install with Docker

The image is `akitothegambler/anime-provider` (for amd64 and arm64).

**1. Download the two files** into a new folder:

```bash
mkdir anime-provider && cd anime-provider
curl -LO https://raw.githubusercontent.com/AkitoTheGambler/anime-provider/main/docker-compose.yml
curl -L -o .env https://raw.githubusercontent.com/AkitoTheGambler/anime-provider/main/.env.example
```

On Windows PowerShell 5.1, write `curl.exe` instead of `curl`.

**2. Fill in `.env`.** Every setting there has a comment and a default. You need at least:

- `PLEX_URL` and `PLEX_TOKEN` ([how to find your token](https://support.plex.tv/articles/204059436-finding-an-authentication-token-x-plex-token/))
- `METADATA_SOURCE` and what it needs (see the table above)

Inside the container, `localhost` means the container itself, not your computer. So for Plex
and Jikan, use one of these addresses:

| Plex / Jikan runs on | `PLEX_URL` | `JIKAN_BASE_URL` |
|---|---|---|
| the same machine | `http://host.docker.internal:32400` | `http://host.docker.internal:8080/v4` |
| another machine | `http://<its IP>:32400` | `http://<its IP>:8080/v4` |

Use the ports your Plex and Jikan actually listen on. If Plex itself runs in a container, also
set `PROVIDER_URL` to this machine's IP, e.g. `http://192.168.1.10:3000`, so Plex can reach the
provider.

On Linux or a NAS, also set `PUID` and `PGID` to your user and group (run `id` to see them), so
the files in the `cache` folder belong to you. The default is 1000.

**3. Start it:**

```bash
docker compose up -d
```

The `cache` folder is created on the first start.

### Change settings

Edit `.env`, then recreate the container. A normal restart keeps the old settings.

```bash
docker compose up -d --force-recreate
```

### Update

```bash
docker compose pull
docker compose up -d
docker image prune -f    # removes the old image
```

### Other ways to run it

**Settings in `docker-compose.yml` instead of `.env`**, e.g. to paste into Portainer or
Synology Container Manager:

```yaml
services:
  anime-provider:
    image: akitothegambler/anime-provider:latest
    container_name: anime-provider
    environment:
      - PUID=1000
      - PGID=1000
      - PLEX_URL=http://host.docker.internal:32400
      - PLEX_TOKEN=
      - PLEX_LIBRARY=Anime
      - METADATA_SOURCE=anidb
      - ANIDB_CLIENT=
      - ANIDB_CLIENT_VERSION=
      - MAL_CLIENT_ID=
      - JIKAN_BASE_URL=http://host.docker.internal:8080/v4
      # all other settings and their defaults: .env.example
    volumes:
      - ./cache:/app/cache
    ports:
      - 3000:3000
    extra_hosts:
      - "host.docker.internal:host-gateway"
    restart: unless-stopped
```

**Without compose:**

```bash
docker run -d --name anime-provider -p 3000:3000 \
  --add-host=host.docker.internal:host-gateway \
  --env-file .env -v ./cache:/app/cache \
  akitothegambler/anime-provider:latest
```

**Without Docker** (Node.js):

```bash
npm install
cp .env.example .env    # then fill in the settings
npm run build
npm start
```

## Set up Plex

1. When the provider starts with `PLEX_TOKEN` set, it adds itself to Plex. Without a token, add
   it yourself under **Settings → Metadata Agents → Add Provider**, with the address
   `http://<this machine>:3000`.
2. In Plex, go to **Settings → Metadata Agents → Add Agent** and choose **Anime** as the
   primary provider.
3. In your anime library, go to **Edit → Advanced → Agent**, choose that agent and refresh the
   metadata.

## How shows are matched

Normally the provider searches for the folder name. You can also put an ID in the folder name,
then it uses that show directly:

```
Code Geass (2019) {anidb-12566}
Show {mal-34437}
Show {anilist-97880}
```

`{anidb-…}` uses AniDB (if `ANIDB_CLIENT` is set), `{mal-…}` uses Jikan or MAL, and folders
without an ID use `METADATA_SOURCE`. IDs of other sites are translated with Fribb's anime list.
With `MATCH_SCORING=true`, search results are sorted by how well title and year fit, instead of
the order the site returns.

**Specials** in a `Specials` folder are matched by their S00 number. The numbers count all
related OVAs, specials and ONAs in the order they aired. To pick a specific entry, put its MAL ID
in the file name: `S00E03 {mal-25777}`, or `S00E03 {mal-25777-2}` for its episode 2.

## Collections

The provider groups the shows of a franchise into a collection, e.g. all seasons and movies of
one series. It writes them into Plex itself (this needs `PLEX_TOKEN`): 2 minutes after the start,
then every `COLLECTION_SYNC_HOURS` hours.

`COLLECTIONS` works like Plex's "Minimum automatic collection size":

- `disabled` (or empty): no collections
- `1` to `4`: how many shows of a franchise must be in your library before it gets a collection

`.env.example` uses `2`, so a franchise you only have one show of gets no collection. A collection
that falls below the minimum is removed again. Collections you made yourself are never touched.

If you change `METADATA_SOURCE`, shows still matched with the old source are switched to the new
one automatically. With `REMATCH_OUTDATED=false` they keep their old match and only get the
collection.

## AniDB

AniDB allows around 250 requests per IP per day.

## License

MIT, see [LICENSE](LICENSE). Based on the TMDB Example Provider template (ISC), whose notice is included there.
