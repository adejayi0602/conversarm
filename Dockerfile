# syntax=docker/dockerfile:1
# One image: the API serves the built React app. Multi-stage so build tools never reach production.

# ---- 1. Frontend: build the React app ----
FROM node:22-alpine AS web
WORKDIR /web
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY frontend/ ./
RUN npx vite build

# ---- 2. Backend: compile TypeScript ----
FROM node:22-alpine AS api-build
WORKDIR /api
COPY backend/package.json backend/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY backend/tsconfig.json backend/tsconfig.build.json ./
COPY backend/src ./src
RUN npm run build

# ---- 3. Backend production dependencies only ----
FROM node:22-alpine AS api-deps
WORKDIR /api
COPY backend/package.json backend/package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund

# ---- 4. Runtime: small, non-root ----
FROM node:22-alpine
ARG APP_VERSION=dev
ENV NODE_ENV=production \
    PORT=3000 \
    APP_VERSION=${APP_VERSION} \
    STATIC_DIR=/app/public
WORKDIR /app
# The app runs with `node` only. Remove npm, npx and corepack: less to patch, and less for an attacker to use.
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
           /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack
COPY --from=api-deps /api/node_modules ./node_modules
COPY --from=api-build /api/dist ./dist
COPY backend/migrations ./migrations
COPY backend/package.json ./
COPY --from=web /web/dist ./public
# Amazon's certificate bundle, so the connection to RDS is encrypted AND the server's identity is verified (DB_SSL_CA).
ADD --chmod=644 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /app/rds-ca.pem
LABEL org.opencontainers.image.title="followup-desk" org.opencontainers.image.version="${APP_VERSION}"
USER node
EXPOSE 3000
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD wget -qO- "http://127.0.0.1:${PORT}/healthz" >/dev/null || exit 1
# Apply migrations (one process at a time, thanks to an advisory lock), then start. exec so the app gets SIGTERM.
CMD ["sh", "-c", "node dist/migrate.js && exec node dist/server.js"]
