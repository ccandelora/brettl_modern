-- Run in psql from the repository root. First review script/review_unconfirmed_users.sql.
-- Set reviewed_ids to a comma-separated list of individually verified bot IDs.
-- Run once with apply off, inspect the output, then rerun with apply on.
\set ON_ERROR_STOP on
\pset pager off
\if :{?apply}
\else
  \set apply off
\endif

BEGIN;
SET LOCAL lock_timeout = '3s';
-- Several legacy and polymorphic references have no FK. Keep the reviewed
-- relationships stable for this short transaction, including the counter repair.
LOCK TABLE users, reservations, guests, public_pins, bunks, bunk_preferred_members,
           bunk_assignments, reservation_weeks, action_text_rich_texts,
           active_storage_attachments IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE targets (id integer PRIMARY KEY) ON COMMIT DROP;
INSERT INTO targets
SELECT unnest(string_to_array(:'reviewed_ids', ',')::integer[]);

-- Abort the entire batch if an ID disappeared, was confirmed, has sign-in
-- history, or has links suggesting a real member or someone else's booking.
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM targets) OR EXISTS (
    SELECT FROM targets t LEFT JOIN users u USING (id)
    WHERE u.id IS NULL OR u.confirmed_at IS NOT NULL OR u.role = 2
       OR u.sign_in_count <> 0 OR u.last_sign_in_at IS NOT NULL OR u.current_sign_in_at IS NOT NULL
       OR EXISTS (SELECT FROM bunks b WHERE t.id IN (b.owner_id, b.preferred_user_id))
       OR EXISTS (SELECT FROM bunk_preferred_members m WHERE m.user_id = t.id)
       OR EXISTS (SELECT FROM reservations r WHERE t.id IN (r.other_member_id, r.guest_user_id))
       OR EXISTS (SELECT FROM reservations r WHERE r.user_id = t.id AND
           (r.other_member_id IS NOT NULL OR r.guest_user_id IS NOT NULL OR r.reservation_type = 'other_member'))
  ) THEN
    RAISE EXCEPTION 'Missing, ineligible, or member-linked account. Review the IDs and rerun.';
  END IF;
END $$;

CREATE TEMP TABLE doomed_reservations ON COMMIT DROP AS
SELECT r.id, r.guest_id, r.reservation_week_id FROM reservations r JOIN targets t ON r.user_id = t.id;

CREATE TEMP TABLE doomed_guests ON COMMIT DROP AS
SELECT DISTINCT g.id FROM guests g JOIN doomed_reservations d ON d.guest_id = g.id
WHERE NOT EXISTS (SELECT FROM reservations r WHERE r.guest_id = g.id
                  AND NOT EXISTS (SELECT FROM doomed_reservations x WHERE x.id = r.id));

CREATE TEMP TABLE doomed_records ON COMMIT DROP AS
SELECT 'User' AS kind, id FROM targets
UNION ALL SELECT 'Guest', id FROM doomed_guests
UNION ALL SELECT 'Reservation', id FROM doomed_reservations
UNION ALL SELECT 'PublicPin', p.id FROM public_pins p JOIN targets t ON t.id = p.user_id
UNION ALL SELECT 'BunkAssignment', a.id FROM bunk_assignments a
WHERE (a.assignable_type = 'Guest' AND a.assignable_id IN (SELECT id FROM doomed_guests))
   OR (a.assignable_type = 'Reservation' AND a.assignable_id IN (SELECT id FROM doomed_reservations))
   OR (a.assignable_type = 'User' AND a.assignable_id IN (SELECT id FROM targets));

DO $$
BEGIN
  IF EXISTS (SELECT FROM doomed_records d JOIN active_storage_attachments a
             ON (a.record_type, a.record_id) = (d.kind, d.id))
     OR EXISTS (SELECT FROM doomed_records d JOIN action_text_rich_texts a
                ON (a.record_type, a.record_id) = (d.kind, d.id)) THEN
    RAISE EXCEPTION 'Attached files or rich text found. Review these records separately.';
  END IF;
END $$;

SELECT u.id, u.email FROM users u JOIN targets USING (id) ORDER BY u.id;
SELECT kind, count(*) AS rows_to_delete FROM doomed_records GROUP BY kind ORDER BY kind;

DELETE FROM bunk_assignments WHERE id IN (SELECT id FROM doomed_records WHERE kind = 'BunkAssignment');
DELETE FROM reservations WHERE id IN (SELECT id FROM doomed_reservations);
DELETE FROM guests WHERE id IN (SELECT id FROM doomed_guests);
DELETE FROM public_pins WHERE user_id IN (SELECT id FROM targets);
DELETE FROM users WHERE id IN (SELECT id FROM targets);

UPDATE reservation_weeks w
SET reservations_count = (SELECT count(*) FROM reservations r WHERE r.reservation_week_id = w.id)
WHERE w.id IN (SELECT reservation_week_id FROM doomed_reservations);

\if :apply
  COMMIT;
\else
  ROLLBACK;
\endif
