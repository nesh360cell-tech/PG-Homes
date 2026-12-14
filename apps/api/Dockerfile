FROM node:22-bookworm-slim AS build

WORKDIR /workspace
RUN apt-get update \
    && apt-get install -y --no-install-recommends openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY package.json package-lock.json ./
COPY apps/api/package.json apps/api/package.json
RUN npm ci

COPY apps/api apps/api
RUN DATABASE_URL=postgresql://build:build@localhost:5432/build \
    npm run build --workspace=apps/api

FROM node:22-bookworm-slim AS runtime

WORKDIR /workspace
ENV NODE_ENV=production
# Runtime communication secrets:
# COMMUNICATIONS_ENCRYPTION_KEY (required for owner SMTP credential storage)
# COMMUNICATIONS_ENCRYPTION_KEY_VERSION (optional, defaults to 1)
# COMMUNICATIONS_ALLOW_PRIVATE_SMTP (optional; enable only for trusted local mail catchers)
RUN apt-get update \
    && apt-get install -y --no-install-recommends openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY package.json package-lock.json ./
COPY apps/api/package.json apps/api/package.json
COPY apps/api/prisma apps/api/prisma
COPY apps/api/prisma.config.ts apps/api/prisma.config.ts
RUN npm ci --omit=dev

COPY --from=build /workspace/apps/api/dist apps/api/dist

USER node

EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD node -e "fetch('http://127.0.0.1:3000/api/v1/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "apps/api/dist/main.js"]
