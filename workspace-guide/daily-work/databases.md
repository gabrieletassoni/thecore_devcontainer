# Databases

One Postgres server runs with the Workspace and serves every app, ATOM and worktree. There is no password and nothing to configure: `psql` and Rails find it by themselves, and only the Workspace's containers can reach it.

## The names

The databases are named after the folder, with `-` turned into `_`:

| Folder | Development | Test |
| --- | --- | --- |
| `apps/shop-front` | `shop_front_dev` | `shop_front_test` |
| `atoms/order_notes` | `order_notes_dev` | `order_notes_test` |
| `worktrees/shop-front-42` | `shop_front_42_dev` | `shop_front_42_test` |

So two checkouts of the same app never share a database. When tests run in parallel, Rails adds copies of the test one: `shop_front_test_0`, `shop_front_test_1`, and so on.

The rule is in the app's `config/database.yml`, the same in every app. Never set `DATABASE_URL` in the Workspace: it would win over the names of all of them.

## The commands

You never write SQL to set up a database. From the app's folder, or with the folder as last argument (`thecore-workspace db create apps/<app>`):

| To | Run |
| --- | --- |
| create the two databases, empty; one that exists is left as it is | `thecore-workspace db create` |
| load the tables, or run the new migrations | `bin/rails db:prepare` (in an ATOM: `(cd test/dummy && bin/rails db:prepare)`) |
| start again from two empty databases | `thecore-workspace db reset`, then `bin/rails db:prepare` |
| remove them | `thecore-workspace db drop` |
| remove those of every folder that is gone, after deleting worktrees | `thecore-workspace db prune`, anywhere in the Workspace |

`drop` and `reset` also close the connections still open, a forgotten console's for example, and delete the parallel copies. **They ask nothing:** what is in the development database is lost.

`add-app` and `add-atom` create the databases by themselves. You need `create` in a repo you checked out by hand, and in a new worktree.

## Looking inside

```bash
psql -l                      # every database
psql shop_front_dev          # one of them; \dt lists its tables, \q leaves
```

`bin/rails dbconsole` in the app does the same.

## Copying one

To try something risky on real-looking data, copy the development database, with the app stopped:

```bash
createdb --template=shop_front_dev shop_front_dev_backup
```

`thecore-workspace` doesn't know this name: remove the copy yourself with `dropdb shop_front_dev_backup`.

The data is kept in a Docker volume and survives a rebuild of the container.

Next: [Trying an ATOM change](try-an-atom.md). Back to [Daily work](README.md).
