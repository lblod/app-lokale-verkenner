# Changelog
## Unreleased
- Add the public-organization-data delta producer: publishes non-worship units, registered organisations, change events, decisions and decision activities, identifiers, werkingsgebieden and the locations inside them, sites, addresses and contact points for OP to consume. Memberships, bestuursorganen, mandates and posts stay out until Lokale Verkenner can edit them [RVS-29]
- Set up mock-login [RVS-39]
- Add change-request-service 0.2.0: every edit of organisation data is a change request [RVS-28]
- New organisations and change events wait for validation by ABB; edits apply at once [RVS-9] [RVS-10]
- Configure per aggregate the fields it may change and the classifications it registers [RVS-37]
- Add scope-of-operation, kbo-data-sync and mu-search with Elasticsearch, as in OP [RVS-37]
- Move the organisation data from the public graph to graphs/administrative-unit, readable only when logged in [RVS-37]
- Sync the resources model with OP: document-links, resulting-name, periods-of-time with dates [OP-3925] [OP-3927] [OP-3947]
- Migrations: status labels of the validation flow, earlier requests set to afgehandeld, a second ABB mock account [RVS-37]
- Migration: the reasons a besluit link is missing [RVS-28]
- Add the import-from-op mu-script; the seed migrations move to config/dev-migrations [RVS-40]
- Add mock-login accounts for the organisations an OP import brings in [RVS-40]
- Add the frontend, lblod/frontend-lokale-verkenner 0.0.2, to the stack
- Update the frontend to v0.0.4 (https://github.com/lblod/frontend-lokale-verkenner/compare/v0.0.1...v0.0.4)
- Add an inactive flag to the municipality locations that ceased to exist through mergers, as in OP [OP-3973]
- Store the original values on the result of a change event, as in OP [OP-3950]
- Make related organisations and change events editable again as change requests: aggregates `related-organizations` and `change-event-edit` [RVS-28]
- Let the change-request service write memberships and periods of time for related organisations [RVS-28]
- Let the change-request service link another organisation from a membership, but never operate on it [RVS-28]
- Contact data is editable (kerngegevens, vestigingen, a new organisation), as in OP: the frontend flag is on [RVS-28]
- Add adressenregister 0.9.0, the address lookup of the frontend (OP runs 0.8.2) [RVS-28]
- A besluit asks for one or more links, a text when the link is not known, or a reason that no link is available; the answer is stored on the change event (`code:redenOntbrekendeBesluitlink`, `skos:note`), the besluit keeps `foaf:page` [RVS-28]
- Drop the vendor field from the organisations search index: the "Digitaal platform" filter in the frontend is gone, so nothing reads it [LV-74]
- Add op-codelists-consumer: the code lists and base werkingsgebieden in the public graph follow OP's codelists feed; off until an environment names its OP [LV-68]
- Add the remove-imported-code-lists mu-script: removes the code lists an OP dump brought into graphs/administrative-unit [LV-68]

### Deploy notes
```
drc up -d frontend change-requests scope-of-operation kbo-data-sync project-scripts
drc up -d adressenregister                               # the address lookup of the editable contact card
drc up -d publication-triplestore jobs-controller file
drc up -d delta-producer-publication-graph-maintainer delta-producer-background-jobs-initiator delta-producer-dump-file-publisher
drc restart database                                      # config.lisp: the organisation graph and the logged-in group
drc restart resource change-requests dispatcher delta-notifier   # resources model (change-requests reads it at start-up), routes, delta rule of the search index
drc restart migrations                                    # wait for "All migrations executed"
drc up -d op-codelists-consumer                           # idle unless docker-compose.override.yml switches it on (README, "Code lists from OP")
/bin/bash scripts/reset-elastic.sh                        # last: creates data/elasticsearch, builds the index, ends with "up -d"
```
To fill an environment from OP: `config/project-scripts/import-from-op/README.md`.

The code lists from OP need an OP that publishes the codelists feed (OP-3979). Switch op-codelists-consumer on in the environment's override, then `drc up -d op-codelists-consumer` (README, "Code lists from OP"). Its first sync succeeded when its log says "Initial sync … has been successfully run"; a failed one runs again on `drc restart op-codelists-consumer`, or on `drc up -d op-codelists-consumer` after a correction in the override. After that first sync: on an environment filled with import-from-op, `mu script project-scripts remove-imported-code-lists` (`--dry-run` counts first); then `drc restart resource` and `/bin/bash scripts/reset-elastic.sh`: neither resource's cache nor the search index sees these direct writes.

For the edit pages of related organisations and change events: publish or mount the new `lblod/frontend-lokale-verkenner`, publish the new `lblod/change-request-service` and recreate `change-requests` and `resource` (the aggregates in `change-requests.json`) and reload authorization (`drc restart database`, the memberships and periods of time in `config.lisp`).
To publish organisations for OP's consumers, trigger the initial sync job and wait until it ends; it already writes the dump:
```
drc exec delta-producer-background-jobs-initiator curl -X POST http://localhost/public-organization-data/initial-sync-jobs
```
OP's Lokale Verkenner consumers ship with `DCR_DISABLE_INITIAL_SYNC: "true"`; their `docker-compose.override.yml`
must set it to `"false"` before they sync from this environment (see the deploy notes of `app-organization-portal`).

The producer exports a werkingsgebied's locations, not just the scope: OP resolves the municipalities of a scope
through their `sfWithin` links, so a scope composed only here (not in OP) needs those links published. The filter on
the `prov:Location` entry admits the scopes composed by scope-of-operation (those with its `dcterms:creator`) and
every location that sits in one, with every property the entry lists: such a gemeente is republished with its label,
level, `exactMatch` and `sfWithin` to its province, at the initial sync, whenever a new scope includes it and whenever
op-codelists-consumer brings a change to it from OP. OP's consumers only take the composed scopes and the `sfWithin`
links to them, so the base set of gemeenten, provincies and regio's stays OP's.
