# Server image (API + worker). Build from the repository root:
#   docker build -f server/Dockerfile -t sarthi-rakshak-server .
# Settings are never baked in: pass them as environment variables (see .env.example).
FROM node:24-alpine AS build
WORKDIR /repo
RUN corepack enable
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml .npmrc ./
COPY packages/shared/package.json packages/shared/
COPY server/package.json server/
RUN pnpm install --frozen-lockfile --filter server... 
COPY packages/shared packages/shared
COPY server server
RUN pnpm --filter server build

FROM node:24-alpine AS run
WORKDIR /repo
RUN corepack enable && addgroup -S app && adduser -S app -G app
ENV NODE_ENV=production
COPY --from=build /repo /repo
USER app
WORKDIR /repo/server
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD wget -qO- http://127.0.0.1:3000/health || exit 1
# Database changes first, then the server (the background worker runs inside it).
CMD ["sh", "-c", "node dist/database/migrate.js latest && node dist/main.js"]
