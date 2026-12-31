-- Run once as postgres in an isolated synthetic-data database. Configure pg_hba.conf
-- and network/socket access separately; these login roles have no password here.
-- The application is trusted to pass identity verified by its terminal auth edge.
BEGIN;
DO $$
BEGIN
    IF pg_catalog.current_setting('server_encoding') <> 'UTF8' THEN
        RAISE EXCEPTION 'catalog authority requires UTF8 server encoding';
    END IF;
END
$$;
CREATE ROLE catalog_owner NOLOGIN NOINHERIT;
CREATE ROLE catalog_app LOGIN NOINHERIT;
CREATE ROLE catalog_supervisor LOGIN NOINHERIT;
CREATE SCHEMA catalog AUTHORIZATION catalog_owner;
REVOKE ALL ON SCHEMA catalog FROM PUBLIC;
GRANT USAGE ON SCHEMA catalog TO catalog_app, catalog_supervisor;
GRANT EXECUTE ON FUNCTION pg_catalog.pg_control_system() TO catalog_owner;
SET LOCAL ROLE catalog_owner;
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

CREATE TABLE catalog.queue_generations (
    tenant text NOT NULL CHECK (tenant COLLATE "C" ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
    queue text NOT NULL CHECK (queue COLLATE "C" ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
    version bigint NOT NULL CHECK (version > 0),
    PRIMARY KEY (tenant, queue)
);
CREATE TABLE catalog.queue_labels (
    tenant text NOT NULL,
    queue text NOT NULL,
    label text NOT NULL CHECK (octet_length(label) <= 1024),
    PRIMARY KEY (tenant, queue),
    FOREIGN KEY (tenant, queue) REFERENCES catalog.queue_generations (tenant, queue)
);
CREATE TABLE catalog.grants (
    issuer text NOT NULL CHECK (issuer <> ''),
    subject text NOT NULL CHECK (subject <> ''),
    tenant text NOT NULL CHECK (tenant COLLATE "C" ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
    queue text NOT NULL CHECK (queue COLLATE "C" ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
    role text NOT NULL CHECK (role IN ('read', 'write')),
    PRIMARY KEY (issuer, subject, tenant, queue)
);

CREATE FUNCTION catalog.authority_identity() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT system_identifier::text || '/' || EXTRACT(EPOCH FROM pg_postmaster_start_time())::text
    FROM pg_control_system()
$$;

CREATE FUNCTION catalog.lookup_access(p_issuer text, p_subject text, p_tenant text, p_queue text)
RETURNS TABLE (role text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT g.role FROM catalog.grants AS g
    WHERE g.issuer = p_issuer AND g.subject = p_subject
      AND g.tenant = p_tenant AND g.queue = p_queue
$$;

CREATE FUNCTION catalog.read_queue(p_issuer text, p_subject text, p_tenant text, p_queue text)
RETURNS TABLE (version bigint, label text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT v.version, l.label
    FROM catalog.grants AS g
    JOIN catalog.queue_generations AS v ON v.tenant = g.tenant AND v.queue = g.queue
    JOIN catalog.queue_labels AS l ON l.tenant = v.tenant AND l.queue = v.queue
    WHERE g.issuer = p_issuer AND g.subject = p_subject
      AND g.tenant = p_tenant AND g.queue = p_queue
$$;

CREATE FUNCTION catalog.read_queues(p_issuer text, p_subject text, p_tenant text)
RETURNS TABLE (queue text, version bigint, label text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT v.queue, v.version, l.label
    FROM catalog.grants AS g
    JOIN catalog.queue_generations AS v ON v.tenant = g.tenant AND v.queue = g.queue
    JOIN catalog.queue_labels AS l ON l.tenant = v.tenant AND l.queue = v.queue
    WHERE g.issuer = p_issuer AND g.subject = p_subject AND g.tenant = p_tenant
    ORDER BY v.queue COLLATE "C"
$$;

-- A row lock on the exact write grant serializes a change with its revocation.
-- The generation update then serializes all changes to the named queue and
-- conflicts with the cache fill's generation FOR SHARE lock. Overflow fails.
CREATE FUNCTION catalog.change_queue(p_issuer text, p_subject text, p_tenant text, p_queue text, p_label text)
RETURNS TABLE (version bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE next_version bigint;
BEGIN
    PERFORM 1 FROM catalog.grants AS g
    WHERE g.issuer = p_issuer AND g.subject = p_subject
      AND g.tenant = p_tenant AND g.queue = p_queue AND g.role = 'write'
    FOR SHARE;
    IF NOT FOUND THEN RETURN; END IF;
    IF p_label IS NOT NULL AND octet_length(p_label) > 1024 THEN
        RAISE EXCEPTION 'queue label exceeds 1024 UTF-8 bytes' USING ERRCODE = '22001';
    END IF;
    INSERT INTO catalog.queue_generations AS v (tenant, queue, version)
    VALUES (p_tenant, p_queue, 1)
    ON CONFLICT (tenant, queue) DO UPDATE SET version = v.version + 1
    RETURNING v.version INTO next_version;
    IF p_label IS NULL THEN
        DELETE FROM catalog.queue_labels AS l WHERE l.tenant = p_tenant AND l.queue = p_queue;
    ELSE
        INSERT INTO catalog.queue_labels AS l (tenant, queue, label)
        VALUES (p_tenant, p_queue, p_label)
        ON CONFLICT (tenant, queue) DO UPDATE SET label = EXCLUDED.label;
    END IF;
    RETURN QUERY SELECT next_version;
END
$$;

-- Offline supervisor only. NULL revokes; this routine cannot mutate data or
-- generations. Locking an existing grant conflicts with an in-flight change.
CREATE FUNCTION catalog.set_grant(p_issuer text, p_subject text, p_tenant text, p_queue text, p_role text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF p_role IS NULL THEN
        DELETE FROM catalog.grants AS g WHERE g.issuer = p_issuer AND g.subject = p_subject
          AND g.tenant = p_tenant AND g.queue = p_queue;
    ELSE
        INSERT INTO catalog.grants AS g (issuer, subject, tenant, queue, role)
        VALUES (p_issuer, p_subject, p_tenant, p_queue, p_role)
        ON CONFLICT (issuer, subject, tenant, queue) DO UPDATE SET role = EXCLUDED.role;
    END IF;
END
$$;

GRANT EXECUTE ON FUNCTION catalog.authority_identity(), catalog.lookup_access(text,text,text,text),
    catalog.read_queue(text,text,text,text), catalog.read_queues(text,text,text),
    catalog.change_queue(text,text,text,text,text) TO catalog_app;
GRANT EXECUTE ON FUNCTION catalog.set_grant(text,text,text,text,text) TO catalog_supervisor;
COMMIT;
