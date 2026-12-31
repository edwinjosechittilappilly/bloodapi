-- Run against a disposable authority with both migrations applied. The sampled
-- elapsed values are controlled here to exercise exact SQL deadline boundaries;
-- real elapsed time and monitoring are exercised by the application replay.
BEGIN;
DO $$
DECLARE phase integer; i integer; actor text; payload text; epoch text; sample bigint;
        bytes_used bigint; entries_used integer; actual_bytes bigint; actual_entries integer;
BEGIN
    PERFORM catalog.set_grant('bounds', 'writer', 'tenant', 'queue', 'write');
    PERFORM catalog.change_queue('bounds', 'writer', 'tenant', 'queue', 'payload');
    FOR phase IN 1..2 LOOP
        epoch := 'bounds-test-' || phase;
        IF catalog.cache_configure(epoch, 1, 2000000000) <> 'configured' THEN
            RAISE EXCEPTION 'cache could not be configured for bounds test';
        END IF;
        payload := repeat('x', CASE phase WHEN 1 THEN 1 ELSE 64000 END);
        FOR i IN 1..CASE phase WHEN 1 THEN 1025 ELSE 280 END LOOP
            actor := 'reader-' || i;
            PERFORM catalog.set_grant('bounds', actor, 'tenant', 'queue', 'read');
            -- Keep the wall lease alive while intentionally keeping the fill age
            -- controlled. Monotonic expiry is separately checked below.
            IF catalog.cache_heartbeat(epoch, 1, 2000000000) <> 'renewed' THEN
                RAISE EXCEPTION 'test heartbeat unexpectedly lost';
            END IF;
            IF (SELECT status FROM catalog.cache_publish('bounds', actor, 'tenant', 'queue', 1, epoch, 1, payload)) <> 'published' THEN
                RAISE EXCEPTION 'eligible test entry refused';
            END IF;
        END LOOP;
        SELECT b.entries, b.bytes INTO entries_used, bytes_used FROM catalog.cache_budget b;
        SELECT count(*), COALESCE(sum(e.accounted),0) INTO actual_entries, actual_bytes FROM catalog.cache_entries e;
        IF entries_used <> actual_entries OR bytes_used <> actual_bytes OR actual_entries > 1024 OR actual_bytes > 16777216 OR
            (phase = 1 AND actual_entries <> 1024) OR (phase = 2 AND (actual_bytes < 16600000 OR actual_entries >= 280)) THEN
            RAISE EXCEPTION 'accounted cache limits or totals differ';
        END IF;
        IF (SELECT status FROM catalog.cache_hit('bounds', 'reader-1', 'tenant', 'queue', epoch, 1)) <> 'miss' OR
           (SELECT status FROM catalog.cache_hit('bounds', actor, 'tenant', 'queue', epoch, 1)) <> 'hit' THEN
            RAISE EXCEPTION 'oldest eviction did not preserve the newest entry';
        END IF;
    END LOOP;
    IF (SELECT status FROM catalog.cache_publish('bounds', actor, 'tenant', 'queue', 1, epoch, 1, repeat('z',65536))) <> 'bypass' OR
       (SELECT length(body) FROM catalog.cache_hit('bounds', actor, 'tenant', 'queue', epoch, 1)) <> 64000 THEN
        RAISE EXCEPTION 'oversized entry replaced existing value or was admitted';
    END IF;
    FOR i IN 1..60 LOOP
        sample := 1 + i * 1000000000::bigint;
        IF catalog.cache_heartbeat(epoch, sample, 2000000000) <> 'renewed' THEN
            RAISE EXCEPTION 'test epoch unexpectedly fenced';
        END IF;
        IF i = 59 AND (SELECT status FROM catalog.cache_hit('bounds', actor, 'tenant', 'queue', epoch, sample)) <> 'hit' THEN
            RAISE EXCEPTION 'entry was not readable just before the hard TTL';
        END IF;
    END LOOP;
    IF (SELECT status FROM catalog.cache_hit('bounds', actor, 'tenant', 'queue', epoch, sample)) <> 'miss' THEN
        RAISE EXCEPTION 'entry remained readable at the hard TTL';
    END IF;
END $$;
ROLLBACK;
