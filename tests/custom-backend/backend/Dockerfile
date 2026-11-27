# The control backend (tests/custom-backend): Python, not PHP, honouring Oliva's backend contract.
# One stage, `app`, and Oliva's three targets as aliases, like the scaffold of ./oliva init --backend=custom.
FROM python:3.12-alpine3.20 AS app
RUN apk add --no-cache postgresql16-client
WORKDIR /srv
COPY server.py ./
COPY --chmod=755 oliva-migrate /usr/local/bin/oliva-migrate
EXPOSE 80
HEALTHCHECK --interval=5s --start-period=10s CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost/health').status == 200 else 1)"
CMD ["python", "-u", "/srv/server.py"]

FROM app AS prod

FROM app AS staging
# The seed and the probes: here and in dev, never in prod.
COPY --chmod=755 oliva-seed /usr/local/bin/oliva-seed
COPY probe.py ./
RUN printf '#!/bin/sh\nexec python /srv/probe.py "$@"\n' > /usr/local/bin/oliva-probe && chmod +x /usr/local/bin/oliva-probe \
    && touch /srv/oliva-probes

FROM staging AS dev
COPY test_server.py ./
RUN printf '#!/bin/sh\ncd /srv && exec python -m unittest -v test_server\n' > /usr/local/bin/oliva-test && chmod +x /usr/local/bin/oliva-test
