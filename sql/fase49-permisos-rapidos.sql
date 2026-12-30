-- Fase 49 (26-dic-2026): los mismos permisos de lectura, revisados una sola
-- vez por consulta y no línea por línea. No cambia quién puede ver qué.
begin;
alter policy "ventas: lectura módulo 1 o 2" on public.ventas
  using ((select public.es_super_admin())
      or (select public.tiene_permiso(1::smallint, 'parcial'))
      or (select public.tiene_permiso(2::smallint, 'parcial')));
alter policy "inventario: lectura módulo 1 o 2" on public.inventario
  using ((select public.es_super_admin())
      or (select public.tiene_permiso(1::smallint, 'parcial'))
      or (select public.tiene_permiso(2::smallint, 'parcial')));
commit;
