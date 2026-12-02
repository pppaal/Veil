FROM node:22-alpine

ENV PNPM_HOME=/pnpm
ENV PATH=$PNPM_HOME:$PATH

RUN corepack enable

WORKDIR /workspace

COPY package.json pnpm-lock.yaml pnpm-workspace.yaml tsconfig.base.json ./
COPY packages/shared/package.json packages/shared/package.json
COPY packages/contracts/package.json packages/contracts/package.json
COPY apps/api/package.json apps/api/package.json

RUN pnpm install --frozen-lockfile

COPY packages packages
COPY apps/api apps/api
# main.ts mounts apps/web-demo as a static directory at /demo when not in
# production mode. Without this copy the demo container ships a 404 at /demo/.
COPY apps/web-demo apps/web-demo

RUN ./node_modules/.bin/tsc -p packages/shared/tsconfig.json \
  && ./node_modules/.bin/tsc -p packages/contracts/tsconfig.json \
  && ./apps/api/node_modules/.bin/prisma generate --schema apps/api/prisma/schema.prisma \
  && ./node_modules/.bin/tsc -p apps/api/tsconfig.build.json

WORKDIR /workspace/apps/api

# A Windows checkout made before .gitattributes pinned *.sh to LF has CRLF
# line endings here, and the kernel then looks for "/bin/sh\r": the container
# exits with "/usr/local/bin/docker-entrypoint.sh: exec: line 11:
# ./docker-entrypoint.sh: not found" and restarts forever. Strip the carriage returns so such a copy still builds a
# working image (scripts/policy-check.mjs keeps this step).
RUN sed -i 's/\r$//' docker-entrypoint.sh && chmod +x docker-entrypoint.sh

EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD wget -qO- http://127.0.0.1:3000/v1/health || exit 1

CMD ["./docker-entrypoint.sh"]
