# Upstream's official Nogon image, pinned. The -root variant because a Railway volume is
# mounted owned by root, and the default image runs as UID 65532, which can't write to it.
FROM ghcr.io/asciimoo/nogon:v0.22.0-root

# httpd for the notice page shown when the configuration is broken.
RUN apk add --no-cache busybox-extras

# One Railway volume at /data holds everything: the search index, the database, saved
# settings and rules. An optional /data/config.yml is picked up from the working directory.
ENV NOGON_DATA_DIR=/data
WORKDIR /data

COPY --chmod=0755 railway-entrypoint.sh /usr/local/bin/railway-entrypoint.sh
ENTRYPOINT ["/usr/local/bin/railway-entrypoint.sh"]
