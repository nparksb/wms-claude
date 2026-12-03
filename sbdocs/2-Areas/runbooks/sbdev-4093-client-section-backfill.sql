-- =====================================================================
-- SBDEV-4093 — assign a Section to SKU-bearing clients with section_id IS NULL
-- Target: PRODUCTION WMS v2 tenant DBs, one at a time:
--   wh02_shipitez_v2 → wh01_shipitez_v2 → wh01_om1_v2 (WineCo) → wh01_hydra_v2
--
-- Run INTERACTIVELY so you can review before COMMIT:
--   psql "<prd conn for ONE tenant DB>" -v section_id=<SECTION_ID>
--   => \i sbdev-4093-client-section-backfill.sql
--   ... review the output, then type COMMIT;  (or ROLLBACK;)
--
-- The script never commits on its own. If you exit psql without COMMIT, nothing changes.
-- =====================================================================
\set ON_ERROR_STOP on

\if :{?section_id}
\else
  \echo 'ERROR: pass -v section_id=<id>. Run PART A (read-only) below first to choose it.'
  \quit
\endif

-- ---------------------------------------------------------------------
-- 0. Confirm you are on the DB you think you are on
-- ---------------------------------------------------------------------
SELECT current_database() AS db, inet_server_addr() AS host, now() AS at;

-- ---------------------------------------------------------------------
-- PART A (read-only) — sections and affected clients
-- ---------------------------------------------------------------------
-- A1. Sections in this warehouse, with how many clients already use each
SELECT s.id, s.name, s.number, s.sectionpickingtype, s.client_id,
       (SELECT count(*) FROM client c WHERE c.section_id = s.id) AS clients_using
FROM section s
ORDER BY clients_using DESC, s.name;

-- A2. Clients that will be changed (section_id NULL, has at least one SKU, not System-Client id 0)
SELECT c.id, c.cl_nr, c.name,
       (SELECT count(*) FROM itemdata i WHERE i.client_id = c.id) AS skus
FROM client c
WHERE c.section_id IS NULL
  AND c.id <> 0                              -- System-Client: internal record, not a customer
  AND EXISTS (SELECT 1 FROM itemdata i WHERE i.client_id = c.id)
ORDER BY skus DESC, c.id;

-- ---------------------------------------------------------------------
-- PART B — apply (inside a transaction, NOT committed)
-- ---------------------------------------------------------------------
BEGIN;

-- B1. Guard: the chosen section must exist in THIS DB
SELECT count(*) = 1 AS section_ok FROM section WHERE id = :section_id \gset
\if :section_ok
  SELECT id, name, number FROM section WHERE id = :section_id;
\else
  \echo 'ERROR: section_id' :section_id 'does not exist in this DB — rolling back'
  ROLLBACK;
  \quit
\endif

-- B2. Update. The returned ids ARE the rollback list — copy them onto the ticket.
UPDATE client c
SET section_id = :section_id,
    version    = coalesce(c.version, 0) + 1,   -- stale admin-screen copies get an optimistic-lock conflict
    modified   = now()
WHERE c.section_id IS NULL
  AND c.id <> 0                              -- System-Client: internal record, not a customer
  AND EXISTS (SELECT 1 FROM itemdata i WHERE i.client_id = c.id)
RETURNING c.id, c.cl_nr, c.name;

-- B3. Read-back: must be 0
SELECT count(*) AS remaining_skubearing_without_section
FROM client c
WHERE c.section_id IS NULL
  AND c.id <> 0                              -- System-Client: internal record, not a customer
  AND EXISTS (SELECT 1 FROM itemdata i WHERE i.client_id = c.id);

-- B4. Informational: SKU-less clients deliberately left NULL
SELECT count(*) AS skuless_left_null
FROM client c
WHERE c.section_id IS NULL
  AND c.id <> 0                              -- System-Client: internal record, not a customer
  AND NOT EXISTS (SELECT 1 FROM itemdata i WHERE i.client_id = c.id);

\echo '>>> Review B2 row count (should match A2) and B3 = 0.'
\echo '>>> Then type COMMIT;  — or ROLLBACK; to discard.'

-- =====================================================================
-- ROLLBACK after commit (only if needed) — paste the B2 id list:
--   BEGIN;
--   UPDATE client
--   SET section_id = NULL, version = coalesce(version,0) + 1, modified = now()
--   WHERE id IN (<ids from B2>) AND section_id = <SECTION_ID>;
--   COMMIT;
-- =====================================================================
