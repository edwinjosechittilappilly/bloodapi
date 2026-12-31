-- Run after both migrations in a disposable database as postgres.
\set ON_ERROR_STOP on
BEGIN;
SELECT catalog.set_grant('issuer','subject','tenant','queue','write');
SELECT * FROM catalog.change_queue('issuer','subject','tenant','queue','first');
DO $$ BEGIN
    IF (SELECT status FROM catalog.cache_hit('issuer','subject','tenant','queue','epoch-1',1)) <> 'bypass' THEN RAISE EXCEPTION 'cache initially enabled'; END IF;
    IF catalog.cache_configure('epoch-1',1,2000000000) <> 'configured' THEN RAISE EXCEPTION 'configure'; END IF;
    IF catalog.lock_fill('issuer','subject','tenant','queue',1) <> 'eligible' THEN RAISE EXCEPTION 'fill lock'; END IF;
    IF (SELECT status FROM catalog.cache_publish('issuer','subject','tenant','queue',1,'epoch-1',2,'{"label":"first"}')) <> 'published' THEN RAISE EXCEPTION 'publish'; END IF;
    IF (SELECT status FROM catalog.cache_hit('issuer','subject','tenant','queue','epoch-1',3)) <> 'hit' THEN RAISE EXCEPTION 'hit'; END IF;
    IF (SELECT status FROM catalog.cache_hit('issuer','other','tenant','queue','epoch-1',3)) <> 'denied' THEN RAISE EXCEPTION 'authorization'; END IF;
 END $$;
SELECT * FROM catalog.change_queue('issuer','subject','tenant','queue','second');
DO $$ BEGIN
    IF (SELECT status FROM catalog.cache_hit('issuer','subject','tenant','queue','epoch-1',3)) <> 'miss' THEN RAISE EXCEPTION 'stale hit'; END IF;
    IF catalog.lock_fill('issuer','subject','tenant','queue',1) <> 'conflict' THEN RAISE EXCEPTION 'stale fill'; END IF;
    PERFORM catalog.set_grant('issuer','subject','tenant','queue',NULL);
    IF (SELECT status FROM catalog.cache_hit('issuer','subject','tenant','queue','epoch-1',3)) <> 'denied' THEN RAISE EXCEPTION 'revocation'; END IF;
    IF catalog.cache_heartbeat('epoch-1',2000000001,2000000000) <> 'rejected' THEN RAISE EXCEPTION 'lapsed heartbeat revived'; END IF;
    IF catalog.cache_heartbeat('epoch-1',4,1000) <> 'rejected' THEN RAISE EXCEPTION 'heartbeat revived'; END IF;
    IF catalog.cache_configure(NULL,NULL,NULL) <> 'configured' OR catalog.cache_configure('epoch-1',4,1000) <> 'rejected' THEN RAISE EXCEPTION 'epoch reused'; END IF;
END $$;
ROLLBACK;
