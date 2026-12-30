-- Fase 48 (26-dic-2026): cerrar el acceso sin inicio de sesión.
-- Quita las reglas "acceso_publico_*" del desarrollo anterior, que dejaban
-- leer, cambiar y borrar datos a cualquiera con la llave pública del sitio.
-- Siguen públicos solo: ver el listado de precios y enviar una cotización.
begin;

-- Ya tienen reglas propias por módulo: basta con quitar la abierta.
drop policy if exists acceso_publico_ventas     on public.ventas;
drop policy if exists acceso_publico_inventario on public.inventario;

-- Ninguna pantalla las usa: quedan solo para el servidor.
drop policy if exists acceso_publico_cartera      on public.cartera;
drop policy if exists acceso_publico_clientes_sap on public.clientes_sap;
drop policy if exists acceso_publico_compras      on public.compras;
drop policy if exists acceso_publico_notif        on public.notificaciones_tienda;
drop policy if exists acceso_publico_pedidos      on public.pedidos_portal;

-- Las usa el equipo: se exige sesión iniciada.
drop policy if exists acceso_publico_clientes on public.clientes_agrotienda;
drop policy if exists "clientes_agrotienda: equipo con sesion" on public.clientes_agrotienda;
create policy "clientes_agrotienda: equipo con sesion" on public.clientes_agrotienda
  for all to authenticated using (true) with check (true);

drop policy if exists acceso_publico_tareas on public.tareas;
drop policy if exists "tareas: equipo con sesion" on public.tareas;
create policy "tareas: equipo con sesion" on public.tareas
  for all to authenticated using (true) with check (true);

drop policy if exists acceso_publico_sync on public.sync_log;
drop policy if exists "sync_log: lectura con sesion" on public.sync_log;
create policy "sync_log: lectura con sesion" on public.sync_log
  for select to authenticated using (true);

alter policy "cotizaciones_proveedor: lectura pública (equipo y proveedores)"
  on public.cotizaciones_proveedor to authenticated;
alter policy presupuesto_venta_select on public.presupuesto_venta to authenticated;
alter policy preconteo_config_select  on public.preconteo_config  to authenticated;

-- Segunda cerradura: sin sesión no hay permiso sobre ninguna tabla o vista,
-- salvo las dos funciones públicas del sitio.
revoke all on all tables in schema public from anon;
grant select on public.listado_precios_publico to anon;
grant insert on public.cotizaciones_proveedor  to anon;
alter default privileges in schema public revoke all on tables from anon;

commit;
