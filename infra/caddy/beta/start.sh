#!/bin/sh
# Starts Caddy in the caddy profile of docker-compose.demo.yml (a rented
# server, docs/vps-beta.md), once the .env.beta settings that Caddy's place in
# front of the API depends on are right. A wrong one stops Caddy here with a
# line that names it, instead of a server that answers but is wrong:
#   - VEIL_CLIENT_IP_SOURCE must be x-forwarded-for. Caddy drops
#     CF-Connecting-IP and overwrites X-Forwarded-For with the address it
#     talked to; with any other source the API would count every tester as one
#     client for its rate limits.
#   - VEIL_API_BIND_ADDRESS and VEIL_DATA_BIND_ADDRESS must be 127.0.0.1.
#     Docker publishes ports past the server's firewall (ufw), so 0.0.0.0
#     would put the API, Postgres (with the demo's fixed password), Redis and
#     MinIO on the internet, and anyone reaching the API port directly could
#     pick their own X-Forwarded-For.
#   - VEIL_ALLOWED_ORIGINS and VEIL_S3_PUBLIC_ENDPOINT are Caddy's two sites
#     (infra/caddy/beta/Caddyfile): each must be https:// and a lowercase host
#     name, with nothing after it, and they must differ.
# The compose file hands this container the same values, and the same
# defaults, that the api and data services use.
set -eu

problems=0
complain() {
	echo "veil-beta: $1" >&2
	problems=$((problems + 1))
}

source=${VEIL_CLIENT_IP_SOURCE:-}
if [ "$source" != x-forwarded-for ]; then
	complain "VEIL_CLIENT_IP_SOURCE is '$source'. Caddy is in front of the API, so set VEIL_CLIENT_IP_SOURCE=x-forwarded-for in .env.beta."
fi

api_bind=${VEIL_API_BIND_ADDRESS:-}
if [ "$api_bind" != 127.0.0.1 ]; then
	complain "VEIL_API_BIND_ADDRESS is '$api_bind'. Docker opens published ports past the firewall, so set VEIL_API_BIND_ADDRESS=127.0.0.1 in .env.beta."
fi

data_bind=${VEIL_DATA_BIND_ADDRESS:-}
if [ "$data_bind" != 127.0.0.1 ]; then
	complain "VEIL_DATA_BIND_ADDRESS is '$data_bind'. Docker opens published ports past the firewall, so set VEIL_DATA_BIND_ADDRESS=127.0.0.1 in .env.beta."
fi

check_site() {
	name=$1
	value=$2
	example=$3
	host=${value#https://}
	case "$value" in
	https://*) ;;
	*) host='' ;;
	esac
	case "$host" in
	'' | *[!a-z0-9.-]* | .* | *. | *..* | -* | *-) host='' ;;
	*.*) ;;
	*) host='' ;;
	esac
	if [ -z "$host" ]; then
		complain "$name is '$value'. Write https:// and the host name in lowercase, with no slash, port or path after it, for example $example."
	fi
}

origins=${VEIL_ALLOWED_ORIGINS:-}
files=${VEIL_S3_PUBLIC_ENDPOINT:-}
check_site VEIL_ALLOWED_ORIGINS "$origins" https://veil.example.com
check_site VEIL_S3_PUBLIC_ENDPOINT "$files" https://veil-files.example.com
if [ -n "$origins" ] && [ "$origins" = "$files" ]; then
	complain "VEIL_ALLOWED_ORIGINS and VEIL_S3_PUBLIC_ENDPOINT are the same. The files address needs its own host name, for example https://veil-files.example.com."
fi

if [ "$problems" -gt 0 ]; then
	echo "veil-beta: Caddy did not start. Fix .env.beta, then run the start command in docs/vps-beta.md again." >&2
	exit 1
fi

exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile
