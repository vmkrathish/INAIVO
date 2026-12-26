-- Rolls back V7: dispatches are completed by the office again. Dispatches already finished stay finished.
drop trigger if exists trg_dispatch_auto_finish on route_dispatch_invoices;
drop function if exists dispatch_auto_finish();
