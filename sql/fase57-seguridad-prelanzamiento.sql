-- Fase 57 (29-dic-2026): seguridad antes de lanzar y Ley 1581 de 2012.
-- Correr DESPUÉS de fase56 y de publicar las pantallas nuevas.
-- Las reglas "restrictive" solo quitan acceso; nunca dan permisos nuevos.
begin;

do $x$ begin
  if to_regprocedure('public.es_del_equipo()') is null or to_regclass('public.telefonos_clientes') is null then
    raise exception 'Primero corre fase54 y fase56';
  end if;
end $x$;

-- 1. Permiso real de la persona: perfil activo, módulo y submódulo -----------
create or replace function public.puede(m int, subs text[] default null) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles p where p.id = auth.uid() and p.activo and (p.es_super_admin or exists (
    select 1 from permisos_modulo x where x.perfil_id = p.id and x.modulo = m and (x.nivel = 'completo' or (x.nivel = 'parcial'
      and (subs is null or exists (select 1 from unnest(subs) s where to_jsonb(x.submodulos_parciales) ? s)))))));
$$;
-- Quién corrige o elimina datos personales: administrador o Módulo 2 completo.
create or replace function public.administra_datos() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles p where p.id = auth.uid() and p.activo and (p.es_super_admin or exists (
    select 1 from permisos_modulo x where x.perfil_id = p.id and x.modulo = 2 and x.nivel = 'completo')));
$$;
create or replace function public.es_admin_activo() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles where id = auth.uid() and activo and es_super_admin);
$$;
create or replace function public.ve_sede(s text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles where id = auth.uid() and activo and (s is null or s = 'Ambas' or sede = 'Ambas' or sede = s));
$$;
revoke all on function public.puede(int, text[]), public.administra_datos(), public.es_admin_activo(), public.ve_sede(text) from public, anon;
grant execute on function public.puede(int, text[]), public.administra_datos(), public.es_admin_activo(), public.ve_sede(text) to authenticated;

-- 2. Quién lee cada tabla con datos sensibles --------------------------------
do $x$
declare r record;
begin
  for r in select * from (values
    ('ventas', '(select puede(1, array[''1.3'', ''1.10''])) or (select puede(2)) or (select puede(3))'),
    ('cartera', '(select puede(2, array[''2.4''])) or (select puede(3, array[''3.2'']))'),
    ('cartera_informe', '(select puede(1, ''{}''::text[])) or (select puede(2, array[''2.4''])) or (select puede(3, array[''3.2'']))'),
    ('productores_palma', '(select puede(1, array[''1.8''])) or (select puede(2, array[''2.7'', ''2.9'']))'),
    ('documentacion_palma', '(select puede(2, array[''2.7'']))'),
    ('caracterizacion_palma', '(select puede(2, array[''2.7'']))'),
    ('clientes_sap', '(select puede(2))'),
    ('portal_clientes', '(select es_admin_activo())'),
    ('pedidos_portal', '(select es_admin_activo())'),
    ('clientes_agrotienda', '(select puede(2, array[''2.6'', ''2.10''])) or ((select puede(1, array[''1.1'', ''1.10''])) and ve_sede(sede))')
  ) as v(tabla, regla) loop
    if to_regclass('public.' || r.tabla) is null then continue; end if;
    execute format('alter table public.%I enable row level security', r.tabla);
    execute format('drop policy if exists "lee quien debe" on public.%I', r.tabla);
    execute format('create policy "lee quien debe" on public.%I as restrictive for select to authenticated using (%s)', r.tabla, r.regla);
  end loop;
  -- Estas dos vistas solo entregan totales por producto, sin clientes. Bodega
  -- las necesita para los mínimos aunque ya no lea las ventas una por una; se
  -- dejan abiertas únicamente al equipo activo.
  for r in select unnest(array['vista_stock_sugerido', 'resumen_ventas']) as v loop
    if to_regclass('public.' || r.v) is null then continue; end if;
    if pg_get_viewdef(('public.' || r.v)::regclass) not like '%es_del_equipo%' then
      execute format('create or replace view public.%I as select * from (%s) q where (select public.es_del_equipo())', r.v, rtrim(trim(pg_get_viewdef(('public.' || r.v)::regclass)), ';'));
    end if;
    execute format('alter view public.%I set (security_invoker = off)', r.v);
    execute format('revoke all on public.%I from anon', r.v);
  end loop;
end $x$;

drop policy if exists "registra clientes quien debe" on public.clientes_agrotienda;
create policy "registra clientes quien debe" on public.clientes_agrotienda as restrictive for insert to authenticated with check ((select puede(1, array['1.1'])) or (select administra_datos()));
drop policy if exists "corrige clientes quien debe" on public.clientes_agrotienda;
create policy "corrige clientes quien debe" on public.clientes_agrotienda as restrictive for update to authenticated using ((select administra_datos())) with check ((select administra_datos()));
drop policy if exists "borra clientes quien debe" on public.clientes_agrotienda;
create policy "borra clientes quien debe" on public.clientes_agrotienda as restrictive for delete to authenticated using ((select administra_datos()));
drop policy if exists "borra tareas quien debe" on public.tareas;
create policy "borra tareas quien debe" on public.tareas as restrictive for delete to authenticated using ((select administra_datos()));

-- Nadie se cambia su propio cargo, sede o permisos.
do $x$
declare t text; a text;
begin
  foreach t in array array['perfiles', 'permisos_modulo'] loop
    foreach a in array array['insert', 'update', 'delete'] loop
      execute format('drop policy if exists "solo administrador %s" on public.%I', a, t);
      execute format('create policy "solo administrador %s" on public.%I as restrictive for %s to authenticated %s', a, t, a,
        case a when 'insert' then 'with check ((select es_admin_activo()))' when 'delete' then 'using ((select es_admin_activo()))'
          else 'using ((select es_admin_activo())) with check ((select es_admin_activo()))' end);
    end loop;
  end loop;
end $x$;

-- 3. Bitácora: quién cambió qué y cuándo, sin guardar los datos --------------
create table if not exists public.registro_seguridad (
  id bigint generated always as identity primary key,
  en timestamptz not null default now(),
  quien text not null,
  accion text not null,
  tabla text not null,
  registro text,
  detalle text
);
alter table public.registro_seguridad enable row level security;
revoke all on public.registro_seguridad from anon, authenticated;
grant select on public.registro_seguridad to authenticated;
drop policy if exists "lee el administrador" on public.registro_seguridad;
create policy "lee el administrador" on public.registro_seguridad for select to authenticated using ((select es_admin_activo()));

create or replace function public.anotar_cambio() returns trigger
language plpgsql security definer set search_path = public as $$
declare v jsonb := case when tg_op = 'INSERT' then to_jsonb(new) else to_jsonb(old) end; v_campos text;
begin
  if tg_op = 'UPDATE' then
    select string_agg(n.key, ', ' order by n.key) into v_campos from jsonb_each(to_jsonb(new)) n where n.value is distinct from (to_jsonb(old) -> n.key);
    if v_campos is null then return null; end if;
  end if;
  insert into registro_seguridad (quien, accion, tabla, registro, detalle)
  values (coalesce((select nombre from perfiles where id = auth.uid()), 'Servidor'), lower(tg_op), tg_table_name, coalesce(v ->> 'id', v ->> 'perfil_id'), v_campos);
  return null;
end;
$$;
drop trigger if exists anotar_cambio on public.perfiles;
create trigger anotar_cambio after insert or update or delete on public.perfiles for each row execute function public.anotar_cambio();
drop trigger if exists anotar_cambio on public.permisos_modulo;
create trigger anotar_cambio after insert or update or delete on public.permisos_modulo for each row execute function public.anotar_cambio();
drop trigger if exists anotar_cambio on public.clientes_agrotienda;
create trigger anotar_cambio after update or delete on public.clientes_agrotienda for each row execute function public.anotar_cambio();

create or replace function public.anotar_exportacion(p_que text, p_filas int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_del_equipo() then raise exception 'No tienes permiso'; end if;
  insert into registro_seguridad (quien, accion, tabla, detalle) select nombre, 'exportar', left(p_que, 60), greatest(p_filas, 0) || ' filas' from perfiles where id = auth.uid();
end;
$$;

-- 4. Autorización de datos personales (Ley 1581): prueba de cada una ---------
alter table public.clientes_agrotienda add column if not exists version_politica text;
create table if not exists public.autorizaciones_datos (
  id bigint generated always as identity primary key,
  cliente_id text not null,
  evento text not null check (evento in ('autoriza', 'cambia', 'retira_publicidad', 'retira_todo', 'elimina')),
  general boolean, sensibles boolean, publicidad boolean,
  version_politica text,
  canal text not null default 'mostrador',
  registrado_por text not null,
  motivo text,
  creado_en timestamptz not null default now()
);
create index if not exists autorizaciones_datos_cliente_idx on public.autorizaciones_datos (cliente_id, creado_en desc);
alter table public.autorizaciones_datos enable row level security;
revoke all on public.autorizaciones_datos from anon, authenticated;
grant select on public.autorizaciones_datos to authenticated;
drop policy if exists "consulta autorizaciones" on public.autorizaciones_datos;
create policy "consulta autorizaciones" on public.autorizaciones_datos for select to authenticated using ((select administra_datos()));

-- Revisión en el servidor: datos válidos, autorización obligatoria y freno.
create or replace function public.revisar_cliente() returns trigger
language plpgsql security definer set search_path = public as $$
declare p record; alta boolean := tg_op = 'INSERT';
begin
  if auth.uid() is null then return new; end if;
  new.nombre := trim(new.nombre); new.telefono := trim(new.telefono); new.cedula := nullif(regexp_replace(coalesce(new.cedula, ''), '[^0-9]', '', 'g'), '');
  if (alta or new.nombre is distinct from old.nombre) and coalesce(length(new.nombre), 0) not between 3 and 150 then raise exception 'Escribe el nombre completo (3 a 150 letras)'; end if;
  if (alta or new.telefono is distinct from old.telefono) and coalesce(new.telefono, '') !~ '^\+?[0-9 ().-]{7,20}$' then raise exception 'Revisa el teléfono'; end if;
  if (alta or new.cedula is distinct from old.cedula) and new.cedula is not null and length(new.cedula) not between 5 and 12 then raise exception 'Revisa la cédula'; end if;
  if new.area_hectareas is not null and new.area_hectareas not between 0 and 100000 then raise exception 'Revisa el área en hectáreas'; end if;
  if coalesce(new.whatsapp, 'no') not in ('si', 'no') then raise exception 'Respuesta de WhatsApp no válida'; end if;
  if alta then
    if new.acepta_datos is not true then raise exception 'Sin la autorización de datos personales no se puede guardar el registro'; end if;
    select nombre, sede into p from perfiles where id = auth.uid();
    new.colaboradora := p.nombre; new.sede := coalesce(p.sede, new.sede); new.creado_en := now();
    if (select count(*) from clientes_agrotienda where colaboradora = p.nombre and creado_en > now() - interval '1 hour') >= 60 then raise exception 'Son demasiados registros en una hora. Espera un momento.'; end if;
  end if;
  return new;
end;
$$;
drop trigger if exists revisar_cliente on public.clientes_agrotienda;
create trigger revisar_cliente before insert or update on public.clientes_agrotienda for each row execute function public.revisar_cliente();

create or replace function public.guardar_autorizacion() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and (new.acepta_datos, new.datos_sensibles, new.whatsapp) is not distinct from (old.acepta_datos, old.datos_sensibles, old.whatsapp) then return null; end if;
  if coalesce(current_setting('app.retiro', true), '') = 'si' then return null; end if;
  insert into autorizaciones_datos (cliente_id, evento, general, sensibles, publicidad, version_politica, registrado_por)
  values (new.id::text, case tg_op when 'INSERT' then 'autoriza' else 'cambia' end, new.acepta_datos, new.datos_sensibles, new.whatsapp = 'si', new.version_politica,
    coalesce((select nombre from perfiles where id = auth.uid()), 'Servidor'));
  return null;
end;
$$;
drop trigger if exists guardar_autorizacion on public.clientes_agrotienda;
create trigger guardar_autorizacion after insert or update on public.clientes_agrotienda for each row execute function public.guardar_autorizacion();

-- El cliente retira la publicidad o pide eliminar sus datos. Las facturas de
-- SAP se conservan: hay obligación contable y no dependen de esta autorización.
create or replace function public.atender_titular(p_id text, p_accion text, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare c record; v_clave text; v_quien text;
begin
  if not administra_datos() then raise exception 'No tienes permiso para esto'; end if;
  if p_accion not in ('retira_publicidad', 'elimina') then raise exception 'Acción no válida'; end if;
  if coalesce(length(trim(p_motivo)), 0) not between 4 and 500 then raise exception 'Escribe cómo y cuándo lo pidió el cliente'; end if;
  select * into c from clientes_agrotienda where id::text = p_id;
  if not found then raise exception 'No se encontró el cliente'; end if;
  select nombre into v_quien from perfiles where id = auth.uid();
  v_clave := coalesce(clave_cliente(c.cedula), 'R' || c.id::text);
  perform set_config('app.retiro', 'si', true);
  if p_accion = 'retira_publicidad' then
    update clientes_agrotienda set whatsapp = 'no' where id = c.id;
    update seguimiento_gestiones set autoriza_whatsapp = false where clave = v_clave and autoriza_whatsapp;
  else
    delete from seguimiento_gestiones where clave = v_clave;
    delete from telefonos_clientes where clave = v_clave;
    delete from clientes_agrotienda where id = c.id;
  end if;
  insert into autorizaciones_datos (cliente_id, evento, general, sensibles, publicidad, version_politica, registrado_por, motivo)
  values (p_id, p_accion, p_accion <> 'elimina' and c.acepta_datos, p_accion <> 'elimina' and c.datos_sensibles, false, c.version_politica, v_quien, trim(p_motivo));
  perform set_config('app.retiro', '', true);
end;
$$;
revoke all on function public.anotar_exportacion(text, int), public.atender_titular(text, text, text) from public, anon;
grant execute on function public.anotar_exportacion(text, int), public.atender_titular(text, text, text) to authenticated;

-- 5. Tope de largo en los textos que escribe el equipo -----------------------
do $x$
declare r record;
begin
  for r in select c.table_name t, c.column_name k from information_schema.columns c join information_schema.tables b using (table_schema, table_name)
    where c.table_schema = 'public' and b.table_type = 'BASE TABLE' and c.data_type in ('text', 'character varying') and c.is_generated = 'NEVER'
      and c.table_name in ('clientes_agrotienda', 'tareas', 'negociaciones', 'negociaciones_seguimientos', 'reportes_compra', 'cotizacion_reporte', 'solicitudes_pedido',
        'descuadres_inventario', 'cuadre_caja', 'registro_fertilizacion_palma', 'inventario_descartados', 'sap_prefijos_excluidos') loop
    execute format('alter table public.%I drop constraint if exists %I', r.t, left('largo_' || r.k, 60));
    execute format('alter table public.%I add constraint %I check (char_length(%I) <= 3000) not valid', r.t, left('largo_' || r.k, 60), r.k);
  end loop;
end $x$;

-- 6. Autorizar compras: hasta hoy la regla vivía solo en la pantalla ---------
create or replace function public.solo_admin_autoriza() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and new.estado in ('autorizado', 'rechazado') and (tg_op = 'INSERT' or new.estado is distinct from old.estado
      or new.cantidad_autorizada is distinct from old.cantidad_autorizada) and not es_admin_activo() then
    raise exception 'Solo el administrador puede autorizar o rechazar compras';
  end if;
  return new;
end;
$$;
drop trigger if exists solo_admin_autoriza on public.reportes_compra;
create trigger solo_admin_autoriza before insert or update on public.reportes_compra for each row execute function public.solo_admin_autoriza();

-- 7. Cotizaciones: el archivo ya no es público; se abre con enlace temporal --
update storage.buckets set public = false where id = 'cotizaciones-proveedor';

commit;
