-- Fase 55 (28-dic-2026): seguimiento comercial a clientes.
-- Reúne en una lista: quien dejó de comprar, quien compró una o dos veces y no
-- volvió, y quien se registró. Cada contacto queda guardado, y si el cliente
-- vuelve a comprar el sistema lo muestra solo.
begin;

create table if not exists public.seguimiento_gestiones (
  id bigint generated always as identity primary key,
  clave text not null,
  cliente text not null,
  sede text,
  resultado text not null check (resultado in ('no_contesta', 'contactado', 'interesado', 'cotizacion', 'otro_proveedor', 'no_interesa')),
  nota text,
  telefono text,
  proxima date,
  por text not null,
  perfil_id uuid not null,
  creado_en timestamptz not null default now()
);
create index if not exists seguimiento_gestiones_clave_idx on public.seguimiento_gestiones (clave, creado_en desc);
-- Nadie toca la tabla directamente: todo pasa por las funciones de abajo.
alter table public.seguimiento_gestiones enable row level security;
revoke all on public.seguimiento_gestiones from anon, authenticated;

-- C71936263, 71.936.263 y C71936263_1 son la misma persona. A los NIT de
-- empresa se les quita el dígito de verificación.
create or replace function public.clave_cliente(p text) returns text
language sql immutable set search_path = public as $$
  select case when d ~ '^[89][0-9]{9}$' then left(d, 9) else nullif(d, '') end
  from (select regexp_replace(split_part(coalesce(p, ''), '_', 1), '[^0-9]', '', 'g') as d) x;
$$;

-- Qué puede ver quien pregunta: null = nada, 'Ambas' = todo, o su sede.
create or replace function public.alcance_seguimiento() returns text
language sql stable security definer set search_path = public as $$
  select case
    when es_super_admin or tiene_permiso(2::smallint, 'parcial') then 'Ambas'
    when tiene_permiso(1::smallint, 'completo') then coalesce(sede, 'Ambas') end
  from perfiles where id = auth.uid() and activo;
$$;

create or replace function public.lista_seguimiento()
returns table (clave text, cliente text, sede text, motivo text, estado text, telefono text, acepta_whatsapp boolean,
  compras int, ultima date, dias int, cada_dias int, total_anio numeric, productos text,
  registrado_en timestamptz, municipio text, vereda text, cultivo text, atendio text,
  g_resultado text, g_nota text, g_por text, g_en timestamptz, proxima date, recuperado numeric)
language sql stable security definer set search_path = public as $$
  with alcance as (select alcance_seguimiento() as a),
  hoy as (select (now() at time zone 'America/Bogota')::date as d),
  -- Se cuenta hasta el último día cargado: si la carga va atrasada, no se
  -- acusa a nadie de haber dejado de comprar.
  corte as (select max(fecha)::date as d from ventas),
  v as (
    select coalesce(clave_cliente(cliente_nit), upper(trim(cliente))) as clave, trim(cliente) as cliente, fecha::date as fecha, valor, producto, ventas.sede
    from ventas, corte
    where fecha > corte.d - 365 and cliente is not null and cliente not ilike 'consumidor final%'),
  dia as (select v.clave, v.fecha, sum(v.valor) as valor from v group by 1, 2 having sum(v.valor) > 0),
  c as (
    select dia.clave, count(*)::int as compras, min(fecha) as primera, max(fecha) as ultima, sum(valor) as total
    from dia group by 1),
  nom as (select distinct on (v.clave) v.clave, v.cliente, v.sede from v order by v.clave, v.fecha desc),
  prod as (
    select x.clave, string_agg(x.producto, ', ' order by x.t desc) as productos from (
      select v.clave, v.producto, sum(v.valor) as t, row_number() over (partition by v.clave order by sum(v.valor) desc) as n
      from v where v.producto is not null group by 1, 2) x
    where x.n <= 3 and x.t > 0 group by 1),
  r0 as (
    -- Sin cédula se intenta por el nombre completo; si no, queda aparte.
    select coalesce(clave_cliente(r.cedula), (select n.clave from nom n where upper(n.cliente) = upper(trim(r.nombre)) limit 1), 'R' || r.id::text) as clave, r.*
    from clientes_agrotienda r),
  r as (select distinct on (r0.clave) r0.* from r0 order by r0.clave, r0.creado_en desc),
  g as (select distinct on (s.clave) s.* from seguimiento_gestiones s order by s.clave, s.creado_en desc, s.id desc),
  gt as (select distinct on (s.clave) s.clave, s.telefono from seguimiento_gestiones s where s.telefono is not null order by s.clave, s.creado_en desc),
  g1 as (select s.clave, min((s.creado_en at time zone 'America/Bogota')::date) as desde from seguimiento_gestiones s where s.creado_en > now() - interval '60 days' group by 1),
  rec as (select g1.clave, sum(dia.valor) as valor from g1 join dia on dia.clave = g1.clave and dia.fecha > g1.desde group by 1),
  t as (
    select coalesce(c.clave, r.clave) as clave,
      coalesce(nom.cliente, trim(r.nombre)) as cliente, coalesce(nom.sede, r.sede) as sede,
      coalesce(gt.telefono, r.telefono) as telefono, coalesce(r.whatsapp = 'si', false) as acepta,
      c.compras, c.ultima, corte.d - c.ultima as dias,
      case when c.compras > 1 then round((c.ultima - c.primera)::numeric / (c.compras - 1))::int end as cada,
      c.total, prod.productos, r.creado_en, r.municipio, r.vereda, r.cultivo, r.colaboradora,
      g.resultado, g.nota, g.por, g.creado_en as g_en, g.proxima, rec.valor as recuperado,
      -- Una compra posterior al contacto cierra ese contacto.
      g.id is not null and (c.ultima is null or c.ultima <= (g.creado_en at time zone 'America/Bogota')::date) as g_vigente
    from c full join r on r.clave = c.clave cross join corte
      left join nom on nom.clave = c.clave left join prod on prod.clave = c.clave
      left join g on g.clave = coalesce(c.clave, r.clave) left join gt on gt.clave = coalesce(c.clave, r.clave)
      left join rec on rec.clave = coalesce(c.clave, r.clave)),
  m as (
    select t.*, case
      when t.compras is null then 'registrado'
      when t.compras >= 3 and t.dias > greatest(30, 2 * t.cada) then 'dejo'
      when t.compras <= 2 and t.dias between 15 and 180 then 'pocas'
      else 'al_dia' end as motivo
    from t)
  select m.clave, m.cliente, m.sede, m.motivo,
    case when m.motivo = 'al_dia' then 'al_dia'
         when not m.g_vigente then 'pendiente'
         when m.resultado = 'no_interesa' then 'cerrado'
         when m.proxima > hoy.d then 'en_seguimiento'
         else 'pendiente' end,
    m.telefono, m.acepta, m.compras, m.ultima, m.dias, m.cada, round(m.total), m.productos,
    m.creado_en, m.municipio, m.vereda, m.cultivo, m.colaboradora,
    m.resultado, m.nota, m.por, m.g_en, case when m.g_vigente then m.proxima end, round(m.recuperado)
  from m cross join hoy cross join alcance
  where alcance.a is not null and (alcance.a = 'Ambas' or m.sede = alcance.a or m.sede is null)
    and (m.motivo <> 'al_dia' or m.creado_en is not null or m.recuperado > 0)
  order by m.total desc nulls last, m.creado_en desc;
$$;

create or replace function public.seguimiento_pendientes() returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from lista_seguimiento() where estado = 'pendiente';
$$;

create or replace function public.historial_gestiones(p_clave text)
returns table (resultado text, nota text, proxima date, por text, creado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select s.resultado, s.nota, s.proxima, s.por, s.creado_en from seguimiento_gestiones s
  where s.clave = p_clave and exists (select 1 from lista_seguimiento() l where l.clave = p_clave)
  order by s.creado_en desc limit 20;
$$;

create or replace function public.registrar_gestion(p_clave text, p_resultado text, p_nota text default null, p_proxima date default null, p_telefono text default null) returns void
language plpgsql security definer set search_path = public as $$
declare c record; v_hoy date := (now() at time zone 'America/Bogota')::date; v_tel text := nullif(regexp_replace(coalesce(p_telefono, ''), '[^0-9+]', '', 'g'), '');
begin
  if alcance_seguimiento() is null then raise exception 'No tienes permiso para registrar seguimientos'; end if;
  select l.cliente, l.sede into c from lista_seguimiento() l where l.clave = p_clave;
  if not found then raise exception 'Ese cliente no está en tu lista'; end if;
  if p_resultado not in ('no_contesta', 'contactado', 'interesado', 'cotizacion', 'otro_proveedor', 'no_interesa') then raise exception 'Elige el resultado del contacto'; end if;
  if p_resultado in ('otro_proveedor', 'no_interesa') and coalesce(trim(p_nota), '') = '' then raise exception 'Escribe en la nota qué dijo el cliente'; end if;
  if p_resultado <> 'no_interesa' and (p_proxima is null or p_proxima <= v_hoy or p_proxima > v_hoy + 365) then raise exception 'Elige una próxima fecha a partir de mañana'; end if;
  if v_tel is not null and v_tel !~ '^\+?[0-9]{7,15}$' then raise exception 'Revisa el teléfono'; end if;
  insert into seguimiento_gestiones (clave, cliente, sede, resultado, nota, telefono, proxima, por, perfil_id)
  select p_clave, c.cliente, c.sede, p_resultado, nullif(left(trim(p_nota), 1000), ''), v_tel, case when p_resultado <> 'no_interesa' then p_proxima end, nombre, id
  from perfiles where id = auth.uid();
end;
$$;

revoke all on function public.alcance_seguimiento(), public.lista_seguimiento(), public.seguimiento_pendientes(), public.historial_gestiones(text), public.registrar_gestion(text, text, text, date, text) from public, anon;
grant execute on function public.alcance_seguimiento(), public.lista_seguimiento(), public.seguimiento_pendientes(), public.historial_gestiones(text), public.registrar_gestion(text, text, text, date, text) to authenticated;
commit;
