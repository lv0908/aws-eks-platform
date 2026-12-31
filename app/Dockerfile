# Small static site served by nginx as a non-root user.
# Built on plain Alpine with Alpine's own nginx package, so each build picks up
# the latest security fixes from Alpine.
FROM alpine:3.25

ARG APP_VERSION=local

RUN apk upgrade --no-cache \
 && apk add --no-cache nginx \
 && mkdir -p /usr/share/nginx/html

COPY nginx.conf /etc/nginx/nginx.conf
COPY default.conf /etc/nginx/http.d/default.conf
COPY site/ /usr/share/nginx/html/
RUN echo "${APP_VERSION}" > /usr/share/nginx/html/version.txt \
 && chmod -R a+rX /usr/share/nginx/html /etc/nginx

# A dedicated user with a high UID, so it can't match a real user on the node.
# The pod runs with a read-only root filesystem and mounts an emptyDir at /tmp,
# which is where nginx writes its pid file and temp files.
RUN addgroup -S -g 10001 web \
 && adduser -S -D -H -u 10001 -G web web
USER 10001:10001

EXPOSE 8080

# Kubernetes ignores HEALTHCHECK and uses the probes in the chart instead.
# It is here for `docker run`.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD wget -q -O /dev/null http://localhost:8080/health || exit 1

# -e stderr: log startup errors to stderr instead of a file, so the root filesystem can stay read-only.
CMD ["nginx", "-e", "stderr", "-g", "daemon off;"]
