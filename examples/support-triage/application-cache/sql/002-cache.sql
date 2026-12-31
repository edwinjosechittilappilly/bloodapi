-- Synthetic single-primary cache. CLOCK_BOOTTIME samples are supplied by the
-- co-located, independently guarded native client and supervisor.
BEGIN;
SET LOCAL ROLE catalog_owner;
CREATE TABLE catalog.cache_budget (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    enabled boolean NOT NULL DEFAULT false,
    epoch text,
    postmaster timestamptz,
    heartbeat_sample_ns bigint,
    heartbeat_ns bigint,
    heartbeat_wall timestamptz,
    heartbeat_wall_deadline timestamptz,
    entries integer NOT NULL DEFAULT 0 CHECK (entries BETWEEN 0 AND 1024),
    bytes bigint NOT NULL DEFAULT 0 CHECK (bytes BETWEEN 0 AND 16777216)
);
INSERT INTO catalog.cache_budget (singleton) VALUES (true);
CREATE TABLE catalog.cache_epochs (epoch text PRIMARY KEY);
CREATE TABLE catalog.cache_entries (
    key bytea PRIMARY KEY,
    tenant text NOT NULL,
    queue text NOT NULL,
    version bigint NOT NULL,
    body text NOT NULL,
    published_at timestamptz NOT NULL,
    wall_deadline timestamptz NOT NULL,
    ttl_deadline_ns bigint NOT NULL,
    accounted integer NOT NULL CHECK (accounted <= 65536)
);

-- A 2000-byte ceiling leaves room for the btree tuple header on the default
-- PostgreSQL 17 block size. Each component has an unambiguous 32-bit length.
CREATE FUNCTION catalog.cache_key(VARIADIC parts text[]) RETURNS bytea
LANGUAGE plpgsql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
DECLARE part text; result bytea := ''::bytea; b bytea;
BEGIN
    FOREACH part IN ARRAY parts LOOP
        IF part IS NULL THEN RETURN NULL; END IF;
        b := convert_to(part, 'UTF8');
        IF octet_length(result)::bigint + octet_length(b) + 4 > 2000 THEN RETURN NULL; END IF;
        result := result || int4send(octet_length(b)) || b;
    END LOOP;
    RETURN result;
END $$;

-- The operator must use a new, unpredictable epoch after every loss of clock
-- confidence. Disabling fences readers; enabling always clears under budget.
CREATE FUNCTION catalog.cache_configure(p_epoch text, p_now_ns bigint, p_lease_ns bigint)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE b catalog.cache_budget%ROWTYPE; now_wall timestamptz := clock_timestamp();
BEGIN
    SELECT * INTO b FROM catalog.cache_budget WHERE singleton FOR UPDATE;
    IF p_epoch IS NOT NULL AND (p_epoch = '' OR octet_length(p_epoch) > 512 OR
       EXISTS (SELECT 1 FROM catalog.cache_epochs e WHERE e.epoch = p_epoch) OR
       p_now_ns IS NULL OR p_now_ns < 0 OR p_lease_ns IS NULL OR
       p_lease_ns NOT BETWEEN 1 AND 2000000000 OR
       p_now_ns > 9223372036854775807 - p_lease_ns OR pg_is_in_recovery()) THEN
        DELETE FROM catalog.cache_entries;
        UPDATE catalog.cache_budget SET enabled = false, epoch = NULL,
            entries = 0, bytes = 0 WHERE singleton;
        RETURN 'rejected';
    END IF;
    DELETE FROM catalog.cache_entries;
    IF p_epoch IS NOT NULL THEN INSERT INTO catalog.cache_epochs VALUES (p_epoch); END IF;
    UPDATE catalog.cache_budget SET enabled = p_epoch IS NOT NULL,
        epoch = p_epoch,
        postmaster = CASE WHEN p_epoch IS NULL THEN NULL ELSE pg_postmaster_start_time() END,
        heartbeat_sample_ns = CASE WHEN p_epoch IS NULL THEN NULL ELSE p_now_ns END,
        heartbeat_ns = CASE WHEN p_epoch IS NULL THEN NULL ELSE p_now_ns + p_lease_ns END,
        heartbeat_wall = CASE WHEN p_epoch IS NULL THEN NULL ELSE now_wall END,
        heartbeat_wall_deadline = CASE WHEN p_epoch IS NULL THEN NULL ELSE now_wall + p_lease_ns * interval '1 microsecond' / 1000 END,
        entries = 0, bytes = 0 WHERE singleton;
    RETURN 'configured';
END $$;
CREATE FUNCTION catalog.cache_heartbeat(p_epoch text, p_now_ns bigint, p_lease_ns bigint)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE b catalog.cache_budget%ROWTYPE; now_wall timestamptz;
BEGIN
    SELECT * INTO b FROM catalog.cache_budget WHERE singleton FOR UPDATE;
    now_wall := clock_timestamp();
    IF NOT b.enabled OR p_epoch IS NULL OR p_epoch IS DISTINCT FROM b.epoch OR
       b.postmaster IS DISTINCT FROM pg_postmaster_start_time() OR pg_is_in_recovery() OR
       p_now_ns IS NULL OR p_now_ns < b.heartbeat_sample_ns OR p_now_ns >= b.heartbeat_ns OR
       p_lease_ns IS NULL OR p_lease_ns NOT BETWEEN 1 AND 2000000000 OR
       p_now_ns > 9223372036854775807 - p_lease_ns OR
       now_wall < b.heartbeat_wall OR now_wall >= b.heartbeat_wall_deadline THEN
        UPDATE catalog.cache_budget SET enabled = false WHERE singleton;
        RETURN 'rejected';
    END IF;
    UPDATE catalog.cache_budget SET heartbeat_sample_ns = p_now_ns, heartbeat_ns = p_now_ns + p_lease_ns,
        heartbeat_wall = now_wall,
        heartbeat_wall_deadline = now_wall + p_lease_ns * interval '1 microsecond' / 1000
    WHERE singleton;
    RETURN 'renewed';
END $$;

CREATE FUNCTION catalog.cache_hit(p_issuer text, p_subject text, p_tenant text, p_queue text,
    p_epoch text, p_now_ns bigint)
RETURNS TABLE(status text, body text, ttl_deadline_ns bigint, heartbeat_deadline_ns bigint, version bigint)
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT CASE WHEN g.role IS NULL THEN 'denied'
                WHEN NOT (b.enabled AND p_epoch IS NOT NULL AND p_epoch = b.epoch
                    AND b.postmaster = pg_postmaster_start_time() AND NOT pg_is_in_recovery()
                    AND p_now_ns > 0 AND p_now_ns < b.heartbeat_ns
                    AND t.now_wall >= b.heartbeat_wall AND t.now_wall < b.heartbeat_wall_deadline)
                    OR p_now_ns IS NULL THEN 'bypass'
                WHEN k.key IS NULL THEN 'bypass'
                WHEN e.key IS NULL THEN 'miss' ELSE 'hit' END,
           e.body, e.ttl_deadline_ns, b.heartbeat_ns, e.version
    FROM catalog.cache_budget b
    CROSS JOIN LATERAL (SELECT clock_timestamp() AS now_wall OFFSET 0) t
    LEFT JOIN catalog.grants g ON g.issuer = p_issuer AND g.subject = p_subject
        AND g.tenant = p_tenant AND g.queue = p_queue
    LEFT JOIN catalog.queue_generations v ON v.tenant = p_tenant AND v.queue = p_queue
    LEFT JOIN LATERAL (SELECT catalog.cache_key(p_tenant,p_queue,p_issuer,p_subject,g.role,
        'queue-json-v1','schema-v1',v.version::text) AS key) k ON true
    LEFT JOIN catalog.cache_entries e ON e.key = k.key AND e.tenant = v.tenant AND e.queue = v.queue
        AND e.version = v.version AND t.now_wall >= e.published_at AND t.now_wall < e.wall_deadline
        AND p_now_ns < e.ttl_deadline_ns AND b.enabled AND p_epoch = b.epoch
        AND b.postmaster = pg_postmaster_start_time() AND NOT pg_is_in_recovery()
        AND p_now_ns > 0 AND p_now_ns < b.heartbeat_ns
        AND t.now_wall >= b.heartbeat_wall AND t.now_wall < b.heartbeat_wall_deadline
    WHERE b.singleton
$$;

CREATE FUNCTION catalog.lock_fill(p_issuer text, p_subject text, p_tenant text, p_queue text,
    p_expected_version bigint) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE v bigint;
BEGIN
    PERFORM 1 FROM catalog.grants g WHERE g.issuer=p_issuer AND g.subject=p_subject
        AND g.tenant=p_tenant AND g.queue=p_queue FOR SHARE;
    IF NOT FOUND THEN RETURN 'denied'; END IF;
    SELECT q.version INTO v FROM catalog.queue_generations q
        WHERE q.tenant=p_tenant AND q.queue=p_queue FOR SHARE;
    IF NOT FOUND OR v IS DISTINCT FROM p_expected_version THEN RETURN 'conflict'; END IF;
    RETURN 'eligible';
END $$;
CREATE FUNCTION catalog.cache_publish(p_issuer text, p_subject text, p_tenant text, p_queue text,
    p_expected_version bigint, p_epoch text, p_sample_ns bigint, p_body text)
RETURNS TABLE(status text, ttl_deadline_ns bigint, heartbeat_deadline_ns bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE r text; k bytea; n integer; b catalog.cache_budget%ROWTYPE;
    wall timestamptz; victim bytea;
BEGIN
    r := catalog.lock_fill(p_issuer,p_subject,p_tenant,p_queue,p_expected_version);
    IF r <> 'eligible' THEN RETURN QUERY SELECT r, NULL::bigint, NULL::bigint; RETURN; END IF;
    SELECT g.role INTO r FROM catalog.grants g WHERE g.issuer=p_issuer AND g.subject=p_subject
        AND g.tenant=p_tenant AND g.queue=p_queue;
    k := catalog.cache_key(p_tenant,p_queue,p_issuer,p_subject,r,
        'queue-json-v1','schema-v1',p_expected_version::text);
    IF k IS NULL OR p_body IS NULL OR octet_length(p_body)::bigint + 2 * octet_length(k) + 256 > 65536 THEN
        RETURN QUERY SELECT 'bypass'::text, NULL::bigint, NULL::bigint; RETURN;
    END IF;
    n := octet_length(p_body) + 2 * octet_length(k) + 256;
    SELECT * INTO b FROM catalog.cache_budget WHERE singleton FOR UPDATE;
    wall := clock_timestamp();
    IF NOT b.enabled OR p_epoch IS NULL OR p_epoch IS DISTINCT FROM b.epoch OR
       b.postmaster IS DISTINCT FROM pg_postmaster_start_time() OR pg_is_in_recovery() OR
       p_sample_ns IS NULL OR p_sample_ns <= 0 OR p_sample_ns >= b.heartbeat_ns OR
       p_sample_ns > 9223372036854775807 - 60000000000 OR
       wall < b.heartbeat_wall OR wall >= b.heartbeat_wall_deadline THEN
        RETURN QUERY SELECT 'bypass'::text, NULL::bigint, NULL::bigint; RETURN;
    END IF;
    DELETE FROM catalog.cache_entries e WHERE e.key = k OR wall >= e.wall_deadline
        OR p_sample_ns >= e.ttl_deadline_ns OR wall < e.published_at;
    SELECT count(*)::integer, COALESCE(sum(e.accounted),0) INTO b.entries,b.bytes FROM catalog.cache_entries e;
    WHILE b.entries >= 1024 OR b.bytes + n > 16777216 LOOP
        SELECT e.key INTO victim FROM catalog.cache_entries e ORDER BY e.published_at, e.key LIMIT 1;
        DELETE FROM catalog.cache_entries e WHERE e.key = victim RETURNING e.accounted INTO n;
        b.entries := b.entries - 1; b.bytes := b.bytes - n;
        n := octet_length(p_body) + 2 * octet_length(k) + 256;
    END LOOP;
    INSERT INTO catalog.cache_entries VALUES (k,p_tenant,p_queue,p_expected_version,p_body,
        wall,wall + interval '60 seconds',p_sample_ns + 60000000000,n);
    UPDATE catalog.cache_budget SET entries=b.entries+1, bytes=b.bytes+n WHERE singleton;
    RETURN QUERY SELECT 'published'::text, p_sample_ns + 60000000000, b.heartbeat_ns;
END $$;
GRANT EXECUTE ON FUNCTION catalog.cache_hit(text,text,text,text,text,bigint),
    catalog.lock_fill(text,text,text,text,bigint),
    catalog.cache_publish(text,text,text,text,bigint,text,bigint,text) TO catalog_app;
GRANT EXECUTE ON FUNCTION catalog.cache_configure(text,bigint,bigint),
    catalog.cache_heartbeat(text,bigint,bigint) TO catalog_supervisor;
COMMIT;
