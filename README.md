# app-lokale-verkenner

Backend of the Lokale Verkenner, a slimmed-down
version of app-organization-portal for local governments, economische actoren and other
organisations.

## Change requests

Every edit of organisation data is a change request, handled by
[change-request-service](https://github.com/lblod/change-request-service) at `/change-requests`.
The service checks who may edit what (own organisation; ABB edits all), keeps the request with its
steps and versions in `http://mu.semte.ch/graphs/change-requests`, and applies it to the
organisation data in `http://mu.semte.ch/graphs/administrative-unit`. An edit of an organisation's own data is
applied at once (a change someone made after the form was loaded refuses it with 409, and the
form is reloaded); edits are kept as the history of the data and are not listed with the requests
unless asked for (`filter[kind]=edit`). A request to register a new organisation or a
veranderingsgebeurtenis waits for ABB, who approves it, rejects it with a reason or asks for
information; the requester answers or contests a rejection (`POST /change-requests/:id/steps`).
Everyone who is logged in sees every request; who submitted it and the texts of its steps are
shown to its organisation and ABB only (`pendingVisibleTo` in the configuration switches the
pending ones to the involved organisations).

The organisation data is for logged-in sessions: it is in a graph of its own,
`http://mu.semte.ch/graphs/administrative-unit` (the graph OP keeps it in), which the `logged-in`
group reads. A visitor without a session reads the public graph only: the code lists, the
locations, the mock-login accounts and, of the organisation of a mock account, its type and uuid,
which the mock-login page needs. The resource routes are read-only: `config/authorization/config.lisp`
gives no one a write grant on the organisation data except the service, through its scope. Three
other services write organisation data, locations or code lists with mu-auth-sudo, as in OP:
scope-of-operation, which composes a werkingsgebied, kbo-data-sync, which fetches the KBO data of
an organisation from Wegwijs after a save with a KBO number and nightly, and op-codelists-consumer,
which keeps OP's code lists in the public graph (see "Code lists from OP"); the exceptions and
what each may write are described in `config.lisp`.

## Search

The organisations overview and the organisation filters search `/search/organizations`, served by
mu-search on Elasticsearch. `config/search/config.json` defines the one index: the organisations as
a logged-in session reads them (the organisation graph and the public graph together: the
classification labels and the locations are in the public graph), OP's organisation index without
the worship types. The delta-notifier keeps it up to date (`config/delta/rules.js`). After a
change of the search configuration or a migration of organisation data (the migrations write
Virtuoso directly, so mu-search does not see them), rebuild it:

    /bin/bash scripts/reset-elastic.sh

Elasticsearch 9 does not run as root, so `data/elasticsearch` must exist and be writable by uid
1000 before the first `docker compose up` (which otherwise creates it as root, and Elasticsearch
dies on `node.lock`): `mkdir -p data/elasticsearch` and, on a server, `chown 1000
data/elasticsearch`. The script empties the directory but keeps it.

The service's configuration is `config/change-requests/change-requests.json`: the aggregates and
their kind, the fields each may change on an organisation (`writable`: the kerngegevens do not
change the werkingsgebied, the juridische vorm or the bijkomende kwalificaties, which change
through a veranderingsgebeurtenis), the classifications it registers and as which type
(`registration`, with the oprichting every new organisation carries and the classifications that
need no KBO number), which organisation may request which classification ("Wie beheert"), the ABB
organisation and the visibility. The same file is the service repository's
`config/change-requests.json`; keep the two equal. The service reads it and the resources model at
start-up: restart it after a change.

The data it writes (requests, steps, proposed versions, record states) is described in the
service's README and vocabulary; the two code lists it uses, the status of a request and the type
of a step, are loaded into the public graph by the migrations
`config/migrations/2026/20261015120000-add-change-request-code-lists.ttl`,
`20261020120000-add-validation-flow-code-lists.ttl` and the corrections after them.

## Development

    docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d

The identifier listens on http://localhost:88, where the stack's frontend (lblod/frontend-lokale-verkenner)
answers, and Virtuoso on http://localhost:8899. Log in through mock-login (the frontend, or
`POST /mock/sessions`), then post change requests. For work on the frontend itself, run `ember serve`
from a checkout of frontend-lokale-verkenner against this stack instead. The service's
`scripts/e2e-mock-login.sh` runs the whole flow against this setup; run it while nobody else writes
to the stack. The organisations overview needs the search index: build it with
`scripts/reset-elastic.sh` once the migrations ran (see Search).

The stack runs the published change-request-service image. To run a checkout of the service
instead, next to this repository (`../change-request-service`), mount it into the template image
with a `docker-compose.override.yml` (git ignores it):

```yaml
services:
  change-requests:
    image: semtech/mu-javascript-template:1.9.1
    environment:
      NODE_ENV: "development"
      # the template image does not carry the ENV of the service's Dockerfile
      MAX_BODY_SIZE: "5mb"
    volumes:
      - ../change-request-service:/app
```

and name it in the command, because a list of `-f` files leaves it out:

    docker compose -f docker-compose.yml -f docker-compose.dev.yml -f docker-compose.override.yml up -d

Deploying a version: the deploy notes in [CHANGELOG.md](CHANGELOG.md) list, per change, the
services to restart and the migrations to wait for.

## Sync data from OP

RVS is filled from OP's non-worship organisation data. Two `mu` commands and one manual
file move:

```sh
# in OP's project: start the store, then write data/dumps/<stamp>/
docker compose up -d triplestore project-scripts
mu script project-scripts export-to-rvs

# move data/dumps/<stamp>/ to this project's data/dumps/ (manual: separate compose networks)
mkdir -p data/dumps && cp -r <OP>/data/dumps/<stamp> data/dumps/

# in this project
docker compose up -d triplestore project-scripts
mu script project-scripts import-from-op --dump data/dumps/<stamp>
```

Prerequisites:

- the triplestore and the `project-scripts` container are running
  (`docker compose up -d triplestore project-scripts`);
- the dump folder lives inside this project, at `data/dumps/<stamp>/` — `--dump` takes that
  folder (it holds `op-rvs.nt` and `manifest.json`), and only this project is mounted in the
  script container, so a path into OP's checkout does not work;
- the seed migrations for units and classification codes live in `config/dev-migrations/`,
  which `docker-compose.dev.yml` mounts next to the shared set for local development;
  a local stack that imports a dump runs without that mount (see
  `config/project-scripts/import-from-op/README.md`, "Conflicting migrations");
- a read rule for `graphs/administrative-unit` exists in `config/authorization/`. Without
  it the import succeeds but the UI shows nothing.

A fresh dev database gets the seeded units and their mock-login accounts from
`config/dev-migrations/`; a developer who imports a dump instead comments that mount out
before the first start, and the accounts come from the migration that keys on the import
graph.

The import is additive and one-shot. Full procedure, flags, dry-run limits and the moved
migrations: `config/project-scripts/import-from-op/README.md`.

The dump brings OP's code lists too. op-codelists-consumer keeps them up to date in the public
graph; remove the dump's copy once it synced (next section).

## Code lists from OP

`op-codelists-consumer` keeps the code lists in step with OP. It reads OP's `codelists` delta
feed and writes it to the public graph: the concept schemes and their concepts, the
classification, status, role and change-event codes, the countries, and the base
werkingsgebieden with the links between them. Lokale Verkenner's own code lists (those of the
change requests, the economic actors) are not in the feed and stay as they are, and so do the
composed werkingsgebieden: scope-of-operation writes those here, and they flow to OP.

The service ships switched off. An environment switches it on in its
`docker-compose.override.yml`, naming the OP it follows, and starts it with
`docker compose up -d op-codelists-consumer`:

```yaml
services:
  op-codelists-consumer:
    environment:
      DCR_SYNC_BASE_URL: "https://<the OP of this environment>"
      DCR_DISABLE_INITIAL_SYNC: "false"
```

That OP must publish the feed (its `codelists` delta producer, OP-3979). The first sync copies
OP's latest dump, about 26,000 triples, in under a minute, and logs "Initial sync … has been
successfully run". A first sync that failed runs again only when the service starts:
`docker compose restart op-codelists-consumer` when that OP had no codelists dump yet,
`docker compose up -d op-codelists-consumer` after a correction in the override (a restart keeps
the old environment). Until then the log says "No successful initial sync job found" every
minute. After the first sync the service reads OP's delta files every minute. Its jobs are in
the jobs graph, one a minute, kept for 30 days. jobs-controller logs "Something unexpected went
wrong while handling delta!" for their tasks: its configuration has no entry for these jobs,
which is harmless, as in OP.

The first sync writes Virtuoso directly: once it succeeded, restart resource and rebuild the
search index, which did not see it. A stack filled with `import-from-op` first removes the
dump's copy of the code lists from `graphs/administrative-unit`, where nothing keeps it up to
date (a label OP renames would show twice):

```sh
mu script project-scripts remove-imported-code-lists --dry-run   # import-from-op stacks: counts only
mu script project-scripts remove-imported-code-lists             # import-from-op stacks
docker compose restart resource
/bin/bash scripts/reset-elastic.sh
```

The script keeps the composed werkingsgebieden and the links of their members, and removes
nothing before the consumer's first sync. It compares with the feed, so what OP removed between
the dump and the run (a concept, a link) stays. Run it again after a later import.

Known limits:

- OP's feed loses language tags on the way: its dump and its live delta files carry tagged
  labels untagged, and only OP's nightly healing restores the tags, in OP's own publication
  graph. The copy here starts from the dump, so it holds them untagged. When OP changes a
  tagged label, the old one can stay here next to the new one; when OP edits one of the 15
  referentieregio's (tagged label and level), the healing after it can remove that region's
  label or level here. The fix belongs in the shared delta services, delta-consumer's dump
  loader first; repairing a copy means emptying it and syncing again, for which there is no
  script.
- The organisations search index follows the organisation graph only, as in OP: a renamed
  classification or status, or a gemeente OP adds to or takes out of a provincie or regio (the
  werkingsgebied filter of the overview), reaches it at its next rebuild
  (`scripts/reset-elastic.sh`).
