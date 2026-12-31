#!/bin/bash
# Isolated SQL ordering probe only; not an application cache implementation.
set -euo pipefail
umask 077
image='docker.io/library/postgres@sha256:00bac32e99d4924150fa2a55aa5ae7ef0cea493b04f9484af55219ca20152a57'
dir=$(mktemp -d "${TMPDIR:-/tmp}/pg-fence.XXXXXXXX")
name="pg-fence-$(basename "$dir" | tr '[:upper:]' '[:lower:]')"
container_id=
cleanup() {
  local status=$?
  trap '' HUP INT TERM
  trap - EXIT
  if [[ -n "$container_id" ]] && ! timeout 15 podman rm -fv "$container_id" >/dev/null; then
    printf 'FAIL cleanup: could not remove the disposable PostgreSQL container and volume\n' >&2
    status=1
  fi
  exec 3>&- 4>&- 5>&- 6>&- 7>&-
  wait || :
  rm -rf "$dir" || status=1
  exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
sql() { timeout 30 podman exec -i -e 'PGOPTIONS=-c statement_timeout=5000 -c lock_timeout=5000' "$container_id" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres postgres "$@"; }
query() { sql -c "$1"; }
expect() {
  local label=$1 actual=$2 expected=$3
  if [[ "$actual" != "$expected" ]]; then printf 'FAIL %s: expected <%s>, got <%s>\n' "$label" "$expected" "$actual" >&2; exit 1; fi
  printf 'PASS %s: %s\n' "$label" "$actual"
}
await() {
  local description=$1 deadline=$((SECONDS + 12))
  shift
  while ((SECONDS < deadline)); do if "$@"; then return 0; fi; sleep 0.1; done
  printf 'FAIL timeout: %s\n' "$description" >&2; exit 1
}
# No host ports or network access; trust authentication exists only in this disposable container.
container_id=$(timeout 30 podman create --pull=never --name "$name" --network none -e POSTGRES_HOST_AUTH_METHOD=trust "$image")
timeout 30 podman start "$container_id" >/dev/null
ready() { timeout 2 podman exec "$container_id" pg_isready -U postgres >/dev/null 2>&1; }
await 'server ready' ready
printf 'base %s\n' "$(git -C "$(dirname "$0")/.." rev-parse HEAD)"
printf 'image %s\n' "$image"
printf 'architecture %s\n' "$(timeout 5 podman image inspect --format '{{.Architecture}}' "$image")"
printf 'server %s\n' "$(query 'SHOW server_version;')"
printf 'client %s\n' "$(timeout 10 podman exec "$container_id" psql --version)"
expect server-version-num "$(query 'SHOW server_version_num;')" '170012'
sql <<'SQL'
CREATE TABLE queue_generation (tenant text NOT NULL, queue text NOT NULL, generation integer NOT NULL, PRIMARY KEY (tenant,queue));
CREATE TABLE queue_payload (tenant text NOT NULL, queue text NOT NULL, payload text NOT NULL, PRIMARY KEY (tenant,queue));
CREATE TABLE cache (tenant text NOT NULL, queue text NOT NULL, generation integer NOT NULL, payload text NOT NULL, PRIMARY KEY (tenant,queue));
INSERT INTO queue_generation VALUES ('tenant','named-queue',1);
INSERT INTO queue_payload VALUES ('tenant','named-queue','v1');
SQL
# The named session accepts SQL only when the shell writes a barrier command.
start_session() {
  local id=$1
  mkfifo "$dir/$id.in"
  sql <"$dir/$id.in" >"$dir/$id.out" 2>"$dir/$id.err" &
  case "$id" in
    oldfill) session_fd=3; exec 3>"$dir/$id.in";;
    fill_before) session_fd=4; exec 4>"$dir/$id.in";;
    writer_before) session_fd=5; exec 5>"$dir/$id.in";;
    fill_after) session_fd=6; exec 6>"$dir/$id.in";;
    writer_after) session_fd=7; exec 7>"$dir/$id.in";;
  esac
  printf "SET application_name = '%s';\n" "$id" >&"$session_fd"
}
barrier() { local id=$1 marker=$2; await "$id $marker" grep -Fxq "$marker" "$dir/$id.out"; }
writer_blocked() {
  [[ $(timeout 2 podman exec "$container_id" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres postgres \
    -c "SELECT count(*) FROM pg_stat_activity WHERE application_name='writer_$1' AND wait_event_type='Lock';") == 1 ]]
}
# An old payload and generation are captured together in an actual persistent session.
start_session oldfill
oldfd=$session_fd
printf "%s\n" "SELECT g.generation AS captured_gen, p.payload AS captured_payload FROM queue_generation g JOIN queue_payload p USING (tenant,queue) WHERE g.tenant='tenant' AND g.queue='named-queue' \\gset" "SELECT 'snapshot:' || :captured_gen || ':' || :'captured_payload';" '\echo SNAPSHOT' >&"$oldfd"
barrier oldfill SNAPSHOT
expect old-snapshot "$(grep '^snapshot:' "$dir/oldfill.out")" 'snapshot:1:v1'
query "BEGIN; UPDATE queue_generation SET generation=2 WHERE tenant='tenant' AND queue='named-queue'; UPDATE queue_payload SET payload='v2' WHERE tenant='tenant' AND queue='named-queue'; COMMIT;" >/dev/null
read_current="SELECT g.generation || ':' || p.payload FROM queue_generation g JOIN queue_payload p USING (tenant,queue) WHERE g.tenant='tenant' AND g.queue='named-queue';"
expect reader-a-after-commit "$(query "$read_current")" '2:v2'
expect reader-b-after-commit "$(query "$read_current")" '2:v2'
printf "%s\n" 'BEGIN;' "SELECT generation FROM queue_generation WHERE tenant='tenant' AND queue='named-queue' FOR SHARE;" "INSERT INTO cache SELECT tenant,queue,:captured_gen,:'captured_payload' FROM queue_generation WHERE tenant='tenant' AND queue='named-queue' AND generation=:captured_gen RETURNING 'unexpected-old-insert';" 'COMMIT;' '\echo OLD_DONE' >&"$oldfd"
barrier oldfill OLD_DONE
expect old-fill-row-count "$(query 'SELECT count(*) FROM cache;')" '0'
expect reader-a-after-release "$(query "$read_current")" '2:v2'
expect reader-b-after-release "$(query "$read_current")" '2:v2'
# A real current fill and generation-joined cache hit, not an authoritative fallback.
query "BEGIN; SELECT generation FROM queue_generation WHERE tenant='tenant' AND queue='named-queue' FOR SHARE; INSERT INTO cache SELECT g.tenant,g.queue,g.generation,p.payload FROM queue_generation g JOIN queue_payload p USING (tenant,queue) WHERE g.tenant='tenant' AND g.queue='named-queue' AND g.generation=2; COMMIT;" >/dev/null
hit="SELECT c.generation || ':' || c.payload FROM cache c JOIN queue_generation g USING (tenant,queue,generation) WHERE c.tenant='tenant' AND c.queue='named-queue';"
expect current-cache-hit "$(query "$hit")" '2:v2'
# Exercise both real backend death windows; verify a competing writer is blocked first.
for stage in before after; do
  if [[ $stage == before ]]; then old=10; new=11; else old=20; new=21; fi
  query "BEGIN; DELETE FROM cache; UPDATE queue_generation SET generation=$old WHERE tenant='tenant' AND queue='named-queue'; UPDATE queue_payload SET payload='v$old' WHERE tenant='tenant' AND queue='named-queue'; COMMIT;" >/dev/null
  start_session "fill_$stage"
  fillfd=$session_fd
  printf "%s\n" 'BEGIN;' "SELECT 'locked:' || generation FROM queue_generation WHERE tenant='tenant' AND queue='named-queue' FOR SHARE;" >&"$fillfd"
  if [[ $stage == after ]]; then printf "%s\n" "INSERT INTO cache VALUES ('tenant','named-queue',$old,'v$old');" >&"$fillfd"; fi
  printf '%s\n' '\echo FILL_READY' >&"$fillfd"
  barrier "fill_$stage" FILL_READY
  expect "$stage-locked-generation" "$(grep '^locked:' "$dir/fill_$stage.out")" "locked:$old"
  start_session "writer_$stage"
  writerfd=$session_fd
  printf "%s\n" 'BEGIN;' "UPDATE queue_generation SET generation=$new WHERE tenant='tenant' AND queue='named-queue';" "UPDATE queue_payload SET payload='v$new' WHERE tenant='tenant' AND queue='named-queue';" 'COMMIT;' '\echo WRITER_COMMITTED' >&"$writerfd"
  await "$stage writer blocked" writer_blocked "$stage"
  expect "$stage-writer-blocked" "$(query "SELECT count(*) FROM pg_stat_activity WHERE application_name='writer_$stage' AND wait_event_type='Lock';")" '1'
  expect "$stage-backend-terminated" "$(query "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name='fill_$stage';")" 't'
  barrier "writer_$stage" WRITER_COMMITTED
  expect "$stage-writer-committed" "$(query "$read_current")" "$new:v$new"
  expect "$stage-no-stale-publication" "$(query 'SELECT count(*) FROM cache;')" '0'
done
