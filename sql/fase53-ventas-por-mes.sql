-- Fase 53 (27-dic-2026): totales de venta por mes y sede para Gerencia.
-- Así la pantalla recibe unas 24 filas y no todas las ventas del año.
-- Respeta los permisos de lectura de ventas de quien consulta.
create or replace function public.ventas_por_mes(p_anio int)
returns table (sede text, mes int, total numeric)
language sql stable security invoker set search_path = public as $$
  select v.sede, extract(month from v.fecha)::int, sum(v.valor)
  from ventas v
  where v.fecha >= make_date(p_anio, 1, 1) and v.fecha < make_date(p_anio + 1, 1, 1) and v.sede is not null
  group by 1, 2;
$$;
revoke all on function public.ventas_por_mes(int) from public, anon;
grant execute on function public.ventas_por_mes(int) to authenticated;
