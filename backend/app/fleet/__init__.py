"""IT rollout: the one-line Kontaa CLI a school's IT person pastes into a terminal.

The script (served by ``app.api.fleet``) finds the installed app and its data,
backs the data up, sends every database to this server — which replays the
changes that never reached the cloud — and then installs the newest published
build. Each step is reported here so the admin panel can show it live.
"""
