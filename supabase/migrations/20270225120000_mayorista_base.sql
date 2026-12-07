-- =====================================================================
-- Mayorista, etapa 1: descuento por cliente y venta por bulto.
--   - clientes.descuento: % que se le hace siempre a ese cliente (lo pone el dueño en su ficha). Vender lo aplica solo al
--     elegirlo (como descuento general) y registrar_venta deja al empleado llegar hasta ese % sin la autorización del
--     dueño (su tope pasa a ser el mayor entre el general y el del cliente). En el reparto, los precios de lo que se le
--     lleva (pedido fijo, pedidos, hoja de ruta) salen con su descuento (precio_cliente) y salida() trae el % de cada
--     parada, para lo que se agrega en la entrega.
--   - productos.unidades_bulto: cuántas unidades trae el bulto (caja, pack). El stock y las ventas siguen en unidades: el
--     bulto es una forma de cargar la cantidad ("2 bultos + 3") en Vender y en el reparto. guardar_producto lo cambia solo
--     si viene ('bulto'), y producto_json lo manda como 'bulto'.
--   - Rubro 'mayorista' (distribuidora, venta por mayor con reparto y preventa): módulo reparto, y la forma de pago
--     "Transferencia" de entrada, como el reparto.
-- =====================================================================
alter table public.clientes add column descuento numeric(5, 2) check (descuento > 0 and descuento < 100);
alter table public.productos add column unidades_bulto integer check (unidades_bulto between 2 and 100000);

alter table public.negocios drop constraint negocios_rubro_check;
alter table public.negocios add constraint negocios_rubro_check check (rubro in ('almacen', 'reparto', 'mayorista'));

create or replace function public.modulos_de_rubro(p_rubro text)
returns text[] language sql immutable set search_path = '' as $$
  select case p_rubro
    when 'almacen' then array['balanza', 'catalogo_general', 'encargos']
    when 'reparto' then array['envases', 'reparto']
    when 'mayorista' then array['reparto']
  end;
$$;

create or replace function public.admin_rubro(p_negocio uuid, p_rubro text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_formas jsonb;
begin
  if public.modulos_de_rubro(p_rubro) is null then raise exception 'Rubro desconocido: %', p_rubro using errcode = '22023'; end if;
  update public.negocios set rubro = p_rubro, modulos = (select array_agg(m order by m) from unnest(public.modulos_de_rubro(p_rubro)) m)
    where id = p_negocio;
  if not found then raise exception 'Negocio no encontrado' using errcode = 'P0002'; end if;
  if p_rubro in ('reparto', 'mayorista') then
    -- el reparto cobra por transferencia: que esté entre las formas de pago (si el negocio ya eligió las suyas)
    select valor into v_formas from public.config where negocio_id = p_negocio and clave = 'formas_pago';
    if jsonb_typeof(v_formas) = 'array' and not v_formas ? 'Transferencia' then
      update public.config set valor = v_formas || '["Transferencia"]' where negocio_id = p_negocio and clave = 'formas_pago';
    end if;
  end if;
  return (select jsonb_build_object('rubro', rubro, 'modulos', to_jsonb(modulos)) from public.negocios where id = p_negocio);
end;
$$;

-- El precio de un producto para un cliente: con su descuento (si tiene)
create or replace function public.precio_cliente(p_precio numeric, p_cliente_id bigint)
returns numeric language sql stable security definer set search_path = '' as $$
  select round(p_precio * (1 - coalesce((select c.descuento from public.clientes c where c.id = p_cliente_id), 0) / 100), 2);
$$;
revoke all on function public.precio_cliente(numeric, bigint) from public, anon, authenticated;

create or replace function public.cliente_json(c public.clientes)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'nombre', c.nombre, 'telefono', c.telefono, 'direccion', c.direccion,
    'limite', c.limite, 'plazo', c.plazo, 'vence_dia', c.vence_dia, 'notas', c.notas, 'activo', c.activo,
    'doc_tipo', c.doc_tipo, 'documento', c.documento, 'email', c.email, 'localidad', c.localidad, 'condicion_iva', c.condicion_iva, 'descuento', c.descuento, 'saldo', public.saldo_cliente(c.id));
$$;

create or replace function public.guardar_cliente(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_id bigint := nullif(p ->> 'id', '')::bigint;
  v_nombre text := btrim(coalesce(p ->> 'nombre', '')); v_limite numeric := round(public.num(p, 'limite', 'Límite'), 2);
  v_hay_plazo boolean := p ? 'plazo'; v_plazo numeric := public.num(p, 'plazo', 'Plazo');
  v_hay_dia boolean := p ? 'vence_dia'; v_dia numeric := public.num(p, 'vence_dia', 'Día de vencimiento');
  c public.clientes; r public.clientes;
  -- datos fiscales, con los códigos de ARCA (los mismos de la factura electrónica)
  v_doc text := nullif(regexp_replace(coalesce(p ->> 'documento', ''), '\D', '', 'g'), '');
  v_tipo smallint; v_iva smallint := coalesce(nullif(p ->> 'condicion_iva', '')::smallint, 5);
  v_email text := nullif(lower(btrim(coalesce(p ->> 'email', ''))), '');
  v_hay_desc boolean := p ? 'descuento'; v_desc numeric := round(public.num(p, 'descuento', 'Descuento'), 2);
begin
  perform public.requiere_usuario();
  if v_nombre = '' then raise exception 'Falta el nombre' using errcode = '22023'; end if;
  if v_doc is not null then
    v_tipo := case length(v_doc) when 7 then 96 when 8 then 96 when 11 then 80 end;
    if v_tipo is null then raise exception 'El DNI tiene 7 u 8 números y el CUIT 11' using errcode = '22023'; end if;
    if v_tipo = 80 and not public.es_cuit(v_doc) then raise exception 'El CUIT no es válido (revisá los números)' using errcode = '22023'; end if;
  end if;
  if v_iva not in (1, 4, 5, 6, 13, 15, 16) then raise exception 'Condición frente al IVA inválida' using errcode = '22023'; end if;
  if v_iva <> 5 and v_tipo is distinct from 80 then
    raise exception 'Para una condición distinta de consumidor final hace falta el CUIT' using errcode = '22023';
  end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Revisá el email' using errcode = '22023'; end if;
  if v_limite < 0 then raise exception 'El límite no puede ser negativo' using errcode = '22023'; end if;
  if v_plazo is not null and (v_plazo < 0 or v_plazo > 365 or v_plazo <> trunc(v_plazo)) then
    raise exception 'El plazo tiene que ser de 0 a 365 días' using errcode = '22023';
  end if;
  if v_dia is not null and (v_dia < 1 or v_dia > 28 or v_dia <> trunc(v_dia)) then
    raise exception 'El día de vencimiento tiene que ser del 1 al 28' using errcode = '22023';
  end if;
  if exists (select 1 from public.clientes where negocio_id = v_neg and activo and lower(btrim(nombre)) = lower(v_nombre) and id is distinct from v_id) then
    raise exception 'Ya hay un cliente con ese nombre' using errcode = '23505';
  end if;
  if v_desc is not null and (v_desc < 0 or v_desc >= 100) then raise exception 'El descuento del cliente tiene que ser de 0 a 99%%' using errcode = '22023'; end if;
  if v_desc = 0 then v_desc := null; end if;
  if v_id is not null then c := public.requiere_cliente(v_id); end if;
  if not public.es_admin() and v_hay_desc and v_desc is distinct from c.descuento then
    raise exception 'El descuento del cliente lo cambia solo el dueño' using errcode = '42501';
  end if;
  if not public.es_admin() and v_limite is distinct from coalesce(c.limite, 0) and v_limite is not null then
    raise exception 'El límite de fiado lo cambia solo el dueño' using errcode = '42501';
  end if;
  if not public.es_admin() and v_hay_plazo and v_plazo::integer is distinct from c.plazo then
    raise exception 'El plazo lo cambia solo el dueño' using errcode = '42501';
  end if;
  if not public.es_admin() and v_hay_dia and v_dia::integer is distinct from c.vence_dia then
    raise exception 'El plazo lo cambia solo el dueño' using errcode = '42501';
  end if;
  if v_id is null then
    insert into public.clientes (negocio_id, nombre, telefono, direccion, limite, plazo, vence_dia, notas, doc_tipo, documento, email, localidad, condicion_iva, descuento)
      values (v_neg, v_nombre, nullif(btrim(p ->> 'telefono'), ''), nullif(btrim(p ->> 'direccion'), ''), coalesce(v_limite, 0),
        case when v_hay_plazo then v_plazo::integer end, case when v_hay_dia then v_dia::integer end, nullif(btrim(p ->> 'notas'), ''),
        v_tipo, v_doc, v_email, nullif(left(btrim(coalesce(p ->> 'localidad', '')), 80), ''), v_iva, case when v_hay_desc then v_desc end)
      returning * into r;
  else
    update public.clientes set nombre = v_nombre, telefono = nullif(btrim(p ->> 'telefono'), ''), direccion = nullif(btrim(p ->> 'direccion'), ''),
        limite = coalesce(v_limite, limite), plazo = case when v_hay_plazo then v_plazo::integer else plazo end,
        vence_dia = case when v_hay_dia then v_dia::integer else vence_dia end, notas = nullif(btrim(p ->> 'notas'), ''),
        -- los datos nuevos solo si vienen (otras pantallas guardan el cliente sin ellos)
        doc_tipo = case when p ? 'documento' then v_tipo else doc_tipo end, documento = case when p ? 'documento' then v_doc else documento end,
        condicion_iva = case when p ? 'condicion_iva' or p ? 'documento' then v_iva else condicion_iva end,
        email = case when p ? 'email' then v_email else email end,
        localidad = case when p ? 'localidad' then nullif(left(btrim(coalesce(p ->> 'localidad', '')), 80), '') else localidad end,
        descuento = case when v_hay_desc then v_desc else descuento end
      where id = v_id returning * into r;
    -- con otro plazo cambian los vencimientos (se calculan al mostrarlos); lo aplicado no cambia
  end if;
  return public.cliente_json(r);
end;
$$;

create or replace function public.producto_json(p public.productos, p_costo boolean)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'nombre', p.nombre, 'codigo', p.codigo, 'categoria_id', p.categoria_id,
    'precio', p.precio, 'stock', p.stock, 'stock_min', p.stock_min, 'por_peso', p.por_peso, 'plu', p.plu,
    'favorito', p.favorito, 'activo', p.activo, 'actualizado', p.actualizado, 'proveedor_id', p.proveedor_id, 'margen', p.margen, 'a_revisar', p.a_revisar,
    'marca', p.marca, 'contenido', p.contenido, 'unidad', p.unidad, 'bulto', p.unidades_bulto,
    'codigos', coalesce((select jsonb_agg(c.codigo order by c.id) from public.producto_codigos c where c.producto_id = p.id), '[]'::jsonb))
    || case when p_costo then jsonb_build_object('costo', p.costo) else '{}'::jsonb end;
$$;

create or replace function public.guardar_producto(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin();
  v_id bigint := nullif(p ->> 'id', '')::bigint;
  v_nombre text := btrim(coalesce(p ->> 'nombre', ''));
  v_codigo text := nullif(btrim(coalesce(p ->> 'codigo', '')), '');
  v_plu text := nullif(btrim(coalesce(p ->> 'plu', '')), '');
  v_cat bigint := nullif(p ->> 'categoria_id', '')::bigint;
  v_stock numeric := round(public.num(p, 'stock', 'Stock'), 3);
  v_otro text; v_actual public.productos; r public.productos;
  v_marca text := nullif(left(btrim(coalesce(p ->> 'marca', '')), 80), ''); v_cont record := public.leer_contenido(p);
  v_bulto numeric := public.num(p, 'bulto', 'Unidades por bulto');
begin
  if v_nombre = '' then raise exception 'Falta el nombre' using errcode = '22023'; end if;
  if v_codigo is not null and v_codigo ~ '\s' then raise exception 'El código no puede tener espacios' using errcode = '22023'; end if;
  if v_plu is not null and v_plu !~ '^\d{1,6}$' then raise exception 'El código de balanza tiene que ser de 1 a 6 números' using errcode = '22023'; end if;
  if v_bulto is not null and v_bulto <> 0 and (v_bulto < 2 or v_bulto > 100000 or v_bulto <> trunc(v_bulto)) then
    raise exception 'Las unidades por bulto tienen que ser un número entero, de 2 en adelante' using errcode = '22023';
  end if;
  if v_bulto = 0 then v_bulto := null; end if;
  if v_cat is not null and not exists (select 1 from public.categorias where id = v_cat and negocio_id = v_neg) then
    raise exception 'Categoría no encontrada' using errcode = 'P0002';
  end if;
  if v_codigo is not null then
    select nombre into v_otro from public.productos where negocio_id = v_neg and lower(codigo) = lower(v_codigo) and id is distinct from v_id;
    if v_otro is not null then raise exception 'El código % ya lo tiene "%"', v_codigo, v_otro using errcode = '23505'; end if;
  end if;
  if v_plu is not null and exists (select 1 from public.productos where negocio_id = v_neg and plu = v_plu and id is distinct from v_id) then
    raise exception 'El código de balanza % ya está usado', v_plu using errcode = '23505';
  end if;

  if v_id is null then
    insert into public.productos (negocio_id, nombre, codigo, categoria_id, costo, precio, stock, stock_min, por_peso, plu, favorito, marca, contenido, unidad, unidades_bulto)
    values (v_neg, v_nombre, v_codigo, v_cat,
      coalesce(round(public.num(p, 'costo', 'Costo'), 2), 0), coalesce(round(public.num(p, 'precio', 'Precio'), 2), 0),
      coalesce(v_stock, 0), coalesce(round(public.num(p, 'stock_min', 'Stock mínimo'), 3), 0),
      coalesce((p ->> 'por_peso')::boolean, false), v_plu, coalesce((p ->> 'favorito')::boolean, false), v_marca, v_cont.contenido, v_cont.unidad, v_bulto::integer)
    returning * into r;
    if coalesce(v_stock, 0) <> 0 then
      insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id) values (v_neg, r.id, v_stock, 'Stock inicial', v_u);
    end if;
  else
    select * into v_actual from public.productos where id = v_id and negocio_id = v_neg for update;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    -- el stock no se cambia desde la ficha: se ajusta con su motivo (ajustar_stock) y queda en la ficha de stock
    if v_stock is not null and v_stock <> v_actual.stock then
      raise exception 'El stock no se cambia desde la ficha del producto: tocá el stock en Productos y usá "Ajustar stock", con el motivo' using errcode = '22023';
    end if;
    update public.productos set nombre = v_nombre, codigo = v_codigo, categoria_id = v_cat,
        costo = coalesce(round(public.num(p, 'costo', 'Costo'), 2), costo), precio = coalesce(round(public.num(p, 'precio', 'Precio'), 2), precio),
        stock_min = coalesce(round(public.num(p, 'stock_min', 'Stock mínimo'), 3), stock_min),
        por_peso = coalesce((p ->> 'por_peso')::boolean, por_peso), plu = v_plu,
        favorito = coalesce((p ->> 'favorito')::boolean, favorito), activo = coalesce((p ->> 'activo')::boolean, activo),
        -- marca y contenido: solo si vienen (Compras y otras pantallas guardan sin ellos)
        marca = case when p ? 'marca' then v_marca else marca end,
        contenido = case when p ? 'contenido' then v_cont.contenido else contenido end, unidad = case when p ? 'contenido' then v_cont.unidad else unidad end,
        unidades_bulto = case when p ? 'bulto' then v_bulto::integer else unidades_bulto end,
        -- el dueño lo revisó y lo guardó desde la ficha: deja de estar a revisar cuando ya tiene costo
        a_revisar = a_revisar and coalesce(round(public.num(p, 'costo', 'Costo'), 2), costo) = 0
      where id = v_id returning * into r;
  end if;
  return public.producto_json(r, true);
end;
$$;

-- registrar_venta: como antes; el tope del empleado llega hasta el descuento del cliente
create or replace function public.registrar_venta(p_clave uuid, p_items jsonb, p_pagos jsonb, p_paga_con numeric default null,
  p_cliente_id bigint default null, p_forzar_limite boolean default false, p_descuento numeric default 0, p_autorizacion uuid default null,
  p_entrega jsonb default null, p_encargos jsonb default null, p_sin_promos bigint[] default null, p_promos numeric default null,
  p_sin_conexion jsonb default null, p_envases jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); t public.turnos; v public.ventas; c public.clientes;
  it jsonb; p public.productos; pg jsonb; v_formas text[]; v_cant numeric; v_precio numeric; v_importe numeric; v_etiqueta numeric;
  v_sub numeric := 0; v_desc_ren numeric := 0; v_desc numeric; v_base numeric; v_bases numeric := 0; v_b numeric; v_pct numeric;
  v_rec numeric; v_recargo numeric := 0; v_fiado numeric := 0; v_pid bigint; v_saldo numeric; v_forma text;
  v_manual numeric; v_alista numeric; v_pct_desc numeric; v_tope numeric; v_aut bigint;
  v_item bigint; v_pend numeric; v_ent_nombre text; v_ent_tel text;
  v_enc public.encargos; v_enc_ids bigint[] := '{}'; v_sena_disp numeric := 0; v_sena numeric := 0;
  v_enc_cant jsonb := '{}'; v_ec numeric; v_resto_sena numeric; v_us numeric; v_stock numeric;
  v_ids bigint[] := '{}'; v_lineas jsonb := '[]'; v_fp text[]; pp jsonb; v_pd numeric; v_promos numeric := 0;
  v_env numeric := 0; v_env_items numeric := 0;
  v_off boolean := coalesce(jsonb_typeof(p_sin_conexion) = 'object', false); v_fecha timestamptz := now(); v_lista numeric; v_ou bigint; v_pk int; v_pnombre text;
begin
  if p_clave is null then raise exception 'Falta la clave de la venta' using errcode = '22023'; end if;
  perform 1 from public.negocios where id = v_neg for update;     -- una venta a la vez por negocio
  select * into v from public.ventas where negocio_id = v_neg and clave = p_clave;
  if found then return public.venta_json(v.id) || jsonb_build_object('repetida', true); end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'La venta no tiene productos' using errcode = '22023';
  end if;
  if jsonb_array_length(p_items) > 300 then raise exception 'La venta tiene demasiados renglones' using errcode = '22023'; end if;
  if jsonb_typeof(p_pagos) is distinct from 'array' or jsonb_array_length(p_pagos) = 0 then
    raise exception 'Falta la forma de pago' using errcode = '22023';
  end if;
  if p_cliente_id is not null then
    c := public.requiere_cliente(p_cliente_id);
    if not c.activo then raise exception '"%" está dado de baja', c.nombre using errcode = 'P0001'; end if;
  end if;
  t := public.requiere_turno();
  -- venta hecha sin conexión que se sube después: con la fecha y hora en que se hizo y a nombre de quien la hizo. Los precios
  -- y las promociones son los que tenía la PC en ese momento (lo que se cobró). Sin fiado, encargos ni entregas para después.
  if v_off then
    begin v_fecha := (p_sin_conexion ->> 'fecha')::timestamptz; exception when others then v_fecha := null; end;
    if v_fecha is null or v_fecha > now() + interval '10 minutes' or v_fecha < now() - interval '7 days' then
      raise exception 'La fecha de la venta sin conexión no es válida' using errcode = '22023';
    end if;
    v_fecha := least(v_fecha, now());
    v_ou := nullif(p_sin_conexion ->> 'usuario_id', '')::bigint;
    if v_ou is not null and exists (select 1 from public.usuarios where id = v_ou and negocio_id = v_neg) then v_u := v_ou; end if;
    if jsonb_typeof(p_encargos) = 'array' and jsonb_array_length(p_encargos) > 0 or jsonb_typeof(p_entrega) = 'object' then
      raise exception 'Una venta sin conexión no puede tener encargos ni entregas para después' using errcode = '22023';
    end if;
  end if;
  -- formas de pago de la venta (sin la seña): para las promociones que valen solo con ciertas formas
  v_fp := array(select distinct x.value ->> 'forma' from jsonb_array_elements(p_pagos) x(value)
    where coalesce(x.value ->> 'forma', '') <> 'Seña'
      and coalesce(public.num(x.value, 'base', 'Monto del pago'), public.num(x.value, 'monto', 'Monto del pago')) >= 0.005);
  -- encargos que se entregan con esta venta: su seña (que ya entró a la caja) se puede usar como pago "Seña"
  if p_encargos is not null and jsonb_typeof(p_encargos) <> 'null' then
    if jsonb_typeof(p_encargos) <> 'array' then raise exception 'Encargos inválidos' using errcode = '22023'; end if;
    -- cada elemento: el id (todo lo pendiente) o { id, cantidad } (una parte: lo que llegó)
    select coalesce(jsonb_object_agg(q.k, q.cant_enc), '{}') into v_enc_cant from (
      select coalesce(x ->> 'id', x #>> '{}') as k, sum(round(coalesce(public.num(case when jsonb_typeof(x) = 'object' then x end, 'cantidad', 'Cantidad'), -1), 3)) as cant_enc
      from jsonb_array_elements(p_encargos) x group by 1) q;
    v_enc_ids := array(select k::bigint from jsonb_object_keys(v_enc_cant) k);
    for v_enc in select * from public.encargos where negocio_id = v_neg and id = any (v_enc_ids) order by id for update loop
      if v_enc.estado <> 'pendiente' then raise exception 'El encargo #% ya no está pendiente', v_enc.numero using errcode = 'P0001'; end if;
      v_ec := (v_enc_cant ->> v_enc.id::text)::numeric;
      if v_ec < 0 then v_ec := v_enc.cantidad - v_enc.entregado; v_enc_cant := v_enc_cant || jsonb_build_object(v_enc.id::text, v_ec); end if;
      if v_ec <= 0 or v_ec > v_enc.cantidad - v_enc.entregado then
        raise exception 'Del encargo #% quedan % por entregar', v_enc.numero, trim_scale(v_enc.cantidad - v_enc.entregado) using errcode = '22023';
      end if;
      v_sena_disp := v_sena_disp + v_enc.sena - v_enc.sena_usada;
    end loop;
    -- solo se entrega lo que llegó: lo encargado de cada producto no puede pasar su stock
    for v_enc in select * from public.encargos where negocio_id = v_neg and id = any (v_enc_ids) loop
      select stock into v_stock from public.productos where id = v_enc.producto_id;
      if (select sum((v_enc_cant ->> e2.id::text)::numeric) from public.encargos e2 where e2.id = any (v_enc_ids) and e2.producto_id = v_enc.producto_id) > v_stock then
        raise exception 'De "%" hay % en stock: entregá del encargo solo lo que llegó', v_enc.nombre, trim_scale(greatest(v_stock, 0)) using errcode = 'P0001';
      end if;
    end loop;
    if (select count(*) from public.encargos where negocio_id = v_neg and id = any (v_enc_ids)) <> cardinality(v_enc_ids) then
      raise exception 'Encargo no encontrado' using errcode = 'P0002';
    end if;
  end if;
  -- a nombre de quién queda lo que se entrega después: el cliente o el nombre que se escribió al cobrar
  v_ent_nombre := coalesce(nullif(left(btrim(coalesce(p_entrega ->> 'nombre', '')), 80), ''), c.nombre);
  v_ent_tel := nullif(left(btrim(coalesce(p_entrega ->> 'telefono', '')), 40), '');

  insert into public.ventas (negocio_id, numero, clave, usuario_id, turno_id, subtotal, total, cliente_id, fecha, sin_conexion)
    values (v_neg, coalesce((select max(numero) from public.ventas where negocio_id = v_neg), 0) + 1, p_clave, v_u, t.id, 0, 0, c.id, v_fecha, v_off)
    returning * into v;

  for it in select value from jsonb_array_elements(p_items) loop
    v_pid := nullif(it ->> 'producto_id', '')::bigint;
    if v_pid is not null then
      select * into p from public.productos where id = v_pid and negocio_id = v_neg for update;
      if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
      if not p.activo and not v_off then raise exception '"%" está dado de baja', p.nombre using errcode = 'P0001'; end if;
      v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
      if v_cant is null or v_cant <= 0 then raise exception 'Hay una cantidad en 0' using errcode = '22023'; end if;
      if not p.por_peso and v_cant <> trunc(v_cant) then
        raise exception 'La cantidad de "%" tiene que ser entera', p.nombre using errcode = '22023';
      end if;
      v_precio := coalesce(round(public.num(it, 'precio', 'Precio'), 2), p.precio);
      if v_precio < 0 then raise exception 'El precio de "%" no puede ser negativo', p.nombre using errcode = '22023'; end if;
      -- el precio de lista: el de ahora, o el que tenía la PC cuando se vendió sin conexión
      v_lista := p.precio;
      if v_off then v_lista := coalesce(round(public.num(it, 'lista', 'Precio de lista'), 2), p.precio); end if;
      if v_lista < 0 then raise exception 'El precio de lista de "%" no puede ser negativo', p.nombre using errcode = '22023'; end if;
      v_importe := round(v_cant * v_precio, 2);
      -- etiqueta de balanza con importe: vale ese importe si coincide con kilos × precio (redondeo de medio gramo)
      v_etiqueta := round(public.num(it, 'importe', 'Importe'), 2);
      if v_etiqueta is not null then
        if not p.por_peso then raise exception 'Solo un producto por peso puede llevar el importe de la etiqueta' using errcode = '22023'; end if;
        if abs(v_etiqueta - v_cant * v_precio) > v_precio * 0.0005 + 0.01 then
          raise exception 'El importe de la etiqueta de "%" no coincide con el peso y el precio', p.nombre using errcode = '22023';
        end if;
        v_importe := v_etiqueta;
      end if;
      if v_lista > v_precio then v_desc_ren := v_desc_ren + round((v_lista - v_precio) * v_cant, 2); end if;
      insert into public.venta_items (negocio_id, venta_id, producto_id, nombre, cantidad, precio, importe, costo, por_peso, categoria_id, precio_lista)
        values (v_neg, v.id, p.id, p.nombre, v_cant, v_precio, v_importe, p.costo, p.por_peso, p.categoria_id, v_lista)
        returning id into v_item;
      v_ids := v_ids || v_item;
      if not p.por_peso and v_etiqueta is null and v_precio = v_lista then
        v_lineas := v_lineas || jsonb_build_object('k', cardinality(v_ids), 'producto_id', p.id, 'cantidad', v_cant, 'precio', v_precio);
      end if;
      -- lo que no hay en stock y se entrega después: se cobra igual, pero del stock sale solo lo que se lleva ahora
      v_pend := round(coalesce(public.num(it, 'pendiente', 'Pendiente de entrega'), 0), 3);
      if v_pend < 0 or v_pend > v_cant then raise exception 'Lo pendiente de entrega de "%" no puede pasar lo vendido', p.nombre using errcode = '22023'; end if;
      if v_pend > 0 and v_off then raise exception 'Una venta sin conexión no puede tener entregas para después' using errcode = '22023'; end if;
      if v_pend > 0 then
        if v_ent_nombre is null then raise exception 'Falta a nombre de quién queda lo que se entrega después' using errcode = '22023'; end if;
        insert into public.entregas_pendientes (negocio_id, venta_id, venta_item_id, producto_id, nombre, cantidad, cliente_id, a_nombre, telefono, usuario_id)
          values (v_neg, v.id, v_item, p.id, p.nombre, v_pend, c.id, v_ent_nombre, v_ent_tel, v_u);
      end if;
      update public.productos set stock = stock - (v_cant - v_pend) where id = p.id;
      -- la salida queda en la ficha de stock, con la fecha de la venta (la de la PC, si se vendió sin conexión)
      if v_cant - v_pend <> 0 then
        insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, fecha, tipo, venta_id)
          values (v_neg, p.id, -(v_cant - v_pend), 'Venta #' || v.numero, v.usuario_id, v.fecha, 'venta', v.id);
      end if;
    else
      v_importe := round(public.num(it, 'importe', 'Importe'), 2);
      if v_importe is null or v_importe <= 0 then raise exception 'El importe de "Varios" tiene que ser mayor a 0' using errcode = '22023'; end if;
      insert into public.venta_items (negocio_id, venta_id, producto_id, nombre, cantidad, precio, importe)
        values (v_neg, v.id, null, coalesce(nullif(left(btrim(it ->> 'nombre'), 120), ''), 'Varios'), 1, v_importe, v_importe)
        returning id into v_item;
      v_ids := v_ids || v_item;
    end if;
    v_sub := v_sub + v_importe;
  end loop;

  -- promociones: el descuento queda en cada renglón (y su importe, rebajado)
  if v_off then
    -- sin conexión: las que calculó la PC con las promociones de ese día ([{ k, promocion_id, descuento }])
    for pp in select value from jsonb_array_elements(case when jsonb_typeof(p_sin_conexion -> 'promos') = 'array' then p_sin_conexion -> 'promos' else '[]'::jsonb end) loop
      v_pd := round(public.num(pp, 'descuento', 'Descuento de la promoción'), 2);
      continue when v_pd is null or v_pd <= 0;
      v_pk := nullif(pp ->> 'k', '')::int;
      if v_pk is null or v_pk < 1 or v_pk > cardinality(v_ids) then raise exception 'Promoción en un renglón que no existe' using errcode = '22023'; end if;
      select nombre into v_pnombre from public.promociones where id = nullif(pp ->> 'promocion_id', '')::bigint and negocio_id = v_neg;
      if not found then raise exception 'Promoción no encontrada' using errcode = 'P0002'; end if;
      update public.venta_items set promo = v_pd, importe = importe - v_pd, promocion_id = (pp ->> 'promocion_id')::bigint, promo_nombre = v_pnombre
        where id = v_ids[v_pk] and producto_id is not null and promo = 0 and importe >= v_pd;
      if not found then raise exception 'La promoción de un renglón no es válida' using errcode = '22023'; end if;
      v_promos := v_promos + v_pd;
    end loop;
  elsif jsonb_array_length(v_lineas) > 0 then
    for pp in select value from jsonb_array_elements(public.promos_venta(v_neg, v_lineas, v_fp, p_sin_promos)) loop
      v_pd := (pp ->> 'descuento')::numeric;
      continue when v_pd <= 0;
      update public.venta_items set promo = v_pd, importe = importe - v_pd, promocion_id = (pp ->> 'promocion_id')::bigint, promo_nombre = pp ->> 'nombre'
        where id = v_ids[(pp ->> 'k')::int];
      v_promos := v_promos + v_pd;
    end loop;
  end if;
  if not v_off and p_promos is not null and abs(p_promos - v_promos) > 0.005 then
    raise exception 'Las promociones cambiaron: ahora descuentan %. Revisá el total y cobrá de nuevo', v_promos using errcode = 'P0001', hint = 'promos';
  end if;
  v_sub := v_sub - v_promos;

  v_desc := least(round(coalesce(p_descuento, 0), 2), v_sub);
  if v_desc < 0 then raise exception 'El descuento no puede ser negativo' using errcode = '22023'; end if;
  v_base := v_sub - v_desc;
  v_manual := v_desc + v_desc_ren; v_alista := v_sub + v_desc_ren;
  if v_manual > 0.004 and v_alista > 0 and not public.es_admin() then
    v_pct_desc := round(v_manual / v_alista * 100, 1);
    -- el descuento del cliente (mayoristas) no necesita autorización: el tope es el mayor de los dos
    v_tope := greatest(public.tope_descuento(v_neg), coalesce(c.descuento, 0));
    if v_pct_desc > v_tope then
      if p_autorizacion is not null then v_aut := public.usar_autorizacion(p_autorizacion); end if;
      if v_aut is null then
        raise exception '%', format('El descuento es del %s%% y tu tope es %s%%: necesita la autorización del dueño', trim_scale(v_pct_desc), trim_scale(v_tope))
          using errcode = 'P0001', hint = 'autorizacion';
      end if;
    end if;
  end if;

  v_formas := public.formas_pago(v_neg);
  for pg in select value from jsonb_array_elements(p_pagos) loop
    v_b := round(coalesce(public.num(pg, 'base', 'Monto del pago'), public.num(pg, 'monto', 'Monto del pago')), 2);
    if v_b is null or v_b <= 0 then continue; end if;
    v_forma := coalesce(pg ->> 'forma', '');
    if v_off and v_forma in ('Fiado', 'Seña') then raise exception 'Una venta sin conexión no puede ser fiada' using errcode = '22023'; end if;
    if v_forma not in ('Fiado', 'Seña') and not (v_forma = any (v_formas)) then raise exception 'Forma de pago inválida' using errcode = '22023'; end if;
    if v_forma = 'Fiado' and c.id is null then raise exception 'Para fiar hay que elegir el cliente' using errcode = '22023'; end if;
    v_pct := case when v_forma = 'Seña' then 0 else public.pct_recargo(v_neg, v_forma) end;
    v_rec := case when v_pct > 0 then round(v_b * v_pct / 100, 0) else 0 end;
    insert into public.venta_pagos (negocio_id, venta_id, forma, monto, recargo, pct_recargo) values (v_neg, v.id, v_forma, v_b + v_rec, v_rec, v_pct);
    if v_forma = 'Fiado' then
      v_fiado := v_fiado + v_b + v_rec;
      insert into public.cc (negocio_id, cliente_id, tipo, monto, concepto, venta_id, usuario_id, turno_id)
        values (v_neg, c.id, 'cargo', v_b + v_rec, 'Compra #' || v.numero, v.id, v_u, t.id);
    elsif v_forma = 'Seña' then
      v_sena := v_sena + v_b;   -- ya entró a la caja cuando se dejó la seña
    else
      insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, venta_id, fecha)
        values (v_neg, t.id, v_u, 'ingreso', 'Venta #' || v.numero, v_b + v_rec, v_forma, v.id, v_fecha);
    end if;
    v_bases := v_bases + v_b; v_recargo := v_recargo + v_rec;
  end loop;
  if abs(v_bases - v_base) > 0.005 then
    raise exception 'Los pagos (%) no suman el total (%)', v_bases, v_base using errcode = '22023';
  end if;
  if v_sena > v_sena_disp + 0.005 then
    raise exception 'La seña que se usa (%) pasa la de los encargos (%)', v_sena, v_sena_disp using errcode = '22023';
  end if;
  -- lo entregado de cada encargo, y la seña usada repartida del encargo más viejo al más nuevo
  v_resto_sena := v_sena;
  for v_enc in select * from public.encargos where negocio_id = v_neg and id = any (v_enc_ids) order by id loop
    v_ec := (v_enc_cant ->> v_enc.id::text)::numeric;
    v_us := least(v_resto_sena, v_enc.sena - v_enc.sena_usada);
    v_resto_sena := v_resto_sena - v_us;
    insert into public.encargo_entregas (negocio_id, encargo_id, venta_id, cantidad, sena) values (v_neg, v_enc.id, v.id, v_ec, v_us);
    update public.encargos set entregado = entregado + v_ec, sena_usada = sena_usada + v_us, venta_id = v.id,
        estado = case when entregado + v_ec >= cantidad then 'entregado' else 'pendiente' end,
        cerrado = case when entregado + v_ec >= cantidad then now() end, cerrado_por = case when entregado + v_ec >= cantidad then v_u end
      where id = v_enc.id;
  end loop;
  if v_fiado > 0 and c.limite > 0 and not coalesce(p_forzar_limite, false) then
    v_saldo := public.saldo_cliente(c.id);
    if v_saldo > c.limite then
      raise exception '% pasaría su límite de fiado (%): quedaría debiendo %', c.nombre, c.limite, v_saldo using errcode = 'P0001', hint = 'limite';
    end if;
  end if;

  -- envases (módulo envases): lo que dejó y retiró en esta venta, del cliente de la venta (o sin cliente: solo canje o venta del
  -- envase). El depósito o la venta del envase se cobran con la venta: vienen como renglones "Varios" marcados envase: true, y
  -- tienen que sumar lo mismo que calcula la base. La devolución de un depósito sale de la caja (efectivo).
  if jsonb_typeof(p_envases) = 'array' and jsonb_array_length(p_envases) > 0 then
    perform public.requiere_modulo('envases');
    for pp in select value from jsonb_array_elements(p_envases) loop
      v_env := v_env + greatest(coalesce((public.envases_mover(pp || jsonb_build_object('cliente_id', c.id), v.id, v_fecha, t.id) ->> 'importe')::numeric, 0), 0);
    end loop;
  end if;
  select coalesce(sum(round(public.num(x, 'importe', 'Importe'), 2)), 0) into v_env_items
    from jsonb_array_elements(p_items) x where coalesce((x ->> 'envase')::boolean, false) and coalesce(x ->> 'producto_id', '') = '';
  if abs(v_env - v_env_items) > 0.005 then
    raise exception 'Lo que se cobra por envases (%) no coincide con lo que corresponde (%)', v_env_items, v_env using errcode = '22023';
  end if;

  update public.ventas set subtotal = v_sub, descuento = v_desc, descuento_renglones = v_desc_ren, descuento_promos = v_promos, recargo = v_recargo,
      total = v_base + v_recargo, autorizo_id = v_aut, paga_con = case when p_paga_con > 0 then round(p_paga_con, 2) end
    where id = v.id;
  return public.venta_json(v.id);
end;
$$;

-- Reparto: los precios de lo que se le lleva al cliente, con su descuento
create or replace function public.pedido_fijo_json(p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', f.cantidad, 'precio', public.precio_cliente(p.precio, p_cliente_id),
      'activo', p.activo) order by p.nombre), '[]'::jsonb)
    from public.pedidos_fijos f join public.productos p on p.id = f.producto_id where f.cliente_id = p_cliente_id;
$$;

create or replace function public.pedido_para_parada(p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', f.cantidad, 'precio', public.precio_cliente(p.precio, p_cliente_id)) order by p.nombre), '[]'::jsonb)
    from public.pedidos_fijos f join public.productos p on p.id = f.producto_id where f.cliente_id = p_cliente_id and p.activo;
$$;

create or replace function public.pedido_de_parada(p_salida_id bigint, p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  with lineas as (
    select f.producto_id, f.cantidad from public.pedidos_fijos f
      join public.salidas s on s.id = p_salida_id
      join public.recorrido_clientes rc on rc.recorrido_id = s.recorrido_id and rc.cliente_id = f.cliente_id
      where f.cliente_id = p_cliente_id
    union all
    select (x ->> 'producto_id')::bigint, (x ->> 'cantidad')::numeric
      from public.pedidos_reparto pr, jsonb_array_elements(pr.items) x
      where pr.salida_id = p_salida_id and pr.cliente_id = p_cliente_id and pr.estado = 'en_salida'
  )
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', l.cant, 'precio', public.precio_cliente(p.precio, p_cliente_id)) order by p.nombre), '[]'::jsonb)
    from (select producto_id, sum(cantidad) cant from lineas group by producto_id) l
    join public.productos p on p.id = l.producto_id where p.activo;
$$;

-- La salida: como antes, con el descuento de cada cliente (para lo que se agrega en la entrega)
create or replace function public.salida(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); s public.salidas;
begin
  perform public.requiere_modulo('reparto');
  select * into s from public.salidas where id = p_id and negocio_id = v_neg;
  if not found then raise exception 'Salida no encontrada' using errcode = 'P0002'; end if;
  return jsonb_build_object('id', s.id, 'fecha', s.fecha, 'estado', s.estado, 'recorrido_id', s.recorrido_id,
    'recorrido', (select nombre from public.recorridos where id = s.recorrido_id),
    'repartidor_id', s.repartidor_id, 'repartidor', public.nombre_usuario(s.repartidor_id),
    'rendida', s.rendida, 'efectivo_contado', s.efectivo_contado, 'notas', s.notas,
    'paradas', coalesce((select jsonb_agg(jsonb_build_object('id', pa.id, 'orden', pa.orden, 'estado', pa.estado,
        'cliente_id', c.id, 'cliente', c.nombre, 'direccion', c.direccion, 'lat', c.lat, 'lng', c.lng,
        'marcada_lat', pa.marcada_lat, 'marcada_lng', pa.marcada_lng, 'marcada_precision', pa.marcada_precision, 'telefono', c.telefono, 'notas_cliente', c.notas,
        'pedido', pa.pedido, 'items', pa.items, 'envases', pa.envases, 'efectivo', pa.efectivo, 'transferencia', pa.transferencia,
        'importe', public.importe_parada(pa.items), 'nota', pa.nota, 'marcada', pa.marcada, 'venta_id', pa.venta_id,
        'saldo', public.saldo_cliente(c.id), 'descuento', c.descuento,
        'pedidos', (select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'nota', pr.nota,
            'items', (select coalesce(jsonb_agg(jsonb_build_object('nombre', p.nombre, 'cantidad', (x ->> 'cantidad')::numeric)), '[]'::jsonb)
              from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint))), '[]'::jsonb)
          from public.pedidos_reparto pr where pr.salida_id = s.id and pr.cliente_id = c.id and pr.estado in ('en_salida', 'entregado')))
        order by pa.orden, pa.id)
      from public.salida_paradas pa join public.clientes c on c.id = pa.cliente_id where pa.salida_id = s.id), '[]'::jsonb),
    'carga', coalesce((select jsonb_agg(jsonb_build_object('producto_id', q.pid, 'nombre', q.nombre, 'cantidad', q.cant) order by q.nombre)
      from (select (x ->> 'producto_id')::bigint pid, max(x ->> 'nombre') nombre, sum((x ->> 'cantidad')::numeric) cant
        from public.salida_paradas pa, jsonb_array_elements(pa.pedido) x where pa.salida_id = s.id group by 1) q), '[]'::jsonb),
    'totales', (select jsonb_build_object('paradas', count(*), 'pendientes', count(*) filter (where estado = 'pendiente'),
        'entregadas', count(*) filter (where estado = 'entregado'), 'efectivo', coalesce(sum(efectivo), 0),
        'transferencia', coalesce(sum(transferencia), 0),
        'vendido', coalesce(sum(public.importe_parada(items)) filter (where estado = 'entregado'), 0))
      from public.salida_paradas where salida_id = s.id));
end;
$$;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 71, 'hora', now());
$$;
