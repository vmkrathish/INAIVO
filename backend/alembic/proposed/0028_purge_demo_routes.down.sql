-- Recreates the three demo route identities (ids, codes, names) as they were. Deleted history/assignment rows are not restored (the demo data is meant to stay gone).
insert into routes (id, route_code, route_name) values
  ('a726863b-e37a-4a6d-acc6-be2f3b47043c','R001','[DEMO] Route A'),
  ('ad9ad020-db48-477a-bdf3-da364182eddf','R002','[DEMO] Route B'),
  ('e1a97721-f768-4626-b159-920ab121005d','R003','[DEMO] Route C')
on conflict do nothing;
