-- Rollback of 0040. FAILS (by design) if an invoice with GST has been saved under the inclusive rule, because the old check cannot describe it: cancel/discard those drafts first.
alter table invoice_versions drop constraint if exists invoice_versions_check;
alter table invoice_versions add constraint invoice_versions_check check (grand_total = subtotal - discount_total + cgst_total + sgst_total + igst_total - wallet_adjustment + round_off);

-- Rollback of 0040: invoice_write_lines goes back to ADDING tax on top of the price (the 0029 behaviour). Drafts already written keep their rows until next saved.
do $mig$
declare d text; new_tax text; old_tax text; new_pre text; old_pre text;
begin
  d := pg_get_functiondef('invoice_write_lines(uuid, jsonb)'::regprocedure);
  if position('pre := sub - disc; grand' in d) = 0 then return; end if;
  new_tax := 'if intra then  -- gst-inclusive: back the GST out of the price; CGST + SGST add up to the GST exactly
          sg := round(taxable * (r.cgst_rate + r.sgst_rate) / (100 + r.cgst_rate + r.sgst_rate), 2);
          cg := coalesce(round(sg * r.cgst_rate / nullif(r.cgst_rate + r.sgst_rate, 0), 2), 0); sg := sg - cg;
        else ig := round(taxable * r.igst_rate / (100 + r.igst_rate), 2); end if;';
  old_tax := 'if intra then cg := round(taxable * r.cgst_rate / 100, 2); sg := round(taxable * r.sgst_rate / 100, 2); else ig := round(taxable * r.igst_rate / 100, 2); end if;';
  new_pre := 'pre := sub - disc; grand := round(pre, 0);';
  old_pre := 'pre := sub - disc + tc + ts + ti; grand := round(pre, 0);';
  if position(new_tax in d) = 0 or position(new_pre in d) = 0 then raise exception 'invoice_write_lines has an unexpected shape; 0040 rollback not applied'; end if;
  execute replace(replace(d, new_tax, old_tax), new_pre, old_pre);
end $mig$;
