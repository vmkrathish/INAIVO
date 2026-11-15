-- Rollback of proposed 0009. Dropping the table forgets which Google accounts were linked (people simply link again on their next Google sign-in).
-- Password sign-in is unaffected.
drop table if exists user_identities;
