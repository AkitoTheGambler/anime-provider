# --- build: compile TypeScript to dist/
FROM node:24-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
# install scripts are only needed by the test tooling, not by the build
RUN npm ci --ignore-scripts
COPY tsconfig.json ./
COPY src ./src
RUN npx tsc -p .

# --- runtime: production dependencies + compiled code only
FROM node:24-alpine
WORKDIR /app
ENV NODE_ENV=production
# su-exec: the entrypoint starts as root, fixes the owner of the cache and then runs as PUID:PGID
RUN apk add --no-cache su-exec
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts && npm cache clean --force
COPY --from=build /app/dist ./dist
# AniDB data, title dump and Fribb's lists are cached here
RUN mkdir -p /app/cache && chown node:node /app/cache
VOLUME /app/cache
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
# a checkout on Windows can turn the script's line endings into CRLF, which sh can't run
RUN sed -i 's/\r$//' /usr/local/bin/docker-entrypoint.sh && chmod +x /usr/local/bin/docker-entrypoint.sh
# no USER here: the entrypoint switches to PUID:PGID (default 1000:1000) itself
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s \
  CMD wget -qO- "http://127.0.0.1:${PORT:-3000}/health" > /dev/null || exit 1
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["node", "dist/server.js"]
