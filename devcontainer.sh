#!/usr/bin/env bash
# Run AGY in a sandboxed Docker container.
#
# Mounts:
#   /workspace             ← host repo (changes persist on host)
#   /root/.gemini/antigravity-cli ← AGY config, brain, skills, credentials
#                            (persisted in ~/agy-data on the host across restarts)
#
# On first run, the entrypoint seeds a default settings.json with
# tool_permission=proceed-in-sandbox if none exists yet.
# After that, run `agy login` inside the container to authenticate.

sudo docker run -it --rm \
  -v ~/src/github.com/oxddr/homeserver:/workspace \
  -v ~/agy-data:/root/.gemini/antigravity-cli \
  agy-sandbox