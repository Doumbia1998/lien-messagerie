# Étape 1 : version web de l'app (PWA pour iPhone et navigateurs)
# Flutter est téléchargé depuis le dépôt officiel (version figée) : aucune image tierce nécessaire.
FROM debian:bookworm-slim AS web
ARG FLUTTER_VERSION=3.50.1
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git xz-utils unzip \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
    | tar -xJ -C /opt \
 && git config --global --add safe.directory /opt/flutter
ENV PATH="/opt/flutter/bin:${PATH}"
RUN flutter config --no-analytics --no-cli-animations >/dev/null && flutter precache --web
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
# Texte des versions : l'appli web y lit si une version ne concerne que l'Espace propriétaire.
COPY docs/NOUVEAUTES.md ./web/nouveautes.md
ENV AXIS_DATA_DIR=/data AXIS_WEB_DIR=/srv/web PORT=8080
RUN mkdir -p /data && chown node:node /data
VOLUME /data
EXPOSE 8080
USER node
CMD ["node", "--no-warnings", "src/index.ts"]
