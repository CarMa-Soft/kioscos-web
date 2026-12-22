-- =====================================================================
-- La factura leída (foto o PDF) completa una compra que ya entró: no suma el stock otra vez. Reconoce los productos como siempre,
-- compara lo facturado con lo que entró (cargar_factura_compra) y, si algo llegó y no estaba cargado en Productos, lo agrega a la
-- recepción con lo que se contó (corregir_recepcion).
-- =====================================================================

-- El producto de un renglón de la factura (lo crea si es nuevo): le pone el código de barras y recuerda cómo viene de ese proveedor
create or replace function public.producto_de_factura(p_prov bigint, l jsonb, k integer)
returns bigint language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_prod bigint; v_barras text; v_codigo text; v_unid numeric;
begin
  perform public.requiere_admin();
  v_prod := (select id from public.productos where negocio_id = v_neg and id = nullif(l ->> 'producto_id', '')::bigint);
  if v_prod is null then
    if jsonb_typeof(l -> 'nuevo') is distinct from 'object' then
      raise exception 'Falta elegir qué producto es el renglón % (%)', k, left(l ->> 'descripcion', 60) using errcode = '22023';
    end if;
    v_prod := (public.guardar_producto(jsonb_build_object('nombre', l #>> '{nuevo,nombre}', 'categoria_id', l #>> '{nuevo,categoria_id}',
      'por_peso', coalesce((l #>> '{nuevo,por_peso}')::boolean, false), 'costo', 0, 'precio', coalesce(nullif(l #>> '{nuevo,precio}', ''), '0'))) ->> 'id')::bigint;
  end if;
  -- el código de barras de la factura, si ningún producto lo usa: el principal si no tenía; si ya tenía otro (cambió el
  -- envase), queda como otro código del producto
  v_barras := public.codigo_barras(l ->> 'codigo_barras');
  if v_barras is not null and public.codigo_usado_por(v_neg, v_barras, null) is null then
    if exists (select 1 from public.productos where id = v_prod and coalesce(codigo, '') = '') then
      update public.productos set codigo = v_barras where id = v_prod;
    else
      insert into public.producto_codigos (negocio_id, producto_id, codigo) values (v_neg, v_prod, v_barras);
      update public.productos set actualizado = now() where id = v_prod;
    end if;
  end if;
  -- cómo viene de este proveedor: un código de proveedor apunta a un solo producto
  v_codigo := nullif(left(btrim(coalesce(l ->> 'codigo', '')), 40), '');
  v_unid := round(coalesce(public.num(l, 'unidades', 'Unidades del renglón ' || k), 1), 3);
  if v_unid <= 0 then raise exception 'Revisá las unidades de venta del renglón %', k using errcode = '22023'; end if;
  if v_codigo is not null then
    update public.producto_proveedores set codigo_proveedor = null where proveedor_id = p_prov and codigo_proveedor = v_codigo and producto_id <> v_prod;
  end if;
  insert into public.producto_proveedores (negocio_id, producto_id, proveedor_id, codigo_proveedor, descripcion_proveedor, unidades)
    values (v_neg, v_prod, p_prov, v_codigo, nullif(left(btrim(coalesce(l ->> 'descripcion', '')), 160), ''), v_unid)
    on conflict (producto_id, proveedor_id) do update set codigo_proveedor = excluded.codigo_proveedor,
      descripcion_proveedor = excluded.descripcion_proveedor, unidades = excluded.unidades;
  return v_prod;
end;
$$;

create or replace function public.registrar_compra_factura(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); v_prov bigint; v_cuit text;
  l jsonb; k integer := 0; v_prod bigint; v_items jsonb := '[]'::jsonb;
  v_creados integer := 0; v_ids jsonb := '[]'::jsonb; r jsonb; v_nuevos bigint[] := '{}';
begin
  if jsonb_typeof(p -> 'lineas') is distinct from 'array' or jsonb_array_length(p -> 'lineas') = 0 then
    raise exception 'La factura no tiene renglones' using errcode = '22023';
  end if;
  v_prov := (select id from public.proveedores where negocio_id = v_neg and id = nullif(p ->> 'proveedor_id', '')::bigint);
  if v_prov is null then
    if jsonb_typeof(p -> 'proveedor_nuevo') is distinct from 'object' then raise exception 'Elegí el proveedor' using errcode = '22023'; end if;
    v_cuit := public.cuit_valido(p #>> '{proveedor_nuevo,cuit}');
    v_prov := (select id from public.proveedores where negocio_id = v_neg and cuit = v_cuit limit 1);
    if v_prov is null then
      v_prov := (public.guardar_proveedor(jsonb_build_object('nombre', p #>> '{proveedor_nuevo,nombre}', 'cuit', v_cuit)) ->> 'id')::bigint;
    end if;
  end if;
  for l in select value from jsonb_array_elements(p -> 'lineas') loop
    k := k + 1;
    v_prod := public.producto_de_factura(v_prov, l, k);
    if v_prod::text is distinct from l ->> 'producto_id' then v_creados := v_creados + 1; v_nuevos := v_nuevos || v_prod; end if;
    v_items := v_items || jsonb_build_array(jsonb_build_object('producto_id', v_prod, 'cantidad', l -> 'cantidad', 'costo', l -> 'costo',
      'precio_nuevo', nullif(l ->> 'precio_nuevo', '')));
    v_ids := v_ids || to_jsonb(v_prod);
  end loop;
  r := public.registrar_compra(jsonb_build_object('proveedor_id', v_prov, 'comprobante', p -> 'comprobante', 'notas', p -> 'notas', 'total', p -> 'total',
    'pagar_caja', coalesce((p ->> 'pagar_caja')::boolean, false), 'forma', p -> 'forma', 'fecha_factura', p -> 'fecha_factura',
    'vencimiento', p -> 'vencimiento', 'items', v_items));
  -- los nuevos quedan con el margen automático de la configuración (después de la compra: el precio que se eligió no cambia)
  update public.productos set margen = nullif(public.margen_precios(v_neg), 0) where id = any (v_nuevos) and costo > 0;
  return r || jsonb_build_object('creados', v_creados, 'productos', v_ids);
end;
$$;

-- p: {compra_id, comprobante, fecha_factura, vencimiento, total, notas, reclamo, resueltos, lineas: [como registrar_compra_factura
--     + entro (lo que llegó, si no estaba en la compra), no_llego (lo facturan y no llegó: no hace falta decir qué producto es)]}
create or replace function public.completar_compra_factura(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); c public.compras; l jsonb; k integer := 0; v_prod bigint; v_cant numeric; v_costo numeric; v_entro numeric;
  v_fact jsonb := '{}'; f jsonb; v_extras jsonb := '[]'; v_sumar jsonb := '[]'; v_items jsonb := '[]'; v_nuevos bigint[] := '{}'; i record; v_usa numeric; r jsonb;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into c from public.compras where id = nullif(p ->> 'compra_id', '')::bigint and negocio_id = v_neg for update;
  if not found then raise exception 'Compra no encontrada' using errcode = 'P0002'; end if;
  if c.anulada then raise exception 'La compra está anulada' using errcode = 'P0001'; end if;
  if not c.factura_pendiente then raise exception 'Esta compra ya tiene la factura cargada' using errcode = 'P0001'; end if;
  if c.proveedor_id is null then raise exception 'Primero asigná el proveedor de esa compra' using errcode = 'P0001'; end if;
  if jsonb_typeof(p -> 'lineas') is distinct from 'array' or jsonb_array_length(p -> 'lineas') = 0 then raise exception 'La factura no tiene renglones' using errcode = '22023'; end if;
  for l in select value from jsonb_array_elements(p -> 'lineas') loop
    k := k + 1;
    v_cant := round(public.num(l, 'cantidad', 'Cantidad del renglón ' || k), 3); v_costo := round(public.num(l, 'costo', 'Costo del renglón ' || k), 2);
    v_entro := coalesce(round(public.num(l, 'entro', 'Lo que entró del renglón ' || k), 3), 0);
    if v_cant is null or v_cant <= 0 or v_costo is null or v_costo < 0 or v_entro < 0 then raise exception 'Revisá la cantidad y el costo del renglón %', k using errcode = '22023'; end if;
    if coalesce((l ->> 'no_llego')::boolean, false) then
      v_extras := v_extras || jsonb_build_object('nombre', coalesce(nullif(left(btrim(coalesce(l ->> 'descripcion', '')), 120), ''), 'Renglón ' || k), 'cantidad', v_cant, 'costo', v_costo);
      continue;
    end if;
    if nullif(l ->> 'producto_id', '') is null and v_entro = 0 then
      raise exception 'Poné cuántos entraron de %, o marcá que no llegó', left(coalesce(l #>> '{nuevo,nombre}', l ->> 'descripcion', 'el renglón ' || k), 60) using errcode = '22023';
    end if;
    v_prod := public.producto_de_factura(c.proveedor_id, l, k);
    if v_prod::text is distinct from l ->> 'producto_id' then v_nuevos := v_nuevos || v_prod; end if;
    if not exists (select 1 from public.compra_items where compra_id = c.id and producto_id = v_prod) then
      if v_entro > 0 then v_sumar := v_sumar || jsonb_build_object('producto_id', v_prod, 'cantidad', v_entro);
      elsif not (v_fact ? v_prod::text) then
        v_extras := v_extras || jsonb_build_object('nombre', (select left(nombre, 120) from public.productos where id = v_prod), 'cantidad', v_cant, 'costo', v_costo);
        continue;
      end if;
    end if;
    f := coalesce(v_fact -> v_prod::text, '{"cantidad": 0, "importe": 0}');
    v_fact := v_fact || jsonb_build_object(v_prod::text, jsonb_build_object('cantidad', (f ->> 'cantidad')::numeric + v_cant, 'importe', (f ->> 'importe')::numeric + v_cant * v_costo,
      'precio', coalesce(nullif(l ->> 'precio_nuevo', ''), f ->> 'precio')));
  end loop;
  -- llegó y no estaba cargado: entra ahora, con lo que se contó
  if jsonb_array_length(v_sumar) > 0 then
    if c.recepcion is null then raise exception 'Hay productos que no están en esa compra: marcá que no llegaron, o cargalos en otra compra' using errcode = 'P0001'; end if;
    perform public.corregir_recepcion(jsonb_build_object('id', c.id, 'resueltos', coalesce((p ->> 'resueltos')::boolean, false),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', producto_id, 'cantidad', cantidad)), '[]'::jsonb) from public.compra_items where compra_id = c.id) || v_sumar));
  end if;
  -- lo facturado de cada renglón de la compra (0 si no está en la factura); si un producto está dos veces, el último lleva el resto
  for i in select ci.id, ci.producto_id, ci.cantidad, row_number() over (partition by ci.producto_id order by ci.id desc) = 1 as ultimo
           from public.compra_items ci where ci.compra_id = c.id order by ci.id loop
    f := v_fact -> i.producto_id::text;
    if f is null then v_items := v_items || jsonb_build_object('id', i.id, 'facturado', 0); continue; end if;
    v_usa := (f ->> 'cantidad')::numeric - coalesce((f ->> 'usado')::numeric, 0);
    if not i.ultimo then v_usa := least(v_usa, i.cantidad); end if;
    v_fact := v_fact || jsonb_build_object(i.producto_id::text, f || jsonb_build_object('usado', coalesce((f ->> 'usado')::numeric, 0) + v_usa));
    v_items := v_items || jsonb_build_object('id', i.id, 'facturado', v_usa, 'costo', round((f ->> 'importe')::numeric / (f ->> 'cantidad')::numeric, 2), 'precio_nuevo', f ->> 'precio');
  end loop;
  r := public.cargar_factura_compra(jsonb_build_object('id', c.id, 'comprobante', p -> 'comprobante', 'fecha_factura', p -> 'fecha_factura', 'vencimiento', p -> 'vencimiento', 'total', p -> 'total',
    'notas', concat_ws(' · ', c.notas, nullif(p ->> 'notas', '')), 'items', v_items, 'extras', v_extras, 'reclamo', p -> 'reclamo'));
  update public.productos set margen = nullif(public.margen_precios(v_neg), 0) where id = any (v_nuevos) and costo > 0;
  return r || jsonb_build_object('creados', cardinality(v_nuevos), 'productos', (select coalesce(jsonb_agg(s -> 'producto_id'), '[]'::jsonb) from jsonb_array_elements(v_sumar) s));
end;
$$;

revoke all on function public.producto_de_factura(bigint, jsonb, integer), public.completar_compra_factura(jsonb) from public, anon, authenticated;
grant execute on function public.completar_compra_factura(jsonb) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 79, 'hora', now());
$$;
