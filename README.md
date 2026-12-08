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
gives no one a write grant on the organisation data except the service, through its scope. Two
other services write with mu-auth-sudo, as in OP: scope-of-operation, which composes a
werkingsgebied, and kbo-data-sync, which fetches the KBO data of an organisation from Wegwijs
after a save with a KBO number and nightly; the exceptions and what each may write are described
in `config.lisp`.

## E-mail notifications

The change-request service mails the two sides of a request that waits for ABB: the person who
submitted it hears of ABB's steps, ABB of the requester's. A mail holds the status of the request,
the next step and a link to its page.

| When | The person who submitted | ABB | Technical address |
| --- | --- | --- | --- |
| A request is submitted | Received; ABB will validate it | New request to validate | – |
| ABB asks for more information | A question is waiting | – | – |
| The requester answers | – | Answer received | – |
| ABB approves and the change is registered | Approved and registered | – | – |
| ABB rejects the request | Rejected; it can be contested | – | – |
| The requester contests the rejection | – | Contested; to validate again | – |
| The requester withdraws the request | – | Withdrawn; nothing to do | – |
| ABB withdraws the request | Withdrawn by ABB | – | – |
| An approved request cannot be applied | – | – | The request could not be applied |

An edit is applied at once and mails nobody. What ABB changes itself has no validation flow and
mails nobody either, also when such a request waits for a review of its conflicts or is taken up
again after a failed apply. A failed apply reaches the technical address, whatever the request.

- **The list and the texts are configuration:** the `notifications` block of
  `config/change-requests/change-requests.json`, one entry per mail (which step, taken by whom, to
  whom, the subject and the text). The fields are described in the
  [README of the service](https://github.com/lblod/change-request-service#e-mail-notifications).
  An error in the block stops the service at start-up, like an error anywhere in that file, and
  its log names the entry and the field: after an edit, start the stack and read
  `drc logs change-requests` before the change goes further than DEV.
- **The addresses are settings** of `change-requests` in `docker-compose.yml`. `EMAIL_BASE_URL` is
  empty there, and while it is, nothing is sent: an environment sets it in its
  `docker-compose.override.yml`. An address is one address, without a name (the sender may have
  one); while a setting cannot be used nothing is sent either, and the start-up log says which.

  | Setting | Meaning |
  | --- | --- |
  | `EMAIL_BASE_URL` | where the requester reaches the frontend, `https://…` without a path |
  | `EMAIL_BASE_URL_ABB` | where ABB reaches it, when that is another host |
  | `EMAIL_FROM` | the sender |
  | `EMAIL_TO_ABB` | the mailbox of ABB |
  | `EMAIL_TO_TECHNICAL` | who hears of a failed apply (the team that runs the stack: the mail points to the logs); empty: nobody |
  | `EMAIL_REDIRECT_TO` | DEV and QA: every mail goes to this address instead and names who it was meant for |

- **Delivery:** the service writes a mail into the outbox of the mailbox in
  `http://mu.semte.ch/graphs/system/email`; `deliver-email` looks there every minute and sends it.
  Where it sends to (`EMAIL_HOST`, `EMAIL_PORT`, `EMAIL_ADDRESS`, `EMAIL_PASSWORD`,
  `SECURE_CONNECTION`) is set per environment in the override file. Sent mails stay in the graph,
  in the folder `sentbox`; a mail that could not be sent ends in `failbox`.
- **The address of the requester** is the one ACM/IDM gives at login (claim `vo_email`, so the
  frontend's `EMBER_OAUTH_API_SCOPE` must hold `vo`). The login service stores it on the person
  (`ENABLE_EMAIL_CLAIM`), in `http://mu.semte.ch/graphs/users`, the one graph it keeps its persons
  and accounts in. The change-request service reads that graph through its scope; no user does.
  `accountdetail` reads the name of the user in it. A person without an address gets no mail;
  mock-login accounts have none.
- **Known limitation: one address per person.** ACM/IDM gives an address per organisation a person
  works for. Someone who logs in for several organisations gets every mail at one address. The
  pinned login image keeps the first address it sees; a
  [change to the login service](https://github.com/lblod/acmidm-login-service) that keeps the one
  of the latest login is proposed and needs a new image here.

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

Production runs the store with larger buffers: the server mounts
`config/virtuoso/virtuoso-production.ini` in its `docker-compose.override.yml`, as the other lblod
stacks do (OP, Loket, verenigingen-loket):

```yaml
services:
  triplestore:
    volumes:
      - ./config/virtuoso/virtuoso-production.ini:/data/virtuoso.ini
```

That file is `config/virtuoso/virtuoso.ini` with Virtuoso's buffer preset for 8 GB of free system
memory, the one OP's production configuration has, in place of the one for 2 GB. Every other
setting is the same in both files: change them together.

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
