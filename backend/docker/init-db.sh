#!/bin/sh
# Runs once, on first start. Two roles: the owner runs migrations; the app role is what the API connects as
# and is subject to row-level security (no superuser, no BYPASSRLS).
set -e
psql -v ON_ERROR_STOP=1 --username postgres <<SQL
create role inaivo_owner login password '${INAIVO_OWNER_PASSWORD}' createdb;
create role inaivo_app login password '${INAIVO_APP_PASSWORD}' nosuperuser nobypassrls;
create database inaivo owner inaivo_owner;
grant inaivo_app to inaivo_owner with admin option, inherit false, set false;   -- same as Supabase's postgres role; lets the rollback-only RLS test run
create database inaivo_test owner inaivo_owner;
SQL
for db in inaivo inaivo_test; do
  psql -v ON_ERROR_STOP=1 --username postgres --dbname "$db" <<SQL
alter schema public owner to inaivo_owner;
grant usage on schema public to inaivo_app;
SQL
done
