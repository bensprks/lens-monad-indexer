#!/usr/bin/env bash
# Smoke test: rindexer accepts the config and creates the tables. Needs Docker and `anvil` (Foundry).
set -euo pipefail
cd "$(dirname "$0")"
export ENV_FILE COMPOSE_PROJECT_NAME=lens-indexer-test
ENV_FILE=$(mktemp)
zero=0x0000000000000000000000000000000000000000
cat > "$ENV_FILE" <<ENV
RPC_URL=http://host.docker.internal:18545
CHAIN_ID=31337
START_BLOCK=0
ACCOUNT_FACTORY=$zero
FEED_FACTORY=$zero
GRAPH_FACTORY=$zero
NAMESPACE_FACTORY=$zero
GROUP_FACTORY=$zero
APP_FACTORY=$zero
ACCOUNT_BLOCKING_RULE=$zero
ENV
anvil --host 0.0.0.0 --port 18545 --silent &
trap 'kill %1; docker compose down --volumes; rm "$ENV_FILE"' EXIT
docker compose up --detach --wait

want="account_blocks account_managers account_owners accounts apps feeds follows graphs group_members groups namespaces posts usernames"
for _ in $(seq 30); do
  got=$(docker compose exec -T postgres psql -U postgres -d lens -Atc \
    "select string_agg(table_name, ' ' order by table_name) from information_schema.tables
     where table_schema = 'lens_protocol_filter_filter' and table_name not like 'lens\_\_%'")
  [ "$got" = "$want" ] && echo "ok: tables created" && exit 0
  sleep 2
done
docker compose logs indexer | tail -20
echo "tables: $got"
exit 1
