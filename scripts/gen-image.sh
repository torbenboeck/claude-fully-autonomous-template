#!/usr/bin/env bash
# Thin wrapper around the Node image generator (Node is already required by the project).
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec node scripts/gen-image.mjs "$@"
