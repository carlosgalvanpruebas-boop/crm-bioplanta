-- Fase 52 (26-dic-2026): revisión diaria de errores en los datos (Diego).
-- Los casos se detectan solos después de cada carga de inventario o ventas.
-- Un caso se cierra solo cuando la carga siguiente ya no trae el error.
begin;

create table if not exists public.casos_revision (
  id uuid primary key default gen_random_uuid(),
  clave text not null unique,
  tipo text not null,
  codigo_sap text,
  producto text,
  sede text,
  detalle text not null,
  impacto numeric not null default 0,
  estado text not null default 'pendiente' check (estado in ('pendiente', 'en_revision', 'corregido', 'no_es_error', 'resuelto')),
  sigue_igual boolean not null default false,
  nota text,
  marcado_por text,
  marcado_en timestamptz,
  creado_por text,
  primera_vez timestamptz not null default now(),
  datos_al timestamptz,
  resuelto_en timestamptz
);
create index if not exists casos_revision_estado_idx on public.casos_revision (estado);

create or replace function public.es_encargado_datos() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select es_super_admin or cargo ilike '%almac%n%' from public.perfiles where id = auth.uid() and activo), false);
$$;

alter table public.casos_revision enable row level security;
revoke all on public.casos_revision from anon, authenticated;
grant select on public.casos_revision to authenticated;
create policy "casos_revision: lectura" on public.casos_revision for select to authenticated
  using ((select public.es_encargado_datos()) or (select public.tiene_permiso(2::smallint, 'parcial')));

create or replace function public.detectar_casos()
returns table (clave text, tipo text, codigo_sap text, producto text, sede text, detalle text, impacto numeric, datos_al timestamptz)
language sql stable security definer set search_path = public as $$
  with inv as (
    select i.codigo_sap, i.producto, i.sede, i.cantidad, coalesce(i.costo_unit, 0) as costo, i.actualizado_en
    from inventario i where i.sede in ('Chigorodó', 'Belén de Bajirá')),
  carga_v as (select max(creado_en) as f from ventas),
  ult as (
    select distinct on (v.codigo_sap, v.sede) v.codigo_sap, v.sede, v.fecha, v.factura, v.valor / v.cantidad as neto
    from ventas v
    where v.cliente ilike 'consumidor final%' and v.cantidad > 0 and v.valor > 0 and v.fecha >= current_date - 180
    order by v.codigo_sap, v.sede, v.fecha desc, v.factura desc),
  casos as (
    select 'negativo' as tipo, a.codigo_sap, a.producto, a.sede,
      'Existencia ' || trim_scale(a.cantidad) || '. En ' || case a.sede when 'Chigorodó' then 'Belén de Bajirá' else 'Chigorodó' end
      || case when b.cantidad is null then ' no existe el artículo.' else ' hay ' || trim_scale(b.cantidad) || '.' end as detalle,
      round(abs(a.cantidad * a.costo)) as impacto, a.actualizado_en as datos_al
    from inv a left join inv b on b.codigo_sap = a.codigo_sap and b.sede <> a.sede
    where a.cantidad < 0
    union all
    select 'sin_costo', codigo_sap, producto, sede,
      'Hay ' || trim_scale(cantidad) || ' y el costo es $' || round(costo) || '.', 0, actualizado_en
    from inv where cantidad > 0 and costo <= 10
    union all
    select 'costo_sedes', a.codigo_sap, a.producto, 'Ambas',
      'Costo en Chigorodó $' || replace(to_char(round(a.costo), 'FM999,999,999'), ',', '.')
      || ' y en Belén de Bajirá $' || replace(to_char(round(b.costo), 'FM999,999,999'), ',', '.') || '.',
      round(abs(a.costo - b.costo) * greatest(a.cantidad, b.cantidad, 0)), least(a.actualizado_en, b.actualizado_en)
    from inv a join inv b on b.codigo_sap = a.codigo_sap
    where a.sede = 'Chigorodó' and b.sede = 'Belén de Bajirá' and a.costo > 10 and b.costo > 10
      and greatest(a.costo, b.costo) > 1.4 * least(a.costo, b.costo) and (a.cantidad > 0 or b.cantidad > 0)
      and a.codigo_sap <> 'AGRO-142'
    union all
    select 'bajo_costo', i.codigo_sap, i.producto, i.sede,
      'Factura ' || coalesce(u.factura, 's/n') || ' del ' || to_char(u.fecha, 'DD/MM/YYYY') || ': vendido sin IVA a $'
      || replace(to_char(round(u.neto), 'FM999,999,999'), ',', '.') || ' y cuesta $' || replace(to_char(round(i.costo), 'FM999,999,999'), ',', '.') || '.',
      round((i.costo - u.neto) * i.cantidad), greatest(i.actualizado_en, c.f)
    from inv i join ult u on u.codigo_sap = i.codigo_sap and u.sede = i.sede cross join carga_v c
    where i.cantidad > 0 and u.neto < i.costo * 0.98
    union all
    select 'costo_muy_bajo', i.codigo_sap, i.producto, i.sede,
      'Cuesta $' || replace(to_char(round(i.costo), 'FM999,999,999'), ',', '.') || ' y se vendió sin IVA a $'
      || replace(to_char(round(u.neto), 'FM999,999,999'), ',', '.') || ' (factura ' || coalesce(u.factura, 's/n') || ').',
      round((u.neto - i.costo) * i.cantidad), greatest(i.actualizado_en, c.f)
    from inv i join ult u on u.codigo_sap = i.codigo_sap and u.sede = i.sede cross join carga_v c
    where i.cantidad > 0 and i.costo > 10 and u.neto > i.costo * 3
    union all
    select 'venta_sin_inventario', v.codigo_sap, max(v.producto), v.sede,
      count(*) || case when count(*) = 1 then ' venta' else ' ventas' end || ' en 30 días, la última el ' || to_char(max(v.fecha), 'DD/MM/YYYY') || ', y no está en el inventario de la sede.',
      round(sum(v.valor)), (select f from carga_v)
    from ventas v
    where v.fecha >= current_date - 30 and v.cantidad > 0 and v.codigo_sap is not null and v.codigo_sap !~* '^SER'
      and not exists (select 1 from inv i where i.codigo_sap = v.codigo_sap and i.sede = v.sede)
    group by v.codigo_sap, v.sede)
  select c.tipo || '|' || c.codigo_sap || '|' || coalesce(c.sede, ''), c.tipo, c.codigo_sap, c.producto, c.sede, c.detalle, c.impacto, c.datos_al
  from casos c;
$$;

create or replace function public.actualizar_casos_revision() returns void
language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(520052);
  create temp table _casos on commit drop as select * from public.detectar_casos();

  insert into casos_revision as k (clave, tipo, codigo_sap, producto, sede, detalle, impacto, datos_al)
  select clave, tipo, codigo_sap, producto, sede, detalle, impacto, datos_al from _casos
  on conflict (clave) do update set
    producto = excluded.producto, detalle = excluded.detalle, impacto = excluded.impacto, datos_al = excluded.datos_al,
    -- Volvió a aparecer después de resuelto: es un caso nuevo.
    primera_vez = case when k.estado = 'resuelto' then now() else k.primera_vez end,
    resuelto_en = null,
    -- Marcado como corregido, pero los datos cargados DESPUÉS siguen igual.
    sigue_igual = case when k.estado = 'resuelto' then false
                       when k.estado = 'corregido' and excluded.datos_al > k.marcado_en then true else k.sigue_igual end,
    estado = case when k.estado = 'resuelto' then 'pendiente'
                  when k.estado = 'corregido' and excluded.datos_al > k.marcado_en then 'pendiente' else k.estado end;

  -- Ya no viene en los datos: se cierra solo. Los reportados a mano no.
  update casos_revision k set estado = 'resuelto', resuelto_en = now(), sigue_igual = false
  where k.tipo <> 'manual' and k.estado <> 'resuelto' and not exists (select 1 from _casos c where c.clave = k.clave);
  drop table _casos;
end;
$$;

create or replace function public.al_cargar_datos() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'ok' and new.modulo in ('inventario', 'ventas') then
    begin
      perform public.actualizar_casos_revision();
    exception when others then
      raise warning 'revision diaria: %', sqlerrm; -- nunca tumbar una carga
    end;
  end if;
  return new;
end;
$$;
create trigger casos_revision_tras_carga after insert on public.sync_log
  for each row execute function public.al_cargar_datos();

create or replace function public.marcar_caso(p_id uuid, p_estado text, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_tipo text;
begin
  if not public.es_encargado_datos() then raise exception 'No tienes permiso para cambiar casos'; end if;
  select tipo into v_tipo from casos_revision where id = p_id and estado <> 'resuelto';
  if v_tipo is null then raise exception 'El caso ya no está abierto'; end if;
  if p_estado not in ('pendiente', 'en_revision', 'corregido', 'no_es_error') then raise exception 'Estado no válido'; end if;
  if p_estado = 'no_es_error' and v_tipo = 'negativo' then raise exception 'Una existencia en negativo siempre se debe corregir'; end if;
  if p_estado = 'no_es_error' and coalesce(trim(p_nota), '') = '' then raise exception 'Escribe por qué no es un error'; end if;
  update casos_revision set
    -- Lo reportado a mano no viene en ninguna carga: lo cierra la persona.
    estado = case when v_tipo = 'manual' and p_estado in ('corregido', 'no_es_error') then 'resuelto' else p_estado end,
    resuelto_en = case when v_tipo = 'manual' and p_estado in ('corregido', 'no_es_error') then now() end,
    sigue_igual = case when p_estado in ('corregido', 'no_es_error') then false else sigue_igual end,
    nota = nullif(trim(p_nota), ''), marcado_en = now(),
    marcado_por = (select nombre from perfiles where id = auth.uid())
  where id = p_id;
end;
$$;

create or replace function public.reportar_caso(p_detalle text, p_sede text default null, p_codigo text default null, p_producto text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not (public.es_encargado_datos() or public.tiene_permiso(2::smallint, 'parcial')) then raise exception 'No tienes permiso para reportar casos'; end if;
  if coalesce(trim(p_detalle), '') = '' then raise exception 'Escribe qué está fallando'; end if;
  insert into casos_revision (clave, tipo, codigo_sap, producto, sede, detalle, creado_por)
  values ('manual|' || gen_random_uuid(), 'manual', nullif(trim(p_codigo), ''), nullif(trim(p_producto), ''), nullif(p_sede, ''), left(trim(p_detalle), 1000),
    (select nombre from perfiles where id = auth.uid()));
end;
$$;

revoke all on function public.detectar_casos(), public.actualizar_casos_revision(), public.al_cargar_datos() from public, anon, authenticated;
revoke all on function public.es_encargado_datos(), public.marcar_caso(uuid, text, text), public.reportar_caso(text, text, text, text) from public, anon;
grant execute on function public.es_encargado_datos(), public.marcar_caso(uuid, text, text), public.reportar_caso(text, text, text, text) to authenticated;

select public.actualizar_casos_revision();
commit;
