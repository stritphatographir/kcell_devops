FROM nginxinc/nginx-unprivileged:1.27-alpine

ARG GIT_SHA=local

USER root
COPY nginx.conf /etc/nginx/nginx.conf
COPY html/index.html /usr/share/nginx/html/index.html
RUN sed -i "s/__GIT_SHA__/${GIT_SHA}/g" /usr/share/nginx/html/index.html
USER 101

EXPOSE 8080 8081

HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1
