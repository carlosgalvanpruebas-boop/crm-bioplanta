-- Fase 56 (29-dic-2026): teléfonos de clientes desde SAP para Seguimiento, y
-- autorización de WhatsApp anotada durante la llamada.
begin;

create table if not exists public.telefonos_clientes (
  clave text primary key,
  telefono text not null,
  actualizado_en timestamptz not null default now()
);
alter table public.telefonos_clientes enable row level security;
revoke all on public.telefonos_clientes from anon, authenticated;
alter table public.seguimiento_gestiones add column if not exists autoriza_whatsapp boolean;

-- La lista ahora usa, en orden: teléfono anotado, registro y SAP.
do $x$
declare s text := pg_get_functiondef('public.lista_seguimiento()'::regprocedure); n text;
begin
  if position('telefonos_clientes' in s) > 0 then return; end if;
  n := replace(s, '  g1 as (', '  aw as (select distinct on (s.clave) s.clave, s.autoriza_whatsapp as si from seguimiento_gestiones s where s.autoriza_whatsapp is not null order by s.clave, s.creado_en desc),
  g1 as (');
  n := replace(n, 'coalesce(gt.telefono, r.telefono) as telefono, coalesce(r.whatsapp = ''si'', false)', 'coalesce(gt.telefono, r.telefono, ts.telefono) as telefono, coalesce(aw.si, r.whatsapp = ''si'', false)');
  n := replace(n, 'left join rec on rec.clave = coalesce(c.clave, r.clave)', 'left join rec on rec.clave = coalesce(c.clave, r.clave)
      left join telefonos_clientes ts on ts.clave = coalesce(c.clave, r.clave) left join aw on aw.clave = coalesce(c.clave, r.clave)');
  if position('aw.si' in n) = 0 or position('ts.telefono' in n) = 0 or position('telefonos_clientes ts' in n) = 0 or position('aw as (' in n) = 0 then raise exception 'La función cambió; revisar'; end if;
  execute n;
end $x$;

-- Solo guarda el celular de quien ya compró a su nombre: no copia al CRM el
-- resto de los terceros de SAP.
create or replace function public.cargar_telefonos(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare v_leidos int; v_guardados int;
begin
  if not coalesce((select activo and (es_super_admin or tiene_permiso(2::smallint, 'completo')) from perfiles where id = auth.uid()), false) then raise exception 'No tienes permiso para cargar teléfonos'; end if;
  if jsonb_typeof(p) <> 'array' or jsonb_array_length(p) not between 1 and 20000 then raise exception 'El archivo no trae teléfonos'; end if;
  create temp table _t on commit drop as
    select distinct on (clave) clave, tel from (
      select clave_cliente(x ->> 'c') as clave, x ->> 't' as tel, n from jsonb_array_elements(p) with ordinality as e(x, n)) z
    where clave is not null and tel ~ '^3[0-9]{9}$' order by clave, n;
  select count(*) into v_leidos from _t;
  insert into telefonos_clientes (clave, telefono)
  select t.clave, t.tel from _t t where t.clave in (select clave_cliente(cliente_nit) from ventas where cliente not ilike 'consumidor final%')
  on conflict (clave) do update set telefono = excluded.telefono, actualizado_en = now();
  get diagnostics v_guardados = row_count;
  drop table _t;
  return json_build_object('leidos', v_leidos, 'guardados', v_guardados);
end;
$$;

drop function if exists public.registrar_gestion(text, text, text, date, text);
create or replace function public.registrar_gestion(p_clave text, p_resultado text, p_nota text default null, p_proxima date default null, p_telefono text default null, p_autoriza boolean default null) returns void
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
  insert into seguimiento_gestiones (clave, cliente, sede, resultado, nota, telefono, proxima, por, perfil_id, autoriza_whatsapp)
  select p_clave, c.cliente, c.sede, p_resultado, nullif(left(trim(p_nota), 1000), ''), v_tel, case when p_resultado <> 'no_interesa' then p_proxima end, nombre, id,
    case when p_resultado = 'no_interesa' then false when p_resultado <> 'no_contesta' then p_autoriza end
  from perfiles where id = auth.uid();
end;
$$;

revoke all on function public.cargar_telefonos(jsonb), public.registrar_gestion(text, text, text, date, text, boolean) from public, anon;
grant execute on function public.cargar_telefonos(jsonb), public.registrar_gestion(text, text, text, date, text, boolean) to authenticated;
commit;
