# cinteca.es (Next.js static export, the README's `npm run build:s3`) as an nginx image for the self-hosted platform
# (MainServer CI/CD, config path deploy/container.yml). The S3 + CloudFront hosting does not use this file.
# The platform builds without build arguments, secrets or credentials, so the one public value the export inlines is set
# here: the Cloudflare Turnstile site key (public by design: it is in the served pages). The contact form posts to the
# platform function (app's default endpoint); NEXT_PUBLIC_CONTACT_ENDPOINT is not set.
# --- Build ---
FROM node:22.23.3-bookworm AS build
WORKDIR /src
# Next.js starts (CIRCLE_NODE_TOTAL or the host's CPU count) - 1 build workers; the platform's builder sees every CPU of
# the server while the build is limited to its own: pin the parallelism (it changes nothing in the output).
ENV CI=true CIRCLE_NODE_TOTAL=2 NEXT_TELEMETRY_DISABLED=1 NODE_OPTIONS=--max-old-space-size=3072 \
    npm_config_update_notifier=false npm_config_fund=false npm_config_audit=false
COPY package.json package-lock.json ./
RUN npm ci || { rm -rf node_modules && npm ci; }
COPY . .
ENV BUILD_TARGET=s3 \
    NEXT_PUBLIC_TURNSTILE_SITE_KEY=0x4AAAAAADr5zrf9_WgjvEJU
# The export, then the checks the S3 build was published with: the home page, the platform contact function inlined in
# the client code, no address of the removed AWS Lambda.
RUN npm run build:s3 \
 && test -s out/index.html && test -s out/404.html \
 && grep -rqF 'fn-fyr62u.websites.cinteca.space' out/_next \
 && ! grep -rqF 'lambda-url' out \
 && grep -rqF "$NEXT_PUBLIC_TURNSTILE_SITE_KEY" out/_next
# --- Runtime: non-root nginx on port 8080 ---
FROM nginxinc/nginx-unprivileged:1.30-alpine
USER root
RUN rm -rf /usr/share/nginx/html/* /etc/nginx/conf.d/default.conf
COPY deploy/nginx.conf /etc/nginx/nginx.conf
COPY deploy/security-headers.conf /etc/nginx/security-headers.conf
COPY --from=build /src/out /usr/share/nginx/html
# No `nginx -t` here: run as root it leaves /tmp/*_temp folders the runtime user 101 cannot use (the cinteca.online and
# norwaike.com images never run it either).
RUN test -f /usr/share/nginx/html/index.html && rm -rf /tmp/*_temp /tmp/nginx.pid
USER 101
EXPOSE 8080
# The platform routes an instance only while this check passes.
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1
