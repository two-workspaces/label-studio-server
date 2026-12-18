

# ---- Railway wrapper (appended to Label Studio's settings by the Dockerfile) ----
# A separate settings module that imports this one doesn't work: upstream reads
# django.conf.settings while this file is still loading.
import os

# The edge ends TLS and speaks http to the container; without this every form post from
# the browser fails the CSRF origin check.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")

_origins = list(CSRF_TRUSTED_ORIGINS or [])
for _origin in (
    os.environ.get("LABEL_STUDIO_HOST", "").rstrip("/"),
    "https://" + os.environ.get("RAILWAY_PUBLIC_DOMAIN", ""),
):
    if _origin.startswith(("http://", "https://")) and len(_origin) > 8 and _origin not in _origins:
        _origins.append(_origin)
CSRF_TRUSTED_ORIGINS = _origins

# Keep a database connection for a minute and check it before use, so a Postgres restart
# doesn't fail the next requests.
DATABASES["default"].update(
    CONN_MAX_AGE=60,
    CONN_HEALTH_CHECKS=True,
    OPTIONS={"connect_timeout": 10, "keepalives_idle": 30, "keepalives_interval": 10, "keepalives_count": 3},
)
