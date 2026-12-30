-- Fase 54 (28-dic-2026): solo el equipo entra, y el formulario público tiene freno.
-- El registro de Supabase estaba abierto: una cuenta creada por un extraño
-- pasaba las reglas "con sesión". Además de apagar el registro en el panel,
-- ahora toda tabla exige un perfil activo del equipo.
begin;

create or replace function public.es_del_equipo() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.perfiles where id = auth.uid() and activo);
$$;
revoke all on function public.es_del_equipo() from public, anon;
grant execute on function public.es_del_equipo() to authenticated;

-- Regla "restrictive": se suma a las que ya hay, nunca da permisos nuevos.
do $$
declare t record;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind in ('r', 'p') and c.relrowsecurity loop
    execute format('drop policy if exists "solo equipo activo" on public.%I', t.relname);
    execute format('create policy "solo equipo activo" on public.%I as restrictive for all to authenticated
      using ((select public.es_del_equipo())) with check ((select public.es_del_equipo()))', t.relname);
  end loop;
  -- Tablas sin reglas de acceso: nadie entra desde el navegador.
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity loop
    raise notice 'Sin RLS: %', t.relname;
  end loop;
  -- Las vistas pasaban por encima de las reglas de sus tablas.
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'v' and c.relname <> 'listado_precios_publico' loop
    execute format('alter view public.%I set (security_invoker = on)', t.relname);
  end loop;
end $$;

-- Formulario de proveedores: revisión y tope en el servidor.
create table if not exists public.envios_publicos (
  id bigint generated always as identity primary key,
  origen text not null,
  en timestamptz not null default now()
);
create index if not exists envios_publicos_en_idx on public.envios_publicos (en);
alter table public.envios_publicos enable row level security;
revoke all on public.envios_publicos from anon, authenticated;

create or replace function public.revisar_cotizacion() returns trigger
language plpgsql security definer set search_path = public as $$
declare h json; v_origen text;
begin
  new.proveedor_nombre := trim(new.proveedor_nombre);
  new.producto_servicio := trim(new.producto_servicio);
  if coalesce(length(new.proveedor_nombre), 0) not between 2 and 150 then raise exception 'Escribe el nombre del proveedor (hasta 150 letras)'; end if;
  if coalesce(length(new.producto_servicio), 0) not between 2 and 200 then raise exception 'Escribe el producto o servicio (hasta 200 letras)'; end if;
  if length(coalesce(new.observacion, '')) > 1000 then raise exception 'La observación es demasiado larga'; end if;
  if new.valor_cotizado is not null and (new.valor_cotizado < 0 or new.valor_cotizado > 100000000000) then raise exception 'El valor cotizado no es válido'; end if;
  if coalesce(new.sede, 'Ambas') not in ('Ambas', 'Chigorodó', 'Belén de Bajirá') then raise exception 'La sede no es válida'; end if;
  if coalesce(new.archivo_url, '') !~ '^https://fpqogvxssnoarzgxcitc\.supabase\.co/storage/v1/object/public/cotizaciones-proveedor/[A-Za-z0-9_.-]+$' then raise exception 'El archivo adjunto no es válido'; end if;

  if auth.uid() is null then
    h := nullif(current_setting('request.headers', true), '')::json;
    v_origen := md5(coalesce(h ->> 'cf-connecting-ip', split_part(h ->> 'x-forwarded-for', ',', 1), 'desconocido'));
    perform pg_advisory_xact_lock(540054);
    delete from envios_publicos where en < now() - interval '1 day';
    if (select count(*) from envios_publicos where origen = v_origen and en > now() - interval '1 hour') >= 8
       or (select count(*) from envios_publicos where en > now() - interval '1 hour') >= 40 then
      raise exception 'Se recibieron muchos envíos seguidos. Intenta de nuevo en una hora.';
    end if;
    insert into envios_publicos (origen) values (v_origen);
  end if;
  return new;
end;
$$;
drop trigger if exists revisar_cotizacion on public.cotizaciones_proveedor;
create trigger revisar_cotizacion before insert on public.cotizaciones_proveedor
  for each row execute function public.revisar_cotizacion();

-- Archivos: tamaño y tipo los controla el almacenamiento, no el navegador.
update storage.buckets set file_size_limit = 10485760, allowed_mime_types = array[
  'application/pdf', 'image/jpeg', 'image/png', 'application/msword', 'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document']
where id = 'cotizaciones-proveedor';

create or replace function public.cupo_adjuntos() returns boolean
language sql stable security definer set search_path = public as $$
  select (select count(*) from storage.objects where bucket_id = 'cotizaciones-proveedor' and created_at > now() - interval '1 hour') < 60;
$$;
revoke all on function public.cupo_adjuntos() from public;
grant execute on function public.cupo_adjuntos() to anon, authenticated;

drop policy if exists "adjuntos: tope por hora" on storage.objects;
create policy "adjuntos: tope por hora" on storage.objects as restrictive for insert to anon, authenticated
  with check (bucket_id <> 'cotizaciones-proveedor' or (select public.cupo_adjuntos()));
-- Sin sesión no se puede pedir la lista de cotizaciones de otros proveedores.
drop policy if exists "adjuntos: lista solo equipo" on storage.objects;
create policy "adjuntos: lista solo equipo" on storage.objects as restrictive for select to anon
  using (bucket_id <> 'cotizaciones-proveedor');
drop policy if exists "adjuntos: equipo activo" on storage.objects;
create policy "adjuntos: equipo activo" on storage.objects as restrictive for select to authenticated
  using (bucket_id <> 'cotizaciones-proveedor' or (select public.es_del_equipo()));

commit;
