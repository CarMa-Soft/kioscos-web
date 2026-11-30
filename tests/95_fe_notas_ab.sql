-- =====================================================================
-- Pruebas: notas de crédito A y B (factura electrónica, etapa 3, parte 3). Negocio A como responsable inscripto. Siempre tiene que dar,
-- en el total y sin pasarse en ninguna alícuota: facturado − acreditado = lo que queda de la venta.
-- =====================================================================
update public.fe_comprobantes set estado = 'cancelado', numero = null where negocio_id = current_setting('prueba.neg_a')::uuid and estado in ('pendiente', 'enviando', 'rechazado');

-- total, importes de cada nota y tope por alícuota (con un centavo de margen por comprobante)
create function pruebas.cuadra_ab(p_venta bigint) returns boolean language plpgsql as $$
declare f public.fe_comprobantes; v public.ventas; n record; r jsonb;
begin
  select * into f from public.fe_comprobantes where venta_id = p_venta and tipo in (1, 6) and estado = 'autorizado';
  select * into v from public.ventas where id = p_venta;
  if f.importe - coalesce((select sum(importe) from public.fe_comprobantes where asociado_id = f.id and estado <> 'cancelado'), 0)
     <> (case when v.anulada then 0 else v.total - public.devuelto_venta(v.id) end) then raise notice 'total'; return false; end if;
  r := public.fe_brutos(f.detalle);
  for n in select * from public.fe_comprobantes where asociado_id = f.id and estado <> 'cancelado' loop
    if n.tipo <> (case f.tipo when 1 then 3 else 8 end) then raise notice 'tipo'; return false; end if;
    if (n.detalle ->> 'neto')::numeric + (n.detalle ->> 'iva_total')::numeric + (n.detalle ->> 'exento')::numeric + (n.detalle ->> 'no_gravado')::numeric + (n.detalle ->> 'tributos')::numeric <> n.importe
       or (n.detalle ->> 'neto')::numeric <> (select coalesce(sum((x ->> 'base')::numeric), 0) from jsonb_array_elements(n.detalle -> 'iva') x)
       or (n.detalle ->> 'iva_total')::numeric <> (select coalesce(sum((x ->> 'importe')::numeric), 0) from jsonb_array_elements(n.detalle -> 'iva') x)
       or least((n.detalle ->> 'exento')::numeric, (n.detalle ->> 'no_gravado')::numeric, (n.detalle ->> 'tributos')::numeric, (n.detalle ->> 'internos')::numeric) < 0
       or exists (select 1 from jsonb_array_elements(n.detalle -> 'iva') x where (x ->> 'base')::numeric <= 0 or (x ->> 'importe')::numeric < 0) then raise notice 'nota %', n.detalle; return false; end if;
    r := public.fe_restar(r, public.fe_brutos(n.detalle));
  end loop;
  if exists (select 1 from jsonb_each(r) where (value ->> 'monto')::numeric < -0.05) then raise notice 'se pasó %', r; return false; end if;
  if v.anulada and exists (select 1 from jsonb_each(r) where abs((value ->> 'monto')::numeric) > 0.05) then raise notice 'no quedó en cero %', r; return false; end if;
  return true;
end $$;

set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "condicion_iva": "responsable_inscripto", "internos_modo": "informar"}');
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab1')::bigint), 'iva', '21'));
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab2')::bigint), 'iva', '10.5'));

-- las notas que faltaban de las pruebas anteriores (lo cancelado se vuelve a pedir) quedan emitidas
select public.fe_revisar_notas();
reset role;
update public.fe_comprobantes set estado = 'autorizado', numero = 60000 + id, punto_venta = 3, fecha = '2027-02-07', cae = '12345678901234', emisor = '{"cuit": "20123456786"}'
  where negocio_id = current_setting('prueba.neg_a')::uuid and estado = 'pendiente' and asociado_id is not null;
set local role authenticated;
select pruebas.ok(public.fe_revisar_notas() = '[]', 'no queda ninguna de antes');

\echo == Factura A: devolución de un renglón, con el IVA de la factura
select set_config('prueba.mv1', pg_temp.vender('mk1', 0, 'ab1', 'ab2', 'ab3')::text, false);
select set_config('prueba.mf1', public.fe_pedir(current_setting('prueba.mk1')::uuid, '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 1, "nombre": "Cliente SA", "domicilio": "Calle 1"}') ->> 'id', false);
reset role;
select pruebas.emitir(current_setting('prueba.mf1')::bigint);
set local role authenticated;
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab2')::bigint), 'iva', '27'));   -- el producto cambia: la nota no
select pruebas.devolver(current_setting('prueba.mv1')::bigint, 1, 1);
select set_config('prueba.mn', public.fe_revisar_notas()::text, false);
select pruebas.ok(jsonb_array_length(current_setting('prueba.mn')::jsonb) = 1 and current_setting('prueba.mn')::jsonb -> 0 @> '{"tipo": 3, "letra": "A", "importe": 1105, "doc_nro": "27000000006", "condicion_iva": 1, "receptor": "Cliente SA", "asociado": {"tipo": 1}}', 'nota A, asociada y con su receptor');
select pruebas.ok(current_setting('prueba.mn')::jsonb -> 0 -> 'detalle' @> '{"neto": 1000, "iva_total": 105, "exento": 0, "ajuste": 0, "iva": [{"arca_id": 4, "base": 1000, "importe": 105}], "items": [{"nombre": "AB pan", "importe": 1105, "neto": 1000, "pct": 10.5}]}', 'al 10,5%, aunque el producto ahora tenga otro IVA');
select pruebas.ok(public.fe_revisar_notas() = '[]', 'no se repite');
reset role;
select pruebas.ok(pruebas.cuadra_ab(current_setting('prueba.mv1')::bigint), 'cuadra');
set local role service_role;
select set_config('prueba.mt', public.fe_srv_tomar(current_setting('prueba.neg_a')::uuid, (current_setting('prueba.mn')::jsonb -> 0 ->> 'id')::bigint)::text, false);
select pruebas.ok(current_setting('prueba.mt')::jsonb @> '{"accion": "enviar", "tipo": 3, "importe": 1105, "asociado": {"tipo": 1, "punto_venta": 3}, "importes": {"neto": 1000, "iva_total": 105}}', 'va a ARCA con sus importes y su factura');
reset role;
update public.fe_comprobantes set estado = 'rechazado', toma = null, error = 'x' where id = (current_setting('prueba.mn')::jsonb -> 0 ->> 'id')::bigint;
set local role authenticated;
select pruebas.ok(public.fe_revisar_notas() = '[]' and public.fe_reintentar_nota((current_setting('prueba.mn')::jsonb -> 0 ->> 'id')::bigint) @> '{"estado": "pendiente", "letra": "A"}', 'una rechazada se reintenta, no se crea otra');
reset role;
select pruebas.ok(pruebas.emitir((current_setting('prueba.mn')::jsonb -> 0 ->> 'id')::bigint) = 1105, 'se emite');

\echo == Y se anula lo que quedaba
set local role authenticated;
select public.anular_venta(current_setting('prueba.mv1')::bigint, null);
select set_config('prueba.mn', public.fe_revisar_notas()::text, false);
select pruebas.ok(current_setting('prueba.mn')::jsonb -> 0 @> '{"tipo": 3, "importe": 1710}' and current_setting('prueba.mn')::jsonb -> 0 -> 'detalle' @> '{"neto": 1000, "iva_total": 210, "exento": 500, "ajuste": 0}'
  and jsonb_array_length(current_setting('prueba.mn')::jsonb -> 0 -> 'detalle' -> 'items') = 2, 'otra nota por el resto');
reset role;
select pruebas.ok(pruebas.cuadra_ab(current_setting('prueba.mv1')::bigint), 'cuadra en cero');
set local role authenticated;
select pruebas.ok(public.fe_de_venta(current_setting('prueba.mv1')::bigint) @> '{"tipo": 1, "letra": "A"}' and jsonb_array_length(public.fe_de_venta(current_setting('prueba.mv1')::bigint) -> 'notas') = 2, 'la venta muestra la factura y sus dos notas');
select pruebas.falla($$select public.fe_brutos('{}')$$, 'permission denied', 'las internas no se llaman');
reset role;

\echo == Factura B con descuento e internos, en las tres formas
set local role authenticated;
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab2')::bigint), 'iva', '10.5'));
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab4')::bigint), 'iva', '21', 'internos', '{"tipo": "pct", "valor": 8.7}'::jsonb));
create function pg_temp.caso(p_modo text, p_clave text, p_desc numeric) returns bigint language plpgsql as $$
declare v bigint;
begin
  perform public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || jsonb_build_object('activa', true, 'condicion_iva', 'responsable_inscripto', 'internos_modo', p_modo));
  v := pg_temp.vender(p_clave, p_desc, 'ab1', 'ab2', 'ab3', 'ab4');
  perform public.fe_pedir(current_setting('prueba.' || p_clave)::uuid, '{}');
  return v;
end $$;
select set_config('prueba.mv2', pg_temp.caso('informar', 'mk2', 123.45)::text, false), set_config('prueba.mv3', pg_temp.caso('no_gravado', 'mk3', 77.77)::text, false), set_config('prueba.mv4', pg_temp.caso('tributo', 'mk4', 0.01)::text, false);
reset role;
select pruebas.emitir(c.id) from public.fe_comprobantes c where c.venta_id in (current_setting('prueba.mv2')::bigint, current_setting('prueba.mv3')::bigint, current_setting('prueba.mv4')::bigint) and c.tipo = 6;
set local role authenticated;
-- renglón por renglón, cada uno con su nota, y la última anulando
do $$
declare v text; k int; n jsonb;
begin
  foreach v in array array['mv2', 'mv3', 'mv4'] loop
    for k in 0..2 loop
      perform pruebas.devolver(current_setting('prueba.' || v)::bigint, k, 1);
      n := public.fe_revisar_notas();
      if jsonb_array_length(n) <> 1 or n -> 0 ->> 'tipo' <> '8' then raise exception 'PRUEBA FALLIDA: nota B % %', v, n; end if;
    end loop;
    perform public.anular_venta(current_setting('prueba.' || v)::bigint, null);
    if jsonb_array_length(public.fe_revisar_notas()) <> 1 then raise exception 'PRUEBA FALLIDA: falta la de la anulación %', v; end if;
    if public.fe_revisar_notas() <> '[]' then raise exception 'PRUEBA FALLIDA: sobra una nota %', v; end if;
  end loop;
end $$;
reset role;
select pruebas.ok(pruebas.cuadra_ab(current_setting('prueba.mv2')::bigint), 'informar: cuatro notas, cuadra en cero');
select pruebas.ok(pruebas.cuadra_ab(current_setting('prueba.mv3')::bigint), 'no gravado: cuadra en cero');
select pruebas.ok(pruebas.cuadra_ab(current_setting('prueba.mv4')::bigint), 'tributo: cuadra en cero');
select pruebas.ok((select sum((detalle ->> 'internos')::numeric) from public.fe_comprobantes where venta_id = current_setting('prueba.mv4')::bigint and tipo = 8) = (select (detalle ->> 'internos')::numeric from public.fe_comprobantes where venta_id = current_setting('prueba.mv4')::bigint and tipo = 6), 'los internos acreditados son los facturados');
update public.fe_comprobantes set estado = 'autorizado', numero = 70000 + id, punto_venta = 3, fecha = '2027-02-07', cae = '12345678901234', emisor = '{"cuit": "20123456786"}' where negocio_id = current_setting('prueba.neg_a')::uuid and estado = 'pendiente' and tipo in (3, 8);

\echo == Al azar: 60 ventas con importes feos, devueltas de a poco
set local role authenticated;
do $$
declare g int; k uuid; v bigint; items jsonb; tot numeric; n int; j int; notas jsonb;
begin
  for g in 1..60 loop
    k := gen_random_uuid();
    n := 2 + g % 4;
    select jsonb_agg(jsonb_build_object('producto_id', case s % 4 when 0 then current_setting('prueba.ab1')::bigint when 1 then current_setting('prueba.ab2')::bigint when 2 then current_setting('prueba.ab3')::bigint else current_setting('prueba.ab4')::bigint end,
      'cantidad', 1, 'precio', round((random() * 900 + 0.5)::numeric, 2))) into items from generate_series(1, n) s;
    select sum((x ->> 'precio')::numeric) into tot from jsonb_array_elements(items) x;
    v := (public.registrar_venta(k, items, jsonb_build_array(jsonb_build_object('forma', 'Efectivo', 'base', tot - round(tot * 0.07, 2))), p_descuento => round(tot * 0.07, 2)) ->> 'id')::bigint;
    perform public.fe_pedir(k, case when g % 2 = 0 then '{}'::jsonb else '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 6, "nombre": "M", "domicilio": "D"}'::jsonb end);
    perform set_config('prueba.azar' || g, v::text, false);
  end loop;
end $$;
reset role;
do $$
declare c record;
begin
  for c in select id from public.fe_comprobantes where negocio_id = current_setting('prueba.neg_a')::uuid and estado = 'pendiente' and tipo in (1, 6) loop perform pruebas.emitir(c.id); end loop;
end $$;
set local role authenticated;
do $$
declare g int; v bigint; j int; n int;
begin
  for g in 1..60 loop
    v := current_setting('prueba.azar' || g)::bigint;
    n := 2 + g % 4;
    for j in 0..(n - 2) loop
      perform pruebas.devolver(v, j, 1);
      if g % 3 <> 0 then perform public.fe_revisar_notas(); end if;    -- a veces se revisa recién al final
    end loop;
    if g % 2 = 0 then perform public.anular_venta(v, null); end if;
  end loop;
  perform public.fe_revisar_notas();
end $$;
select pruebas.ok(public.fe_revisar_notas() = '[]', 'no falta ninguna');
reset role;
do $$
declare g int;
begin
  for g in 1..60 loop
    if not pruebas.cuadra_ab(current_setting('prueba.azar' || g)::bigint) then raise exception 'PRUEBA FALLIDA: no cuadra la venta al azar %', g; end if;
  end loop;
  raise notice 'ok: 60 ventas al azar cuadran';
end $$;

\echo == Todas las pruebas de notas de crédito A y B dieron bien
