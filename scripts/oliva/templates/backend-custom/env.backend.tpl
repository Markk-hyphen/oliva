# .env.backend: tracked, NON-SECRET defaults for every service built from backend/Dockerfile.
# Loaded after .env, so a value here overrides .env. Secrets never go here: they live in .env
# (./oliva env init), and a real one in this file goes public with the first push.
#
# {{APP_NAME}} has its own backend (backend=custom): the default backend's variables (FrankenPHP,
# Caddy) are gone from this file. Add your backend's non-secret settings below.

# The realtime hub, by name on the app network (used only with the `realtime` profile). Your backend
# publishes to MERCURE_URL with a JWT signed by MERCURE_PUBLISHER_JWT_KEY (in .env).
MERCURE_URL=http://realtime/.well-known/mercure
MERCURE_PUBLIC_URL=http://localhost/.well-known/mercure
