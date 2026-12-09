  # Profile `cron` (your card's "Runs scheduled tasks: yes"): supercronic and the crontab at
  # /etc/supercronic/crontab, both in your image.
  scheduler:
    image: ${COMPOSE_PROJECT_NAME}-backend:dev
    build:
      target: dev
    command: ["supercronic", "/etc/supercronic/crontab"]
