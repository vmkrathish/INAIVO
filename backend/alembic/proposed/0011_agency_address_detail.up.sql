-- Proposed 0011: village / locality and district on the agency profile. Both optional (nothing is invented); existing rows keep NULL.
alter table agency_profile add column locality varchar(150);
alter table agency_profile add column district varchar(100);
