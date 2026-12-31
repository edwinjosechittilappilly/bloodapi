-- Run with psql -X -v ON_ERROR_STOP=1 as postgres against a scratch database
-- after 001-authority.sql. All synthetic data is rolled back at the end.
BEGIN;
SET LOCAL ROLE catalog_supervisor;
SELECT catalog.set_grant('issuer-a', 'writer', 'tenant-a', 'queue-a', 'write');
SELECT catalog.set_grant('issuer-a', 'reader', 'tenant-a', 'queue-a', 'read');
SELECT catalog.set_grant('issuer-a', 'reader', 'tenant-b', 'queue-b', 'read');
DO $$
BEGIN
    BEGIN
        INSERT INTO catalog.queue_generations VALUES ('tenant-a', 'queue-a', 999);
        RAISE EXCEPTION 'supervisor unexpectedly has raw DML';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END $$;
RESET ROLE;
SET LOCAL ROLE catalog_app;
DO $$
DECLARE n bigint; v bigint; s text;
BEGIN
    SELECT count(*) INTO n FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF n <> 0 THEN RAISE EXCEPTION 'absent queue was visible'; END IF;
    SELECT version INTO v FROM catalog.change_queue('issuer-a', 'writer', 'tenant-a', 'queue-a', 'first');
    IF v IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'initial version: %', v; END IF;
    SELECT version, label INTO v, s FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF v IS DISTINCT FROM 1 OR s IS DISTINCT FROM 'first' THEN RAISE EXCEPTION 'initial read failed'; END IF;
    SELECT count(*) INTO n FROM catalog.read_queues('issuer-a', 'reader', 'tenant-a');
    IF n <> 1 THEN RAISE EXCEPTION 'authorized list failed'; END IF;
    SELECT count(*) INTO n FROM catalog.read_queue('issuer-b', 'reader', 'tenant-a', 'queue-a');
    IF n <> 0 THEN RAISE EXCEPTION 'issuer isolation failed'; END IF;
    SELECT count(*) INTO n FROM catalog.read_queue('issuer-a', 'other', 'tenant-a', 'queue-a');
    IF n <> 0 THEN RAISE EXCEPTION 'subject isolation failed'; END IF;
    SELECT count(*) INTO n FROM catalog.read_queue('issuer-a', 'reader', 'tenant-b', 'queue-a');
    IF n <> 0 THEN RAISE EXCEPTION 'tenant isolation failed'; END IF;
    SELECT count(*) INTO n FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'other');
    IF n <> 0 THEN RAISE EXCEPTION 'queue isolation failed'; END IF;
    SELECT count(*) INTO n FROM catalog.change_queue('issuer-a', 'reader', 'tenant-a', 'queue-a', 'denied');
    IF n <> 0 THEN RAISE EXCEPTION 'read grant permitted write'; END IF;
    SELECT version, label INTO v, s FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF v IS DISTINCT FROM 1 OR s IS DISTINCT FROM 'first' THEN RAISE EXCEPTION 'denied write changed payload'; END IF;
    SELECT version INTO v FROM catalog.change_queue('issuer-a', 'writer', 'tenant-a', 'queue-a', 'second');
    IF v IS DISTINCT FROM 2 THEN RAISE EXCEPTION 'update version: %', v; END IF;
    SELECT version, label INTO v, s FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF v IS DISTINCT FROM 2 OR s IS DISTINCT FROM 'second' THEN RAISE EXCEPTION 'updated read failed'; END IF;
    SELECT version INTO v FROM catalog.change_queue('issuer-a', 'writer', 'tenant-a', 'queue-a', NULL);
    IF v IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'delete version: %', v; END IF;
    SELECT count(*) INTO n FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF n <> 0 THEN RAISE EXCEPTION 'tombstone exposed payload'; END IF;
    SELECT version INTO v FROM catalog.change_queue('issuer-a', 'writer', 'tenant-a', 'queue-a', 'recreated');
    IF v IS DISTINCT FROM 4 THEN RAISE EXCEPTION 'generation reset on recreation: %', v; END IF;
    SELECT version, label INTO v, s FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF v IS DISTINCT FROM 4 OR s IS DISTINCT FROM 'recreated' THEN RAISE EXCEPTION 'recreated read failed'; END IF;
    BEGIN
        PERFORM catalog.change_queue('issuer-a', 'writer', 'tenant-a', 'queue-a', repeat('é', 513));
        RAISE EXCEPTION 'oversized UTF8 label accepted';
    EXCEPTION WHEN string_data_right_truncation THEN NULL;
    END;
    SELECT version, label INTO v, s FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF v IS DISTINCT FROM 4 OR s IS DISTINCT FROM 'recreated' THEN RAISE EXCEPTION 'rejected label mutated queue'; END IF;
    BEGIN
        UPDATE catalog.queue_generations SET version = 1;
        RAISE EXCEPTION 'app unexpectedly has raw DML';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM catalog.set_grant('issuer-a', 'reader', 'tenant-a', 'queue-a', 'write');
        RAISE EXCEPTION 'app unexpectedly can change grants';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END $$;
RESET ROLE;
SET LOCAL ROLE catalog_supervisor;
SELECT catalog.set_grant('issuer-a', 'reader', 'tenant-a', 'queue-a', NULL);
RESET ROLE;
SET LOCAL ROLE catalog_app;
DO $$
DECLARE n bigint;
BEGIN
    SELECT count(*) INTO n FROM catalog.lookup_access('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF n <> 0 THEN RAISE EXCEPTION 'revoked grant still visible'; END IF;
    SELECT count(*) INTO n FROM catalog.read_queue('issuer-a', 'reader', 'tenant-a', 'queue-a');
    IF n <> 0 THEN RAISE EXCEPTION 'revoked queue still visible'; END IF;
    SELECT count(*) INTO n FROM catalog.read_queues('issuer-a', 'reader', 'tenant-a');
    IF n <> 0 THEN RAISE EXCEPTION 'revoked queue still listed'; END IF;
END $$;
ROLLBACK;
