-- 0040_gst_inclusive_pricing (PROPOSED: not applied to production; waits for the owner's approval).
-- Prices on an INAIVO invoice already INCLUDE GST ("Prices Inclusive of GST"). Until now invoice_write_lines ADDED tax on top of the line amount, which would charge a customer more than
-- the listed price as soon as a GST rule existed. This patches invoice_write_lines in place (the same technique 0029 uses) so that, per line:
--     gross  = line amount - the line's share of the invoice discount          (the inclusive price the customer pays)
--     GST    = gross x rate / (100 + rate)                                      (backed out of the price)
--     CGST   = half of it, SGST = the rest, so CGST + SGST equals the GST exactly (intra-state: customer state = agency state)
--     IGST   = the whole GST                                                    (inter-state)
--     taxable value = gross - GST
-- The invoice total is then simply subtotal - discount (rounded to the rupee); tax is never added a second time. Prices, rates, discounts, stock and payments are untouched.
-- No GST rule is created or changed here (hsn_tax_codes stays as configured), tax invoicing stays on, and HSN validation (invoice_blockers) is not touched.
-- Only DRAFT invoices are re-written; an issued invoice keeps its frozen items (the guard triggers still refuse edits) and is NOT recalculated.
-- The version row's arithmetic check used to say grand = subtotal - discount + GST + round-off (GST on top). With GST inside the price it is grand = subtotal - discount + round-off.
-- Every invoice version in production has zero GST today (no GST rule exists), so the new check holds for every existing row; it is validated when added.
alter table invoice_versions drop constraint if exists invoice_versions_check;
alter table invoice_versions add constraint invoice_versions_check
  check (grand_total = subtotal - discount_total - wallet_adjustment + round_off and cgst_total + sgst_total + igst_total <= subtotal - discount_total);

do $mig$
declare d text; old_tax text; new_tax text; old_pre text; new_pre text;
begin
  d := pg_get_functiondef('invoice_write_lines(uuid, jsonb)'::regprocedure);
  if position('pre := sub - disc; grand' in d) > 0 then return; end if;                          -- already patched
  old_tax := 'if intra then cg := round(taxable * r.cgst_rate / 100, 2); sg := round(taxable * r.sgst_rate / 100, 2); else ig := round(taxable * r.igst_rate / 100, 2); end if;';
  new_tax := 'if intra then  -- gst-inclusive: back the GST out of the price; CGST + SGST add up to the GST exactly
          sg := round(taxable * (r.cgst_rate + r.sgst_rate) / (100 + r.cgst_rate + r.sgst_rate), 2);
          cg := coalesce(round(sg * r.cgst_rate / nullif(r.cgst_rate + r.sgst_rate, 0), 2), 0); sg := sg - cg;
        else ig := round(taxable * r.igst_rate / (100 + r.igst_rate), 2); end if;';
  old_pre := 'pre := sub - disc + tc + ts + ti; grand := round(pre, 0);';
  new_pre := 'pre := sub - disc; grand := round(pre, 0);';
  if position(old_tax in d) = 0 or position(old_pre in d) = 0 then raise exception 'invoice_write_lines has an unexpected shape; 0040 not applied'; end if;
  d := replace(replace(d, old_tax, new_tax), old_pre, new_pre);
  execute d;
end $mig$;
