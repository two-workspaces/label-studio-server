# Label Studio Community from its official image (Alpine, Python 3.13, uWSGI and nginx inside).
# Postgres runs as its own service. Bump the tag to upgrade: the start script migrates the
# database before the app serves.
FROM heartexlabs/label-studio:1.23.2

USER root

# Railway wrapper: checks, notice page, owner account, nginx + uWSGI in one container
# (see railway/entrypoint.sh).
COPY railway/ /usr/local/share/railway/

# Upstream's own nginx and uWSGI files with a few lines changed. Every change is checked, so
# the build fails if upstream renames a line instead of silently dropping the change:
#   nginx  one worker (auto counts the host's cores), the app on loopback, 10-minute requests
#          (exports of big projects), logs that a non-root user can write, the login limit
#   uWSGI  loopback only, no stats port, time for running requests when a worker is recycled
RUN set -eux; \
    edit() { grep -qE -- "$2" "$1"; sed -i -E "s~$2~$3~" "$1"; }; \
    n=/etc/nginx/nginx.conf; \
    edit $n '^worker_processes auto;' 'worker_processes 1;'; \
    edit $n 'access_log /dev/stdout json_detailed;' 'access_log off;'; \
    edit $n 'error_log /dev/stderr info;' 'error_log stderr warn;'; \
    edit $n 'include resolv.conf;' 'include resolv.conf;\n  include /usr/local/share/railway/nginx-login-limit.conf;'; \
    edit $n '^( *)listen +8085;' '\1listen 8085;\n\1limit_req zone=railway_login burst=15 nodelay;\n\1limit_req_status 429;'; \
    edit $n 'client_max_body_size 200m;' 'client_max_body_size 200m;'; \
    edit $n 'proxy_read_timeout 90;' 'proxy_read_timeout 600;'; \
    edit $n 'proxy_send_timeout 90;' 'proxy_send_timeout 600;'; \
    edit $n ' send_timeout 90;' ' send_timeout 600;'; \
    edit $n 'proxy_pass http://localhost:8000/;' 'proxy_pass http://127.0.0.1:8000/;'; \
    u=/label-studio/deploy/uwsgi.ini; \
    edit $u '^http = :8000' 'http = 127.0.0.1:8000'; \
    edit $u '^stats = :1717' ''; \
    edit $u '^stats-http = true' ''; \
    edit $u '^http-timeout = 300' 'http-timeout = 600'; \
    edit $u '^reload-mercy = 3' 'reload-mercy = 15'; \
    edit $u '^worker-reload-mercy = 3' 'worker-reload-mercy = 120'; \
    grep -q '^if-env = UWSGI_PROCESSES' $u; \
    grep -q '^if-env = UWSGI_WORKER_HARAKIRI' $u; \
    cat /usr/local/share/railway/settings.py >> /label-studio/label_studio/core/settings/label_studio.py; \
    test -x /label-studio/deploy/docker-entrypoint.d/common/10-configure-nginx.sh; \
    chmod 0755 /usr/local/share/railway/entrypoint.sh; \
    bash -n /usr/local/share/railway/entrypoint.sh; \
    for f in db notice seed settings; do python3 -c "import ast,sys; ast.parse(open(sys.argv[1]).read())" /usr/local/share/railway/$f.py; done

# Defaults that stay safe even if a variable is deleted in Railway:
#   sign-up only with an invitation link, no file serving from the container's disk, no
#   requests to private addresses, cookies over https only, no analytics and no error
#   reports to HumanSignal (both are on upstream).
ENV DJANGO_DB=default \
    LABEL_STUDIO_DISABLE_SIGNUP_WITHOUT_LINK=true \
    LABEL_STUDIO_LOCAL_FILES_SERVING_ENABLED=false \
    SSRF_PROTECTION_ENABLED=true \
    ML_BLOCK_LOCAL_IP=true \
    SESSION_COOKIE_SECURE=1 \
    COLLECT_ANALYTICS=false \
    SENTRY_DSN= \
    FRONTEND_SENTRY_DSN= \
    LATEST_VERSION_CHECK=false \
    LOG_LEVEL=WARNING

EXPOSE 8080
ENTRYPOINT ["/usr/local/share/railway/entrypoint.sh"]
CMD []
