# Lens on Monad indexer

Your own copy of Lens's onchain state on Monad, in Postgres: accounts, usernames, posts, follows, groups and apps,
kept current from Lens's events by [rindexer](https://rindexer.xyz). The whole index is one config file,
[rindexer.yaml](rindexer.yaml), with no custom code.

It isn't the Lens API. The tables hold what the contracts hold: a post is a content URI, not its content.

**Status:** Lens isn't live on Monad yet. Its addresses, the start block and the first snapshot are published with
the migration, and this can't run against Monad before then.

## Run

You need Docker and a Monad RPC URL.

```sh
cp .env.example .env                 # RPC URL, start block, Lens's addresses
docker compose up -d postgres
docker compose exec -T postgres pg_restore -U postgres -d lens < lens.dump   # the snapshot, see below
docker compose up -d
docker compose exec postgres psql -U postgres lens
```

## Why a snapshot

Lens moves from Lens Chain to Monad in one migration. The imported posts, follows and usernames arrive in bulk
import transactions and have no events of their own, so an index built from Monad's events alone would miss them.
The snapshot holds that imported state, as a Postgres dump of this index's database. From the block the migration
is sealed in, every change is an ordinary Lens event, and the indexer follows those.

The first snapshot starts the indexer at `START_BLOCK`. One taken later from a running index carries its indexing
progress, so the indexer resumes where it ends.

To leave out a table's rows, such as posts (the download is the same, the restore is shorter):

```sh
docker compose cp lens.dump postgres:/tmp/lens.dump
docker compose exec postgres sh -c "pg_restore -l /tmp/lens.dump | grep -v 'TABLE DATA .* posts ' > /tmp/list \
  && pg_restore -U postgres -d lens -L /tmp/list /tmp/lens.dump"
```

To publish a snapshot of your own:

```sh
docker compose stop indexer
docker compose exec -T postgres pg_dump -U postgres -Fc lens > lens.dump
docker compose start indexer
```

## Tables

| Table | Key | Other columns |
|---|---|---|
| `accounts` | `address` | `metadata_uri` |
| `account_owners` | `account` | `owner` |
| `account_managers` | `account`, `manager` | `can_execute_transactions`, `can_transfer_tokens`, `can_transfer_native`, `can_set_metadata_uri` |
| `account_blocks` | `account`, `blocked` | |
| `usernames` | `namespace`, `username` | `account`: who it's assigned to, null if nobody |
| `posts` | `feed`, `post_id` | `author`, `content_uri`, `root_post_id`, `replied_post_id`, `quoted_post_id`, `reposted_post_id`, `app`, `created_at` |
| `follows` | `graph`, `follower`, `followed` | `follow_id`, `app`, `created_at` |
| `group_members` | `group_address`, `account` | `membership_id`, `joined_at` |
| `feeds`, `graphs`, `groups`, `apps` | `address` | `metadata_uri` |
| `namespaces` | `address` | `namespace`, `metadata_uri` |

- A table holds current state: a deleted post, an unfollow or a removed username deletes its row.
- Addresses are lowercase text. IDs are `numeric`.
- Each row also has `rindexer_*` columns: the block and transaction of the last event that wrote it.
- Every indexed event is also kept as a row in a table of its own, such as `lens__feed__post_created`.
- Events are matched at any address. `accounts`, `feeds`, `graphs`, `groups`, `namespaces` and `apps` only list
  what Lens's factories or the migration created, so filter the other tables by Lens's global Feed, Graph and
  Namespace, or join against these.
- Tables only have their primary keys. Add the indexes your queries need, for example:

```sql
create index on posts (author, created_at desc);
create index on follows (followed);
create index on usernames (account);
```

## Queries

```sql
-- An account's latest posts
select post_id, content_uri, created_at from posts where author = '0x…' order by created_at desc limit 20;

-- Its followers on the global graph
select count(*) from follows where followed = '0x…' and graph = '0x…';

-- Who a username belongs to
select account from usernames where username = 'alice' and namespace = '0x…';
```

## Check

`./check.sh` compares a random sample of rows with Lens's contracts on Monad (needs Foundry's `cast`).
`./test.sh` checks that rindexer accepts the config and creates the tables, against an empty local chain.

## Good to know

- **Lag.** The index stays about 64 blocks behind the chain, so it never has to undo a reorg.
- **Log noise.** rindexer logs `Failed to journal non-reversible ops` on most writes and `deadlock detected` now
  and then. Neither loses data: the first is its unused undo log, the second is retried.
- **RPC limits.** If your provider caps `eth_getLogs` at fewer blocks than rindexer asks for, set
  `max_block_range` under the network in `rindexer.yaml`.
- **Not indexed yet.** Rules, actions and collects, extra data, access-control roles, app settings and username
  ownership: [#1](https://github.com/bensprks/lens-monad-indexer/issues/1).
- **Changing the config.** In a table, every event must set the whole row, or be the only event that updates part
  of it. rindexer keeps the newest event per row, so two events updating different columns can lose one on a
  replay. Events come from `abis/lens.json`: the events of [Lens v3](https://github.com/lens-protocol/lens-v3)'s ABIs, without `internalType`.
