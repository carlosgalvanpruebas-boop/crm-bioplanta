-- Fase 50 (26-dic-2026): lista de precios pública.
-- Antes: costo x (1 + margen), y los 16 grupos reales tenían margen 0, así
-- que se publicaba el costo. Ahora: solo artículos con existencia y el último
-- precio facturado a "Consumidor final" en cada sede, con IVA incluido.
-- Sin precio (nulo) si en 180 días no hubo venta a consumidor final, si no se
-- conoce el IVA o si el precio quedó por debajo del costo.
begin;
create table if not exists public.iva_articulo (
  codigo_sap text primary key,
  iva_pct numeric not null check (iva_pct in (0, 5, 19)),
  actualizado_en timestamptz not null default now()
);
alter table public.iva_articulo enable row level security;
drop policy if exists "iva_articulo: lectura con sesion" on public.iva_articulo;
create policy "iva_articulo: lectura con sesion" on public.iva_articulo for select to authenticated using (true);
revoke all on public.iva_articulo from anon;
-- Tarifa de la última factura a consumidor final (Power BI de Diego, al 21-dic-2026).
insert into public.iva_articulo (codigo_sap, iva_pct)
select x, 19 from unnest(string_to_array('AGRO-012|AGRO-013|AGRO-017|AGRO-044|AGRO-046|AGRO-047|AGRO-048|AGRO-059|AGRO-070|AGRO-072|AGRO-073|AGRO-075|AGRO-078|AGRO-099|AGRO-105|AGRO-112|AGRO-120|AGRO-123|AGRO-124|AGRO-125|AGRO-128|AGRO-134|AGRO-135|AGRO-136|AGRO-138|AGRO-165|AGRO-166|AGRO-167|ALM 10|ALM 100|ALM 105|ALM 11|ALM 123|ALM 129|ALM 130|ALM 131|ALM 132|ALM 15|ALM 18|ALM 42|ALM 53|ALM 55|ALM 59|ALM 62|ALM 74|ALM 77|ALM 83|ALM 85|ALM 94|ALM 95|BGS-026|BGS-038|BGS-046|BGS-051|EPA-003|EPA-004|EPA-005|EPA-006|EPA-007|EPA-017|EPA-027|EPA-028|EPPA-027|HRA-003|HRA-021|HRA-029|HRA-031|HRA-032|HRA-045|HRA-048|HRA-049|HRA-051|HRA-052|HRA-053|HRA-055|HRA-056|HRA-057|HRA-058|HRA-060|HRA-061|HRA-062|HRA-067|HRA-075|HRA-076|HRA-077|HRA-078|HRA-079|HRA-081|HRA-082|HRA-084|HRA-094|HRA-095|HRA-096|HRA-098|HRA-099|HRA-100|HRA-101|HRA-104|HRA-105|HRA-111|HRA-112|HRA-113|HRA-114|HRA-121|HRA-125|HRA-127|MCT-003|MCT-006|MCT-016|MCT-020|MCT-028|MCT-030|MCT-032|PIEDRA LIMA CARBORUNDUM|RPA-004|RPA-009|RPA-018|RPA-024|RPA-041|RPA-059|RPA-060|RPA-070|RPA-071|RPA-072|RPA-073|RPA-075|RPA-076|RPA-077|RPA-078|RPA-079|RPA-080|RPA-096|RPA-100|RPA-102|RPA-104|RPA-115|STHIL-046|STIHL-028|STIHL-031|STIHL-032|STIHL-043|STIHL-044|STIHL-045|VET-002|VET-003|VET-004|VET-005|VET-006|VET-007|VET-039|VET-040|VET-041|VET-044|VET-049|VET-056', '|')) x
union all select x, 5 from unnest(string_to_array('ALM 113|ALM 115|ALM 117|ALM 41|ALM 51|ALM 61|ALM 64|ALM 67|ALM 76|ALM-146|CUCHILLO MALAYA M22B|HRA-006|HRA-017|HRA-022|HRA-023|HRA-035|HRA-037|HRA-043|HRA-044|HRA-059|HRA-063|HRA-064|HRA-065|HRA-106|MCT-019|MYF-002|MYF-005|MYF-016|MYF-017|MYF-028|PALIN|PALIN-05|PALIN4|RPA-007|RPA-036|VET-138', '|')) x
on conflict (codigo_sap) do update set iva_pct = excluded.iva_pct, actualizado_en = now();
insert into public.iva_articulo (codigo_sap, iva_pct)
select distinct codigo_sap, 0 from public.ventas
where cliente ilike 'consumidor final%' and fecha between '2026-01-01' and '2026-12-21' and codigo_sap is not null
on conflict (codigo_sap) do nothing;
create or replace view public.listado_precios_publico as
with ult as (
  select distinct on (codigo_sap, sede) codigo_sap, sede, valor / cantidad as neto
  from public.ventas
  where cliente ilike 'consumidor final%' and cantidad > 0 and valor > 0 and fecha >= current_date - 180
  order by codigo_sap, sede, fecha desc, factura desc
)
select i.codigo_sap, i.producto, i.categoria, i.cantidad as stock,
  case when u.neto >= coalesce(i.costo_unit, 0) then round(u.neto * (1 + t.iva_pct / 100.0), 0) end as precio,
  i.sede
from public.inventario i
left join ult u on u.codigo_sap = i.codigo_sap and u.sede = i.sede
left join public.iva_articulo t on t.codigo_sap = i.codigo_sap
where i.cantidad > 0 and i.sede in ('Chigorodó', 'Belén de Bajirá');
grant select on public.listado_precios_publico to anon, authenticated;
commit;
