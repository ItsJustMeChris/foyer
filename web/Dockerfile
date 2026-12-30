# Build from the repository root, because the web app shares its channel presets with the Mac app:
#   docker build -f web/Dockerfile -t foyer .
FROM node:24-alpine AS build
WORKDIR /src/web
COPY web/package.json web/package-lock.json ./
RUN npm ci --legacy-peer-deps
COPY shared /src/shared
COPY web ./
RUN npm run build

FROM node:24-alpine
WORKDIR /app
COPY --from=build /src/web/dist ./dist
COPY web/server ./server
USER node
ENV PORT=8080
EXPOSE 8080
HEALTHCHECK CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1
CMD ["node", "server/index.mjs"]
