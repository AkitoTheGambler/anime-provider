# Anime Metadata Provider for Plex

A Plex custom metadata provider for anime. Shows up in Plex as **Anime**.

| `METADATA_SOURCE` | Data from | Needs |
|---|---|---|
| `jikan` | MyAnimeList via [Jikan](https://jikan.moe) | a self-hosted Jikan instance in `JIKAN_BASE_URL` |
| `mal` | official MyAnimeList API v2 (no episode titles, no cast) | `MAL_CLIENT_ID` |
| `anidb` | AniDB HTTP API (specials, tags, localised titles) | a [registered client](https://anidb.net/software/add) in `ANIDB_CLIENT` |

## Setup

### Node.js

```bash
npm install
cp .env.example .env    # then fill in the settings
npm run build
npm start
```

### Docker

The image is on Docker Hub as `akitothegambler/anime-provider` (amd64 and arm64).

```bash
mkdir anime-provider && cd anime-provider
curl -LO https://raw.githubusercontent.com/AkitoTheGambler/anime-provider/main/docker-compose.yml
curl -L -o .env https://raw.githubusercontent.com/AkitoTheGambler/anime-provider/main/.env.example
# fill in .env (see below), then:
docker compose up -d
```

On Windows, write `curl.exe` instead of `curl` in PowerShell. All settings are in `.env`, with
comments and defaults; the compose file stays as it is. At least set `PLEX_URL` and `PLEX_TOKEN`,
`METADATA_SOURCE` with what it needs (see the table above), and on Docker the Plex and Jikan
addresses described below.

The `cache` folder is created on the first start and given to `PUID`/`PGID` (default 1000), so
there is nothing to set up by hand. On Linux / a NAS, set both in `.env` to your own user and group
(see `id`), so you own the cache files on the host too.

**Or: settings directly in `docker-compose.yml`,** without a `.env` file. Handy for a quick start
or for pasting into Portainer / Synology Container Manager:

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

**Or without compose:**

```bash
docker run -d --name anime-provider -p 3000:3000 \
  --add-host=host.docker.internal:host-gateway \
  --env-file .env -v ./cache:/app/cache \
  akitothegambler/anime-provider:latest
```

**Plex and Jikan addresses:** inside the container `localhost` is the container itself, not your
machine, so `localhost` doesn't work for Plex or Jikan there. Set both to one of these:

| Plex / Jikan runs on | `PLEX_URL` | `JIKAN_BASE_URL` |
|---|---|---|
| the same machine as the provider | `http://host.docker.internal:32400` | `http://host.docker.internal:8080/v4` |
| another machine | `http://<its IP>:32400` | `http://<its IP>:8080/v4` |

`host.docker.internal` works on Windows and macOS, and on Linux / a NAS through the
`extra_hosts` entry in `docker-compose.yml` (or `--add-host=host.docker.internal:host-gateway`
with `docker run`). Use the port your Plex / Jikan actually listens on.

If Plex itself runs in a container, also set `PROVIDER_URL` to this machine's IP
(e.g. `http://192.168.1.10:3000`), because that is the address Plex uses to reach the provider.

**Changing settings:** edit `.env` (or the `environment:` block), then recreate the container. A
plain restart keeps the old values.

```bash
docker compose up -d --force-recreate
```

**Updating** to the newest image:

```bash
docker compose pull
docker compose up -d
```

## Plex

1. With `PLEX_TOKEN` set ([how to find your token](https://support.plex.tv/articles/204059436-finding-an-authentication-token-x-plex-token/)),
   the provider registers itself in Plex on start. `PROVIDER_URL` is
   the address Plex reaches it under (default `http://localhost:3000`, `PORT` is added when
   the URL has no port). Or without a token, add it under **Settings → Metadata Agents → Add Provider**.
2. In Plex: **Settings → Metadata Agents → Add Agent**, choose **Anime** as the primary provider.
3. In the library: **Edit → Advanced → Agent**, choose that agent, then refresh the metadata.

## Matching

IDs in folder or file names are used directly, without a title search:

```
Code Geass (2019) {anidb-12566}
Show {anidb-12566}
Show {mal-34437}
Show {anilist-97880}
```

`{anidb-…}` folders use AniDB (if `ANIDB_CLIENT` is set), `{mal-…}` folders Jikan / MAL,
untagged folders `METADATA_SOURCE`. IDs of other sites are translated with Fribb's
`anime-list-full.json`. `MATCH_SCORING=true` re-ranks the search results by title and year
instead of keeping the API's order.

Specials in a show's `Specials` folder are matched by their S00 number, counted across all
related OVAs, specials and ONAs in air-date order. A MAL ID in the file name picks the entry
instead: `S00E03 {mal-25777}`, or `S00E03 {mal-25777-2}` for episode 2 of an entry with several.

## Collections

Plex ignores provider collections in TV libraries, so the provider
writes them into Plex itself (needs `PLEX_TOKEN`): 2 minutes after start and every
`COLLECTION_SYNC_HOURS`.

`COLLECTIONS` works like Plex's "Minimum automatic collection size": `disabled` (also when not set),
or `1`–`4`, the number of shows of a franchise in your library before its collection is created.
`.env.example` uses `2`, so a franchise you only have one show of gets no collection. A collection
that drops below the minimum is removed again; collections you made yourself are never touched.

Shows still matched with the other ID type (after changing `METADATA_SOURCE`)
are re-matched to their counterpart from Fribb's ID list; with `REMATCH_OUTDATED=false` they keep
their ID and only get the counterpart's collection.

## AniDB

AniDB bans clients that ask too often. The provider sends at most one request every
`ANIDB_REQUEST_INTERVAL_MS` (min. 2000) and requests each anime at most once per
`ANIDB_CACHE_HOURS`. **Don't delete `cache/anidb/`**, it is what keeps it within those limits.

## License

MIT, see [LICENSE](LICENSE). Based on the TMDB Example Provider template (ISC), whose notice is included there.
