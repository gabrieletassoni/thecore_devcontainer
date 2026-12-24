# Working on a host app

All commands run in the Workspace's terminal, from the app's folder, `apps/<app>`. If that folder is empty, the app is not checked out yet: [Clone a Workspace](../start/clone-a-workspace.md#3-check-out-the-repos-you-need).

## Prepare it

The first time, and after pulling changes:

```bash
cd apps/<app>
bundle install
bin/rails db:prepare              # creates the databases if needed, and loads or migrates them
```

The first time, load the first data too, which includes the administrator:

```bash
bin/rails thecore:db:seed
cat storage/admin_initial_password    # its password, when the app sets none itself
```

If `thecore:db:seed` asks for something specific to the app, its `CLAUDE.md` or README says so.

## Run it

```bash
bin/rails server
```

Open `http://localhost:3000`: VS Code makes the container's port reachable on your machine, and lists it under **Ports**. Log in with the administrator's email (`bin/rails runner "puts User.pluck(:email)"` lists the users). To run two apps together, give the second its own port: `bin/rails server -p 3001`.

## Change it

Work on a branch from the first change: [From a ticket to release/N](../releasing/ticket-to-merge.md) has all the git and forge steps, and [/implement by hand](../by-hand/implement.md) how to build the change.

The Rails commands are the usual ones: `bin/rails console`, `bin/rails generate migration`, `bin/rails db:migrate`. Commit `db/schema.rb` together with the migration.

To add or update a gem:

```bash
bundle add <gem>                       # a new one
bundle update <gem> --conservative     # a newer version of that one only
```

To add an ATOM, use `thecore-workspace add-atom` instead: [Add what already exists](../creating/add-existing.md#an-atom).

## Test it

```bash
bin/rails test                                 # everything
bin/rails test test/models/order_test.rb:42    # one test
rubocop                                        # the style check of the pipeline
```

**System tests,** the ones in `test/system/` that drive a browser, need one, which is not running by default. Start it from the Workspace's root, with your Workspace's name:

```bash
docker compose -p my-workspace -f .devcontainer/docker-compose.yml -f WORKSPACE.compose.yml \
  --profile system-tests up -d selenium openldap
```

Then `bin/rails test:system` in the app. `openldap` is a test LDAP server, for the apps that log in through one: host `ldap`, port 389, base `dc=example,dc=com`, administrator `cn=admin,dc=example,dc=com` and one user, `ldap.user@example.com`. Their passwords are random and of your checkout only ([Secrets](../rules/secrets.md)): a test reads them from the environment, `ENV.fetch("SYSTEM_TESTS_LDAP_ADMIN_PASSWORD")` and `ENV.fetch("SYSTEM_TESTS_LDAP_USER_PASSWORD")`, and never writes one down. The same command with `stop selenium openldap` instead of `up -d selenium openldap` stops them.

## When something is strange

- `thecore-workspace status` says whether the app runs on a local ATOM instead of the published one: [Trying an ATOM change](try-an-atom.md).
- `bundle install` again, if a gem is missing after a rebuild or a pull.
- `thecore-workspace db reset`, then `bin/rails db:prepare`, to start from clean databases.

Next: [Databases](databases.md). Back to [Daily work](README.md).
