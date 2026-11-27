# Variants of a minimal backend for tests/image-gate.sh, by build argument.
FROM python:3.12-alpine AS app
ARG HEALTH=ok TERM_MODE=handle MIGRATE=exec SLOW=no
COPY server.py /srv/server.py
RUN if [ "$MIGRATE" != absent ]; then printf '#!/bin/sh\necho migrate\n' > /usr/local/bin/oliva-migrate; fi; \
    if [ "$MIGRATE" = exec ]; then chmod +x /usr/local/bin/oliva-migrate; fi
ENV HEALTH=$HEALTH TERM_MODE=$TERM_MODE SLOW=$SLOW
HEALTHCHECK CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost/health').status == 200 else 1)"
CMD ["python", "/srv/server.py"]

FROM app AS prod
ARG SEED_IN_PROD=no PROBE_IN_PROD=no
RUN if [ "$SEED_IN_PROD" = yes ]; then printf '#!/bin/sh\necho seed\n' > /usr/local/bin/oliva-seed && chmod +x /usr/local/bin/oliva-seed; fi; \
    if [ "$PROBE_IN_PROD" = yes ]; then printf '#!/bin/sh\necho probe\n' > /usr/local/bin/oliva-probe && chmod +x /usr/local/bin/oliva-probe; fi

FROM app AS staging
ARG SEED_IN_STAGING=yes
RUN if [ "$SEED_IN_STAGING" = yes ]; then printf '#!/bin/sh\necho seed\n' > /usr/local/bin/oliva-seed && chmod +x /usr/local/bin/oliva-seed; fi
