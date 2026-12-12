-- Rollback of 0056_delivery_collection: drops the function and the notification guard trigger. Deliveries, payments, collections and notifications that it created through the existing functions stay (they are ordinary
-- delivery attempts, PENDING/CONFIRMED payments and notifications; none of them is rewritten or deleted). Idempotent.
drop function if exists delivery_complete_with_collection(uuid, text, numeric, text, text);
drop trigger if exists t_delivery_one_notice on notifications;
drop function if exists delivery_one_notice_guard();
