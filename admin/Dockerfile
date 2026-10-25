# Build context is the repository root, not this directory, because the licence
# public key lives with the app at assets/keys/public.pem:
#
#   docker build -f admin/Dockerfile -t kontaa-admin .
#
# The root .dockerignore trims that context back down to what is needed. It is the
# root file rather than a BuildKit-style admin/Dockerfile.dockerignore so this image
# also builds on a Docker without buildx, where only the root file is read.

FROM node:24-slim AS deps
WORKDIR /app
COPY admin/package.json admin/package-lock.json ./
RUN npm ci --no-audit --no-fund

FROM node:24-slim AS build
WORKDIR /app
ENV NEXT_TELEMETRY_DISABLED=1
COPY --from=deps /app/node_modules ./node_modules
COPY admin/ ./
# The panel verifies a key against the same public half the app bundles, so it has
# to be in the image. It is not a secret and it changes only when the signing pair
# is rotated; nothing in the build reads it, so it is copied for the runner stage.
COPY assets/keys/public.pem ./keys/public.pem
# No environment is needed to build: every setting is read per request, and a build
# that baked one in would be a build that only works on one host.
RUN npm run build

FROM node:24-slim AS runner
WORKDIR /app
ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    PORT=3000 \
    HOSTNAME=0.0.0.0 \
    KONTAA_LICENCE_PUBLIC_KEY_PATH=/app/keys/public.pem

RUN groupadd --system --gid 1001 nodejs \
    && useradd --system --uid 1001 --gid nodejs --shell /usr/sbin/nologin nextjs

# `output: "standalone"` in next.config.ts produces a self-contained server; the
# static chunks and public files are kept out of it by design and copied in here.
COPY --from=build --chown=nextjs:nodejs /app/.next/standalone ./
COPY --from=build --chown=nextjs:nodejs /app/.next/static ./.next/static
COPY --from=build --chown=nextjs:nodejs /app/public ./public
COPY --from=build --chown=nextjs:nodejs /app/keys ./keys

USER nextjs
EXPOSE 3000

# /login answers 200 with no session, so it is the cheapest honest liveness probe.
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3000)+'/login').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "server.js"]
