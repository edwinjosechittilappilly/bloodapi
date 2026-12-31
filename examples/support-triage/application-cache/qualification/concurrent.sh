# Sourced by replay.sh after both gateways are ready and before wire qualification.
catalog_concurrent_qualification() {
    local root="$work/concurrent" issuer_sql=${issuer_url//\'/\'\'}
    local reader_sql=${reader_subject//\'/\'\'} other_sql=${other_subject//\'/\'\'}
    local sample start finish a_pid b_pid backend i rc=0
    mkdir -p "$root"
    echo 'Catalog HTTP: concurrent admissions at the cache cap'
    concurrent_fail() { printf 'catalog concurrent qualification: %s\n' "$*" >&2; return 1; }
    [[ $(pg -c 'SELECT count(*) FROM catalog.cache_entries') == 0 ]] || { concurrent_fail 'cache was not initially empty'; return 1; }

    # Distinct synthetic principals fill one separate queue via the real grant,
    # authority and cache routines. Batches release the budget lock frequently
    # enough for the independent clock supervisor to renew its lease.
    pg <<SQL >/dev/null
SET ROLE catalog_supervisor;
SELECT catalog.set_grant('$issuer_sql','cap-writer','cap-seed','seed','write');
SELECT catalog.set_grant('$issuer_sql','cap-' || i,'cap-seed','seed','read') FROM generate_series(1,1024) i;
RESET ROLE;
SET ROLE catalog_app;
SELECT catalog.change_queue('$issuer_sql','cap-writer','cap-seed','seed','seed');
SQL
    for ((start=1; start<=1024; start+=32)); do
        finish=$((start+31))
        sample=$(boot_now) || return
        [[ $sample =~ ^[0-9]+$ ]] || { concurrent_fail 'invalid clock sample'; return 1; }
        pg <<SQL >/dev/null || return
SET ROLE catalog_app;
DO \$\$
DECLARE i integer; result text;
BEGIN
    FOR i IN $start..$finish LOOP
        SELECT status INTO result FROM catalog.cache_publish('$issuer_sql','cap-' || i,'cap-seed','seed',1,'$catalog_epoch',$sample,'{"queue":"seed","version":1,"label":"seed"}');
        IF result <> 'published' THEN RAISE EXCEPTION 'seed publication failed: %', result; END IF;
    END LOOP;
END \$\$;
SQL
    done
    [[ $(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE tenant='cap-seed' AND queue='seed'") == 1024 ]] || { concurrent_fail 'seed did not fill cache'; return 1; }
    pg -c "SELECT encode(key,'hex') FROM catalog.cache_entries ORDER BY published_at,key LIMIT 2" > "$root/victims"
    [[ $(wc -l < "$root/victims") -eq 2 ]] || return 1

    rm -f "$witness/inserted.arm" "$witness/inserted.claimed" "$witness/inserted.ready" "$witness/inserted.release" "$witness/inserted.tmp"
    : > "$witness/inserted.arm"
    (curl --noproxy '*' --silent --show-error --max-time 7 --config "$reader_auth" -o "$root/a.body" -w '%{http_code}' "$base_a/tenants/one/queues/triage" > "$root/a.status") &
    a_pid=$!
    # Start B as soon as A exposes the actual post-insert backend. This avoids
    # a separate process startup after observing the witness.
    (
        for ((i=0; i<1000; i++)); do
            [[ -f $witness/inserted.ready ]] && break
            sleep .005
        done
        [[ -f $witness/inserted.ready ]] || exit 1
        curl --noproxy '*' --silent --show-error --max-time 7 --config "$other_auth" -o "$root/b.body" -w '%{http_code}' "$base_b/tenants/two/queues/triage" > "$root/b.status"
    ) &
    b_pid=$!
    for ((i=0; i<1000; i++)); do
        [[ -f $witness/inserted.ready ]] && break
        sleep .005
    done
    if [[ ! -f $witness/inserted.ready ]]; then
        : > "$witness/inserted.release"
        wait "$a_pid" || :; wait "$b_pid" || :
        concurrent_fail 'A did not reach inserted witness'; return 1
    fi
    backend=$(<"$witness/inserted.ready")
    if [[ ! $backend =~ ^[0-9]+$ ]]; then
        : > "$witness/inserted.release"
        wait "$a_pid" || :; wait "$b_pid" || :
        concurrent_fail 'invalid A backend'; return 1
    fi
    # A heartbeat can be ahead of B in the lock queue. Follow B's whole
    # wait chain, not just its immediate blocker, before releasing A.
    pg > /dev/null 2>"$root/block.log" <<SQL || rc=1
DO \$\$
DECLARE until_time timestamptz := clock_timestamp() + interval '350 milliseconds';
BEGIN
    LOOP
        PERFORM pg_stat_clear_snapshot();
        IF EXISTS (
            WITH RECURSIVE blocked(pid) AS (
                SELECT pid FROM pg_stat_activity
                WHERE pid NOT IN (pg_backend_pid(), $backend)
                  AND state = 'active' AND wait_event_type = 'Lock'
                  AND query LIKE '%catalog.cache_publish%'
                UNION
                SELECT unnest(pg_blocking_pids(pid)) FROM blocked WHERE pid > 0
            )
            SELECT 1 FROM blocked WHERE pid = $backend
        ) THEN
            RAISE NOTICE 'concurrent-cache-blocked';
            RETURN;
        END IF;
        IF clock_timestamp() >= until_time THEN
            RAISE EXCEPTION 'B did not block in cache_publish';
        END IF;
        PERFORM pg_sleep(0.005);
    END LOOP;
END \$\$;
SQL
    : > "$witness/inserted.release"
    wait "$a_pid" || rc=1
    wait "$b_pid" || rc=1
    rm -f "$witness/inserted.arm" "$witness/inserted.claimed" "$witness/inserted.ready" "$witness/inserted.release" "$witness/inserted.tmp"
    [[ $rc == 0 ]] && grep -q concurrent-cache-blocked "$root/block.log" || { concurrent_fail 'concurrent publication was not observed'; return 1; }
    [[ $(<"$root/a.status") == 200 && $(<"$root/b.status") == 200 ]] || { concurrent_fail 'concurrent requests did not both return 200'; return 1; }
    jq -e '.queue == "triage" and .label == "first" and .version == 1' "$root/a.body" >/dev/null || return
    jq -e '.queue == "triage" and .label == "other" and .version == 1' "$root/b.body" >/dev/null || return

    local victim1 victim2
    { read -r victim1; read -r victim2; } < "$root/victims"
    [[ $(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE key IN (decode('$victim1','hex'),decode('$victim2','hex'))") == 0 ]] || { concurrent_fail 'oldest seed entries survived'; return 1; }
    [[ $(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE tenant='cap-seed' AND queue='seed'") == 1022 ]] || { concurrent_fail 'wrong seed eviction count'; return 1; }
    [[ $(pg -c "SELECT count(*) FROM catalog.cache_entries e JOIN catalog.grants g ON g.tenant=e.tenant AND g.queue=e.queue AND e.key=catalog.cache_key(e.tenant,e.queue,g.issuer,g.subject,g.role,'queue-json-v1','schema-v1',e.version::text) JOIN catalog.queue_generations v ON v.tenant=e.tenant AND v.queue=e.queue AND v.version=e.version WHERE (e.tenant='one' AND e.queue='triage' AND g.issuer='$issuer_sql' AND g.subject='$reader_sql' AND e.body::jsonb->>'label'='first') OR (e.tenant='two' AND e.queue='triage' AND g.issuer='$issuer_sql' AND g.subject='$other_sql' AND e.body::jsonb->>'label'='other')") == 2 ]] || { concurrent_fail 'new scoped entries missing or stale'; return 1; }
    [[ $(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE queue='triage' AND tenant IN ('one','two')") == 2 ]] || { concurrent_fail 'unexpected scoped or stale entry'; return 1; }
    [[ $(pg -c "SELECT (count(*)=1024 AND COALESCE(sum(e.accounted),0)=b.bytes AND b.entries=count(*) AND b.bytes<=16777216 AND bool_and(e.accounted=octet_length(e.body)+2*octet_length(e.key)+256 AND e.accounted<=65536 AND e.wall_deadline=e.published_at+interval '60 seconds')) FROM catalog.cache_entries e CROSS JOIN catalog.cache_budget b WHERE b.singleton GROUP BY b.entries,b.bytes") == t ]] || { concurrent_fail 'cache accounting mismatch'; return 1; }
    # Clear only this synthetic cache, under the same budget lock, so subsequent
    # qualification starts cold without changing the active clock epoch.
    pg <<'SQL' >/dev/null
BEGIN;
SELECT singleton FROM catalog.cache_budget WHERE singleton FOR UPDATE;
DELETE FROM catalog.cache_entries;
UPDATE catalog.cache_budget SET entries=0,bytes=0 WHERE singleton;
COMMIT;
SQL
}
