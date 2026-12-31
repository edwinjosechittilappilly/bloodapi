# Sourced only by the synthetic qualification launcher.
catalog_fault_qualification() {
    local path=/tenants/one/queues/triage status version hit_before entry_count sample heartbeat healthy_primary old_epoch locker_pid lock_fd scope
    local scratch=$work/faults
    mkdir "$scratch"
    fault_http() {
        local expected=$1 base=$2 auth=$3 method=$4
        shift 4
        local actual
        actual=$(curl --noproxy '*' --silent --show-error --max-time 7 --config "$auth" -X "$method" \
            -o "$scratch/body" -D "$scratch/headers" -w '%{http_code}' "$base$path" "$@")
        if [ "$actual" != "$expected" ]; then
            printf 'Catalog fault check: expected HTTP %s, got %s\n' "$expected" "$actual" >&2
            return 1
        fi
        [ "$(tr -d '\r' < "$scratch/headers" | grep -icx 'Cache-Control: no-store')" = 1 ]
    }
    count_log() { grep -cx "catalog $2" "$1" || :; }

    echo 'Catalog wire: committed fill and writer acknowledgements lost'
    clang -std=c11 -O2 -Wall -Wextra -Werror "$here/qualification/lost_commit.c" -o "$scratch/lost-commit"
    "$engine" cp "$scratch/lost-commit" "$pg_cid:/tmp/lost-commit"
    "$engine" exec -d --user "$uid:$gid" "$pg_cid" /tmp/lost-commit "$witness"
    for attempt in $(seq 1 30); do
        if "$engine" exec -e PGSSLMODE=disable -e PGGSSENCMODE=disable "$pg_cid" \
            pg_isready -h 127.0.0.1 -p 15432 -U catalog_app -d postgres >/dev/null; then break; fi
        [ "$attempt" -lt 30 ] || return 1
        sleep .03
    done
    catalog_restart b 15432
    fault_http 200 "$base_a" "$writer_auth" PUT -H 'Content-Type: application/json' -d '{"label":"commit-fill"}'
    version=$(jq -er '.version' "$scratch/body")
    : > "$witness/commit.arm"
    fault_http 503 "$base_b" "$reader_auth" GET
    [ -e "$witness/commit.lost" ]
    [ "$(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE tenant='one' AND queue='triage' AND version=$version AND body::jsonb->>'label'='commit-fill'")" = 1 ]
    rm "$witness/commit.lost"
    : > "$witness/commit.arm"
    fault_http 503 "$base_b" "$writer_auth" PUT -H 'Content-Type: application/json' -d '{"label":"commit-writer"}'
    [ -e "$witness/commit.lost" ]
    version=$((version + 1))
    [ "$(pg -c "SELECT a.version FROM catalog.queue_generations a JOIN catalog.queue_labels b USING (tenant,queue) WHERE a.tenant='one' AND a.queue='triage' AND b.label='commit-writer'")" = "$version" ]
    catalog_restart b 5432
    for base in "$base_a" "$base_b"; do
        fault_http 200 "$base" "$reader_auth" GET
        jq -e --argjson v "$version" '.label == "commit-writer" and .version == $v' "$scratch/body" >/dev/null
    done

    echo 'Catalog cache-only outage: healthy authority still returns a fresh authorized read'
    for scope in entries budget; do
        mkfifo "$scratch/sql-$scope"
        pg < "$scratch/sql-$scope" > "$scratch/locked-$scope" 2> "$scratch/lock-error-$scope" &
        locker_pid=$!
        exec {lock_fd}>"$scratch/sql-$scope"
        printf 'BEGIN;\n' >&"$lock_fd"
        if [ "$scope" = entries ]; then
            printf 'LOCK TABLE catalog.cache_entries IN ACCESS EXCLUSIVE MODE;\n' >&"$lock_fd"
        else
            printf 'SELECT singleton FROM catalog.cache_budget WHERE singleton FOR UPDATE;\n' >&"$lock_fd"
        fi
        printf '\\echo held\n' >&"$lock_fd"
        for attempt in $(seq 1 75); do
            if grep -qx held "$scratch/locked-$scope"; then break; fi
            [ "$attempt" -lt 75 ] || return 1
            sleep .02
        done
        fault_http 200 "$base_b" "$writer_auth" PUT -H 'Content-Type: application/json' -d "{\"label\":\"cache-only-$scope\"}"
        version=$(jq -er '.version' "$scratch/body")
        entry_count=$(count_log "$app_log_a" payload_read)
        fault_http 200 "$base_a" "$reader_auth" GET
        jq -e --argjson v "$version" --arg label "cache-only-$scope" '.version == $v and .label == $label' "$scratch/body" >/dev/null
        status=$(count_log "$app_log_a" payload_read)
        if [ "$scope" = entries ]; then
            [ "$status" -eq "$((entry_count + 1))" ]
        else
            [ "$status" -eq "$((entry_count + 2))" ] # Candidate, then a fresh read after confirmed rollback.
        fi
        printf 'ROLLBACK;\n\\q\n' >&"$lock_fd"
        exec {lock_fd}>&-
        wait "$locker_pid"
    done
    fault_http 200 "$base_a" "$reader_auth" GET

    echo 'Catalog clock: wall-step fence, lapsed monitor, new epoch clears cache'
    old_epoch=$catalog_epoch
    kill "$heartbeat_pid"
    wait "$heartbeat_pid" 2>/dev/null || :
    heartbeat_pid=
    [ "$(pg -c 'SELECT count(*) FROM catalog.cache_entries')" -gt 0 ]
    # A wall sample in the future is equivalent to the authority observing a
    # backward clock step relative to its last trusted sample. Do not change host clocks.
    pg -c "UPDATE catalog.cache_budget SET heartbeat_wall=clock_timestamp()+interval '1 minute'" >/dev/null
    hit_before=$(count_log "$app_log_a" hit)
    entry_count=$(count_log "$app_log_a" payload_read)
    fault_http 200 "$base_a" "$reader_auth" GET
    [ "$(count_log "$app_log_a" hit)" = "$hit_before" ]
    [ "$(count_log "$app_log_a" payload_read)" -eq "$((entry_count + 1))" ]
    heartbeat=$(pg -c 'SELECT heartbeat_ns FROM catalog.cache_budget')
    for attempt in $(seq 1 80); do
        sample=$(boot_now)
        [ "$sample" -lt "$heartbeat" ] || break
        [ "$attempt" -lt 80 ] || return 1
        sleep .025
    done
    [ "$(pg -c "SET ROLE catalog_supervisor; SELECT catalog.cache_heartbeat('$old_epoch',$sample,2000000000)")" = rejected ]
    fault_http 200 "$base_b" "$reader_auth" GET
    catalog_epoch=catalog-$(openssl rand -hex 24)
    start_catalog_clock
    [ "$(pg -c 'SELECT count(*) FROM catalog.cache_entries')" = 0 ]
    catalog_restart a 5432
    catalog_restart b 5432
    fault_http 200 "$base_a" "$reader_auth" GET
    hit_before=$(count_log "$app_log_b" hit)
    fault_http 200 "$base_b" "$reader_auth" GET
    [ "$(count_log "$app_log_b" hit)" -eq "$((hit_before + 1))" ]

    echo 'Catalog topology: restart rejects old authority pins, preserves acknowledged data, and clears old entries'
    healthy_primary=$catalog_primary
    kill "$heartbeat_pid"
    wait "$heartbeat_pid" 2>/dev/null || :
    heartbeat_pid=
    catalog_stop "$dir_a"
    catalog_stop "$dir_b"
    timeout 20 "$engine" stop -t 8 "$pg_cid" >/dev/null
    timeout 20 "$engine" start "$pg_cid" >/dev/null
    pg_wait_final
    [ "$(pg -c 'SELECT catalog.authority_identity()')" != "$healthy_primary" ]
    [ "$(pg -c 'SELECT count(*) FROM catalog.cache_entries')" -gt 0 ]
    catalog_start a 5432
    catalog_start b 5432
    fault_http 503 "$base_a" "$reader_auth" GET
    fault_http 503 "$base_b" "$reader_auth" GET
    [ "$(pg -c "SELECT version FROM catalog.queue_generations WHERE tenant='one' AND queue='triage'")" = "$version" ]
    catalog_primary=$(pg -c 'SELECT catalog.authority_identity()')
    catalog_epoch=catalog-$(openssl rand -hex 24)
    start_catalog_clock
    [ "$(pg -c 'SELECT count(*) FROM catalog.cache_entries')" = 0 ]
    catalog_restart a 5432
    catalog_restart b 5432
    for base in "$base_a" "$base_b"; do
        fault_http 200 "$base" "$reader_auth" GET
        jq -e --argjson v "$version" '.version == $v and .label == "cache-only-budget"' "$scratch/body" >/dev/null
    done

    echo 'Catalog outage: live gateway refuses access when the database or issuer is unavailable'
    cat "$work/pg_hba.conf" > "$scratch/hba"
    printf '%s\n' 'local all postgres peer' > "$work/pg_hba.conf"
    [ "$(pg -c 'SELECT pg_reload_conf()')" = t ]
    for attempt in $(seq 1 30); do
        if "$engine" exec -e PGSSLMODE=disable "$pg_cid" psql -w -h 127.0.0.1 -U catalog_app postgres -c 'SELECT 1' > "$scratch/hba-refusal" 2>&1; then
            [ "$attempt" -lt 30 ] || return 1
            sleep .05
        else
            grep -q 'pg_hba.conf' "$scratch/hba-refusal"
            break
        fi
    done
    fault_http 503 "$base_a" "$reader_auth" GET
    fault_http 503 "$base_b" "$reader_auth" GET
    cat "$scratch/hba" > "$work/pg_hba.conf"
    [ "$(pg -c 'SELECT pg_reload_conf()')" = t ]
    for attempt in $(seq 1 30); do
        if "$engine" exec -e PGSSLMODE=disable "$pg_cid" psql -w -h 127.0.0.1 -U catalog_app postgres -c 'SELECT 1' >/dev/null 2>&1; then break; fi
        [ "$attempt" -lt 30 ] || return 1
        sleep .05
    done
    fault_http 200 "$base_a" "$reader_auth" GET
    timeout 10 "$engine" stop -t 2 "$issuer_verifier" >/dev/null
    fault_http 503 "$base_a" "$reader_auth" GET
    fault_http 503 "$base_b" "$reader_auth" GET
    status=$(pg -c 'SELECT count(*) FROM catalog.queue_labels')
    [ "$status" -ge 2 ]
    printf '%s\n' 'PASS catalog committed reply loss, cache clock fencing and clearing, topology pin, primary access outage, and issuer outage'
}
