-- Read-only. Compare these accounts with the club roster before selecting IDs.
SELECT count(*) OVER () AS total_unconfirmed, u.id, u.email, u.name, u.created_at,
       u.confirmation_sent_at, u.role, u.sign_in_count, u.current_sign_in_at,
       u.last_sign_in_at, u.membership_type,
       (SELECT count(*) FROM reservations r WHERE r.user_id = u.id) AS owned_reservations,
       (SELECT count(*) FROM reservations r WHERE u.id IN (r.other_member_id, r.guest_user_id)) AS member_references,
       (SELECT count(*) FROM public_pins p WHERE p.user_id = u.id) AS pins,
       (SELECT count(*) FROM bunks b WHERE u.id IN (b.owner_id, b.preferred_user_id)) AS bunks,
       (SELECT count(*) FROM bunk_preferred_members m WHERE m.user_id = u.id) AS bunk_preferences
FROM users u
WHERE u.confirmed_at IS NULL
ORDER BY u.created_at, u.id;
