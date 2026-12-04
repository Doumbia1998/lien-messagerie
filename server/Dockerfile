# Étape 1 : version web de l'app (PWA pour iPhone et navigateurs)
FROM ghcr.io/cirruslabs/flutter:3.50.1 AS web
WORKDIR /src/app
COPY app/ ./
RUN flutter pub get && flutter build web --release --no-web-resources-cdn

# Étape 2 : serveur Node.js
FROM node:22-alpine
WORKDIR /srv
COPY server/package.json server/package-lock.json ./
RUN npm ci --omit=dev
COPY server/src ./src
COPY --from=web /src/app/build/web ./web
ENV AXIS_DATA_DIR=/data AXIS_WEB_DIR=/srv/web PORT=8080
RUN mkdir -p /data && chown node:node /data
VOLUME /data
EXPOSE 8080
USER node
CMD ["node", "--no-warnings", "src/index.ts"]
