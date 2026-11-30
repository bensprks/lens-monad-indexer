#!/usr/bin/env bash
# Compares a random sample of indexed rows with Lens's contracts on Monad.
# Usage: ./check.sh [rows per table, default 100]. Needs the stack running and `cast` (Foundry).
# The index runs about 64 blocks behind the chain, so a row changed in the last minute can differ.
set -euo pipefail
cd "$(dirname "$0")"
N=${1:-100}
RPC_URL=${RPC_URL:-$(sed -n 's/^RPC_URL=//p' .env)}
failed=0

# check <table> <columns: contract, expected, call arguments> <getter>
check() {
  local n=0 to want args got
  while read -r to want args; do
    # shellcheck disable=SC2086
    got=$(cast call --rpc-url "$RPC_URL" "$to" "$3" $args | head -1 | awk '{print tolower($1)}')
    [ "$got" = "$want" ] || { echo "$1: $to $args: index has $want, chain has $got"; failed=1; }
    n=$((n + 1))
  done < <(docker compose exec -T postgres psql -U postgres -d lens -AtF' ' \
    -c "select $2 from $1 order by random() limit $N")
  echo "$1: $n rows checked"
}

check account_owners "account, owner" "owner()(address)"
check usernames "namespace, coalesce(account, '0x0000000000000000000000000000000000000000'), username" "accountOf(string)(address)"
check posts "feed, author, post_id" "getPostAuthor(uint256)(address)"
check follows "graph, follow_id, follower, followed" "getFollow(address,address)(uint256,uint256)"
check group_members "group_address, membership_id, account" "getMembership(address)(uint256,uint256)"
exit $failed
