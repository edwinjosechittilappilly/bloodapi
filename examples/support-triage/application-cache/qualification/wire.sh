# Sourced by replay.sh after starting the two gateways and private authority.
# All traffic below goes through nginx and Oathkeeper, never directly to a socket.
catalog_wire_qualification() {
    local path=/tenants/one/queues/triage stage pid backend before after n label
    local root="$work/wire" url_a="$base_a/tenants/one/queues/triage" url_b="$base_b/tenants/one/queues/triage"
    mkdir -p "$root"

    wire_fail() { printf 'catalog qualification: %s\n' "$*" >&2; return 1; }
    wire_wait() {
        local file=$1 i
        for ((i=0; i<150; i++)); do
            [[ -f $file ]] && return 0
            sleep 0.01
        done
        wire_fail "timed out waiting for ${file##*/}"
    }
    wire_call() {
        local name=$1 auth=$2 method=$3 url=$4 data=${5-}
        local -a args=(--noproxy '*' --silent --show-error --max-time 7 --config "$auth" -X "$method" -D "$root/$name.headers" -o "$root/$name.body" -w '%{http_code}')
        if [[ $method == PUT ]]; then args+=(-H 'Content-Type: application/json' --data "$data"); fi
        curl "${args[@]}" "$url" > "$root/$name.status"
    }
    wire_status() { [[ $(<"$root/$1.status") == "$2" ]] || wire_fail "$1: expected HTTP $2"; }
    wire_item() {
        wire_status "$1" 200 || return
        jq -e --arg label "$2" '.queue == "triage" and .label == $label and (.version | type == "number")' "$root/$1.body" >/dev/null || wire_fail "$1: unexpected queue"
    }
    wire_update() {
        wire_call "$1" "$writer_auth" PUT "$url_b" "{\"label\":\"$2\"}" || return
        wire_status "$1" 200
    }
    wire_arm() {
        local s=$1
        rm -f "$witness/$s.arm" "$witness/$s.claimed" "$witness/$s.ready" "$witness/$s.release"
        : > "$witness/$s.arm"
    }
    wire_start() {
        local s=$1
        wire_arm "$s"
        (wire_call paused "$reader_auth" GET "$url_a") &
        pid=$!
        wire_wait "$witness/$s.ready" || return
        backend=$(<"$witness/$s.ready")
        [[ $backend =~ ^[0-9]+$ ]] || wire_fail 'invalid witness backend'
    }
    wire_release() { : > "$witness/$1.release"; wait "$pid"; }
    wire_both() {
        wire_call check-a "$reader_auth" GET "$url_a" && wire_item check-a "$1" || return
        wire_call check-b "$reader_auth" GET "$url_b" && wire_item check-b "$1"
    }
    wire_count() { grep -c "^catalog $2$" "$1" || :; }
    wire_grant() {
        local subject=$1 tenant=$2 queue=$3 role=$4 issuer_sql subject_sql
        issuer_sql=${issuer_url//\'/\'\'}; subject_sql=${subject//\'/\'\'}
        pg -c "SET ROLE catalog_supervisor; SELECT catalog.set_grant('$issuer_sql','$subject_sql','$tenant','$queue',$role)" >/dev/null
    }

    wire_call initial "$reader_auth" GET "$url_a" && wire_item initial first || return
    jq -e '.version == 1' "$root/initial.body" >/dev/null || return
    printf 'Catalog HTTP: initial %s\n' "$(jq -c . "$root/initial.body")"
    echo 'Catalog HTTP: stale fill after acknowledged update'
    wire_update cold-update before-update || return
    wire_start snapshot || return
    wire_update update after-update || return
    wire_both after-update || return
    wire_release snapshot || return
    wire_item paused after-update || return
    wire_both after-update || return
    [[ $(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE tenant='one' AND queue='triage' AND body::jsonb->>'label'='before-update'") == 0 ]] || wire_fail 'old update snapshot published' || return

    echo 'Catalog HTTP: deletion and recreation fence'
    wire_update cold-recreate before-delete || return
    wire_start snapshot || return
    wire_call delete "$writer_auth" DELETE "$url_b" || return
    wire_status delete 200 || return
    wire_call deleted-a "$reader_auth" GET "$url_a" || return
    wire_status deleted-a 404 || return
    wire_call deleted-b "$reader_auth" GET "$url_b" || return
    wire_status deleted-b 404 || return
    wire_update recreate after-recreate || return
    wire_both after-recreate || return
    wire_release snapshot || return
    wire_item paused after-recreate || return
    wire_both after-recreate || return
    [[ $(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE tenant='one' AND queue='triage' AND body::jsonb->>'label'='before-delete'") == 0 ]] || wire_fail 'tombstoned snapshot published' || return

    echo 'Catalog HTTP: PostgreSQL backend loss before and after insert'
    for stage in locked inserted; do
        wire_update "cold-$stage" "before-$stage" || return
        wire_start "$stage" || return
        [[ $(pg -c "SELECT pg_terminate_backend($backend)") == t ]] || wire_fail 'fill backend termination failed' || return
        wire_update "write-$stage" "after-$stage" || return
        wire_release "$stage" || return
        wire_status paused 503 || return
        wire_both "after-$stage" || return
        [[ $(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE tenant='one' AND queue='triage' AND body::jsonb->>'label'='before-$stage'") == 0 ]] || wire_fail "$stage: old fill published" || return
    done

    echo 'Catalog HTTP: writer waits for the fill lock'
    wire_update cold-lock before-lock || return
    wire_start locked || return
    (wire_update waiting-writer after-lock) &
    local writer_pid=$!
    local blocked=0 i
    for ((i=0; i<30; i++)); do
        n=$(pg -c "SELECT count(*) FROM pg_stat_activity WHERE $backend = ANY(pg_blocking_pids(pid))") || return
        if [[ $n != 0 ]]; then blocked=1; break; fi
        sleep 0.005
    done
    [[ $blocked == 1 ]] || { : > "$witness/locked.release"; wire_fail 'writer did not wait for fill lock'; return 1; }
    wire_release locked || return
    wire_item paused before-lock || return
    wait "$writer_pid" || return
    wire_both after-lock || return

    echo 'Catalog HTTP: warm authorized reads skip payload reads'
    wire_update cold-metrics metrics || return
    wire_call warm "$reader_auth" GET "$url_a" && wire_item warm metrics || return
    before=$(wire_count "$app_log_a" payload_read)
    local generation_before hit_before
    generation_before=$(wire_count "$app_log_a" generation_check)
    hit_before=$(wire_count "$app_log_a" hit)
    for ((i=0; i<4; i++)); do wire_call "hit-$i" "$reader_auth" GET "$url_a" && wire_item "hit-$i" metrics || return; done
    after=$(wire_count "$app_log_a" payload_read)
    [[ $after == "$before" && $(( $(wire_count "$app_log_a" generation_check) - generation_before )) -ge 4 && $(( $(wire_count "$app_log_a" hit) - hit_before )) -ge 4 ]] || wire_fail 'warm requests did not reduce payload reads' || return

    echo 'Catalog HTTP: list changes bypass the cache'
    local list="$base_a/tenants/empty/queues" list_before list_hits entries_before
    list_before=$(wire_count "$app_log_a" set_payload_read)
    list_hits=$(wire_count "$app_log_a" hit)
    entries_before=$(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE tenant='empty'")
    wire_call list-empty "$reader_auth" GET "$list" && wire_status list-empty 200 || return
    jq -e '. == []' "$root/list-empty.body" >/dev/null || return
    wire_grant "$writer_subject" empty triage "'write'" || return
    wire_grant "$reader_subject" empty triage "'read'" || return
    wire_call list-create "$writer_auth" PUT "$base_b/tenants/empty/queues/triage" '{"label":"listed"}' && wire_status list-create 200 || return
    wire_call list-populated "$reader_auth" GET "$list" && wire_status list-populated 200 || return
    jq -e 'length == 1 and .[0].queue == "triage" and .[0].label == "listed" and .[0].version == 1' "$root/list-populated.body" >/dev/null || return
    wire_grant "$reader_subject" empty triage NULL || return
    wire_call list-revoked "$reader_auth" GET "$list" && wire_status list-revoked 200 || return
    jq -e '. == []' "$root/list-revoked.body" >/dev/null || return
    [[ $(( $(wire_count "$app_log_a" set_payload_read) - list_before )) -eq 3 && $(wire_count "$app_log_a" hit) == "$list_hits" && $(pg -c "SELECT count(*) FROM catalog.cache_entries WHERE tenant='empty'") == "$entries_before" ]] || wire_fail 'list was cached or bypassed authority' || return

    echo 'Catalog Chromium: protected revocation and tenant denial'
    # A valid grant and no queue exercises absence instead of revoked access.
    wire_grant "$reader_subject" one absent "'read'" || return
    rm -f "$work/browser-warm" "$work/browser-revoked"
    node "$(dirname "${BASH_SOURCE[0]}")/browser.mjs" "$base_a" "$reader_auth" "$other_auth" "$work" "$playwright_module" &
    local browser_pid=$!
    wire_wait "$work/browser-warm" || return
    wire_grant "$reader_subject" one triage NULL || return
    : > "$work/browser-revoked"
    wait "$browser_pid" || return
    wire_grant "$reader_subject" one triage "'read'" || return
}
