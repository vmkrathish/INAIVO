-- Independent read-back of the SRS Agency catalogue import. The expected figures below were parsed straight from the supplied tables (not from the
-- import code). Read-only. Every check must report ok = true.
-- Check 5 counts products that are neither DEMO nor one of the 43: it is true on production; a scratch database with its own sample products reports false.
with expected(name, qty, case_mrp, piece_mrp, dist) as (values
('Bisleri 250ml',24,144,6,120),
('Bisleri 500ml',24,240,10,192),
('Bisleri 1L',12,240,20,192),
('Bisleri 2L',9,270,30,225),
('Bisleri 5L',1,80,80,65),
('Bisleri 10L',1,130,130,105),
('Bisleri Club Soda 300ml',24,240,10,200),
('Bisleri Club Soda 600ml',24,432,18,360),
('Bisleri Limonata 160ml',24,240,10,200),
('Tilo Black (Cola) 200ml',30,360,12,270),
('Tilo Orange 200ml',30,360,12,270),
('Tilo Lemon 200ml',30,360,12,270),
('Tilo Mango 200ml',30,360,12,270),
('Tilo Lime (Citrus Lemon) 200ml',30,360,12,270),
('Coca-Cola Original 250ml',24,480,20,400),
('Coca-Cola Original 740ml',24,1080,45,900),
('Coca-Cola Original 1.25L',12,840,70,700),
('Coca-Cola Original 2.25L',9,900,100,810),
('Thums Up 250ml',24,480,20,400),
('Thums Up 740ml',24,1080,45,900),
('Thums Up 1.25L',12,840,70,700),
('Thums Up 2.25L',9,900,100,810),
('Sprite 250ml',24,480,20,400),
('Sprite 740ml',24,1080,45,900),
('Sprite 1.25L',12,840,70,700),
('Sprite 2.25L',9,900,100,810),
('Fanta Orange 250ml',24,480,20,400),
('Fanta Orange 740ml',24,1080,45,900),
('Fanta Orange 1.25L',12,840,70,700),
('Fanta Orange 2.25L',9,900,100,810),
('Limca 250ml',24,480,20,400),
('Limca 740ml',24,1080,45,900),
('Limca 1.25L',12,840,70,700),
('Maaza Mango 250ml',24,600,25,504),
('Maaza Mango 600ml',24,1008,42,840),
('Maaza Mango 1.2L',12,900,75,750),
('Maaza Mango 1.5L',12,1080,90,900),
('Minute Maid Pulpy Orange 250ml',24,600,25,504),
('Minute Maid Pulpy Orange 1L',12,1080,90,900),
('Coca-Cola Zero Sugar 300ml',24,960,40,816),
('Diet Coke 300ml',24,1200,50,1020),
('Kinley Club Soda 750ml',24,480,20,408),
('Charged by Thums Up 250ml',24,480,20,408)
), joined as (
  select e.name, e.qty, e.case_mrp, e.piece_mrp as piece_mrp_exp, e.dist, p.id pid, p.product_code, p.status::text pstatus, p.manufacturer_id, p.hsn_code, p.barcode, p.tax_rate, b.name brand,
         (select piece_quantity from product_packaging_options o where o.product_id = p.id and o.unit_code = 'CASE' and o.active) case_q,
         (select piece_quantity from product_packaging_options o where o.product_id = p.id and o.unit_code = 'PIECE' and o.active) piece_q,
         (select count(*) from product_packaging_options o where o.product_id = p.id) pack_rows,
         (select count(*) from product_prices x where x.product_id = p.id) price_rows,
         pr.piece_mrp as piece_mrp, pr.pieces_per_case, pr.distributor_case_price, pr.full_case_price, pr.piece_price, pr.approval_status::text astatus
  from expected e
  left join products p on p.name = e.name and p.product_code not like 'DEMO-%'
  left join brands b on b.id = p.brand_id
  left join product_prices pr on pr.product_id = p.id
)
select '1 all 43 products found, PENDING, CASE + PIECE packaging, one PENDING price row' as check,
       count(*) filter (where pid is not null and pstatus = 'PENDING' and case_q = qty and piece_q = 1 and pack_rows = 2 and price_rows = 1 and astatus = 'PENDING') = 43 as ok from joined
union all select '2 pieces per case, piece MRP, distributor price exact; case MRP = pieces x piece MRP',
       count(*) filter (where pieces_per_case = qty and piece_mrp = piece_mrp_exp and distributor_case_price = dist and piece_mrp * pieces_per_case = case_mrp) = 43 from joined
union all select '3 retailer price and reference rate NULL on all 43 (distributor price never copied)', count(*) filter (where full_case_price is null and piece_price is null) = 43 from joined
union all select '4 manufacturer, HSN, barcode empty; tax 0 on all 43', count(*) filter (where manufacturer_id is null and hsn_code is null and barcode is null and tax_rate = 0) = 43 from joined
union all select '5 no products other than the 43 and the DEMO set', (select count(*) from products where product_code not like 'DEMO-%') = 43
union all select '6 product codes unique', (select count(distinct product_code) = count(*) from products)
union all select '7 no duplicate brands or categories by name', (select count(*) = count(distinct lower(name)) from brands) and (select count(*) = count(distinct lower(name)) from categories where parent_id is null)
union all select '8 the five DEMO products are INACTIVE', (select count(*) filter (where status = 'INACTIVE') = 5 and count(*) = 5 from products where product_code like 'DEMO-%')
union all select '9 brands used: 11', (select count(distinct brand) = 11 from joined);

-- Counts by brand (expected: Bisleri 9, Tilo 5, Coca-Cola 5, Thums Up 5, Sprite 4, Fanta 4, Limca 3, Maaza 4, Minute Maid 2, Kinley 1, Diet Coke 1 = 43):
-- select b.name, count(*) from products p join brands b on b.id = p.brand_id where p.product_code not like 'DEMO-%' group by 1 order by 1;
