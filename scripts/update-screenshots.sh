#!/bin/zsh
d="${0:A:h}"
while [[ "$d" != "/" && ! -d "$d/_shared/screenshots" ]]; do d="${d:h}"; done
exec "$d/_shared/update-screenshots.sh" "$@"
