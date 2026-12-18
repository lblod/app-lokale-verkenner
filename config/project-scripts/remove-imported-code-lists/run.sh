#!/usr/bin/env bash
# Remove the code lists an OP dump brought into the organisation graph, once
# op-codelists-consumer has them in the public graph.
#
# import-from-op puts the whole dump in graphs/administrative-unit, code lists
# included. The consumer writes OP's code lists to graphs/public and only ever
# changes that graph, so the dump's copy would stay as it was on the day of the
# dump: a label OP renames would show twice, a concept OP removes would stay.
#
# What goes: for every subject of the consumer's feed, the values in
# graphs/administrative-unit of each predicate the consumer wrote for it in
# graphs/public, and the geo:sfWithin links the consumer wrote as well.
# What stays: everything else, so the composed werkingsgebieden and the links
# of their members (OP's feed does not hold them), all organisation data, and
# what OP removed between the dump and this run (a concept, a link): the feed
# no longer holds it, so there is nothing to compare it with.
#
# Run it once per environment that was filled with import-from-op, after the
# first sync of the consumer, and again after a later import. A second run
# finds nothing. It writes to Virtuoso directly, like the import: no deltas.
#
# Usage: mu script project-scripts remove-imported-code-lists [--dry-run]
#   --dry-run   count what would be removed, remove nothing.
# Environment: RVS_SPARQL_ENDPOINT, RVS_SPARQL_USER, RVS_SPARQL_PASSWORD,
#   RVS_GRAPH, RVS_CODELISTS_GRAPH, RVS_LANDING_ZONE.
set -euo pipefail

RVS_GRAPH=${RVS_GRAPH:-http://mu.semte.ch/graphs/administrative-unit}
RVS_CODELISTS_GRAPH=${RVS_CODELISTS_GRAPH:-http://mu.semte.ch/graphs/public}
RVS_LANDING_ZONE=${RVS_LANDING_ZONE:-http://mu.semte.ch/graphs/landing-zone/op-codelists}
RVS_SPARQL_ENDPOINT=${RVS_SPARQL_ENDPOINT:-http://triplestore:8890/sparql/}
RVS_SPARQL_USER=${RVS_SPARQL_USER:-dba}
RVS_SPARQL_PASSWORD=${RVS_SPARQL_PASSWORD:-dba}

# The initial sync job of op-codelists-consumer (DCR_INITIAL_SYNC_JOB_OPERATION
# in docker-compose.yml).
initial_sync='http://redpencil.data.gift/id/jobs/concept/JobOperation/deltas/consumer/initialSync/op-codelists'
success='http://redpencil.data.gift/id/concept/JobStatus/success'
within='http://www.opengis.net/ont/geosparql#sfWithin'

dry_run=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

log() { printf '[remove-imported-code-lists %s] %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
die() { log "error: $*"; exit 1; }

select_value() {
  # select_value QUERY: the one cell of a one-row SELECT.
  curl --fail --silent --show-error --user "$RVS_SPARQL_USER:$RVS_SPARQL_PASSWORD" \
    -G --data-urlencode "query=$1" -H 'Accept: text/csv' "$RVS_SPARQL_ENDPOINT" \
    | sed -n '2p' | tr -d '\r"'
}

update() {
  curl --fail --silent --show-error --user "$RVS_SPARQL_USER:$RVS_SPARQL_PASSWORD" \
    -H 'Content-Type: application/sparql-update' \
    --data-binary "$1" "$RVS_SPARQL_ENDPOINT" >/dev/null
}

count() {
  local value
  value=$(select_value "$1") || die "cannot query $RVS_SPARQL_ENDPOINT. Check RVS_SPARQL_ENDPOINT and the credentials"
  [[ $value =~ ^[0-9]+$ ]] || die "unexpected answer from $RVS_SPARQL_ENDPOINT: '$value'"
  printf '%s\n' "$value"
}

# The values of a predicate the consumer wrote for a subject of the feed.
values="
  GRAPH <$RVS_LANDING_ZONE> { ?s ?p ?fed }
  GRAPH <$RVS_CODELISTS_GRAPH> { ?s ?p ?fed }
  GRAPH <$RVS_GRAPH> { ?s ?p ?o }
  FILTER (?p != <$within>)"
# The links the consumer wrote: only the same link, so the links to a composed
# werkingsgebied stay.
links="
  GRAPH <$RVS_LANDING_ZONE> { ?s <$within> ?o }
  GRAPH <$RVS_CODELISTS_GRAPH> { ?s <$within> ?o }
  GRAPH <$RVS_GRAPH> { ?s <$within> ?o }"

log "endpoint $RVS_SPARQL_ENDPOINT"
log "removing from $RVS_GRAPH what $RVS_LANDING_ZONE brought into $RVS_CODELISTS_GRAPH"

synced=$(count "SELECT (COUNT(*) AS ?c) WHERE { GRAPH ?g { ?job <http://redpencil.data.gift/vocabularies/tasks/operation> <$initial_sync> ; <http://www.w3.org/ns/adms#status> <$success> } }")
[ "$synced" -gt 0 ] || die "op-codelists-consumer has no successful initial sync yet: nothing to compare with. Enable it and wait for its first sync, or start it again if that sync failed (README, \"Code lists from OP\")"

# A subject of the feed that is something else as well in the organisation graph
# (a type the feed does not give it) is not a plain copy of a code list. The
# OP dumps so far hold none; stop and look when one turns up.
mixed=$(count "SELECT (COUNT(DISTINCT ?s) AS ?c) WHERE { GRAPH <$RVS_LANDING_ZONE> { ?s a ?fed } GRAPH <$RVS_GRAPH> { ?s a ?own } MINUS { GRAPH <$RVS_LANDING_ZONE> { ?s a ?own } } }")
[ "$mixed" -eq 0 ] || die "$mixed subjects of the feed have a type in $RVS_GRAPH that the feed does not give them: they are more than a copy of a code list. Nothing removed"

subjects=$(count "SELECT (COUNT(DISTINCT ?s) AS ?c) WHERE { GRAPH <$RVS_LANDING_ZONE> { ?s a ?fed } GRAPH <$RVS_GRAPH> { ?s ?p ?o } }")
value_count=$(count "SELECT (COUNT(*) AS ?c) WHERE { SELECT DISTINCT ?s ?p ?o WHERE { $values } }")
link_count=$(count "SELECT (COUNT(*) AS ?c) WHERE { SELECT DISTINCT ?s ?o WHERE { $links } }")
log "$subjects subjects of the feed have triples in $RVS_GRAPH"
log "to remove: $value_count values and $link_count links"

if [ "$dry_run" -eq 1 ]; then
  log "dry run: nothing removed"
  exit 0
fi

# Counted on the subjects of the feed only: other services write the rest of the
# organisation graph meanwhile.
own="SELECT (COUNT(*) AS ?c) WHERE { SELECT DISTINCT ?s ?p ?o WHERE { GRAPH <$RVS_LANDING_ZONE> { ?s a ?fed } GRAPH <$RVS_GRAPH> { ?s ?p ?o } } }"
before=$(count "$own")
update "DELETE { GRAPH <$RVS_GRAPH> { ?s ?p ?o } } WHERE { $values }"
update "DELETE { GRAPH <$RVS_GRAPH> { ?s <$within> ?o } } WHERE { $links }"
after=$(count "$own")

left=$(count "SELECT (COUNT(*) AS ?c) WHERE { SELECT DISTINCT ?s ?p ?o WHERE { $values } }")
left_links=$(count "SELECT (COUNT(*) AS ?c) WHERE { SELECT DISTINCT ?s ?o WHERE { $links } }")
kept_links=$(count "SELECT (COUNT(*) AS ?c) WHERE { SELECT DISTINCT ?s ?o WHERE { GRAPH <$RVS_LANDING_ZONE> { ?s a ?fed } GRAPH <$RVS_GRAPH> { ?s <$within> ?o } } }")
log "removed $((before - after)) triples of the subjects of the feed ($((value_count + link_count)) counted)"
log "kept for them: $after triples, of which $kept_links links the feed does not hold"
[ "$left" -eq 0 ] && [ "$left_links" -eq 0 ] \
  || die "$left values and $left_links links are still in $RVS_GRAPH: run it again"
log "done. Restart resource and rebuild the search index, which did not see this: docker compose restart resource; /bin/bash scripts/reset-elastic.sh"
