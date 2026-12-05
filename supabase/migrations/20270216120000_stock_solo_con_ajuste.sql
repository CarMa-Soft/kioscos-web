-- =====================================================================
-- El stock de un producto ya cargado no se cambia desde su ficha (guardar_producto): se ajusta con "Ajustar stock"
-- (ajustar_stock, con el motivo), así cada cambio queda en la ficha de stock con su motivo. Al crearlo, el stock
-- sigue siendo el "Stock inicial". Guardar la ficha con el mismo stock (o sin él) se puede.
-- =====================================================================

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
begin
  if v_nombre = '' then raise exception 'Falta el nombre' using errcode = '22023'; end if;
  if v_codigo is not null and v_codigo ~ '\s' then raise exception 'El código no puede tener espacios' using errcode = '22023'; end if;
  if v_plu is not null and v_plu !~ '^\d{1,6}$' then raise exception 'El código de balanza tiene que ser de 1 a 6 números' using errcode = '22023'; end if;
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
    insert into public.productos (negocio_id, nombre, codigo, categoria_id, costo, precio, stock, stock_min, por_peso, plu, favorito, marca, contenido, unidad)
    values (v_neg, v_nombre, v_codigo, v_cat,
      coalesce(round(public.num(p, 'costo', 'Costo'), 2), 0), coalesce(round(public.num(p, 'precio', 'Precio'), 2), 0),
      coalesce(v_stock, 0), coalesce(round(public.num(p, 'stock_min', 'Stock mínimo'), 3), 0),
      coalesce((p ->> 'por_peso')::boolean, false), v_plu, coalesce((p ->> 'favorito')::boolean, false), v_marca, v_cont.contenido, v_cont.unidad)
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
        a_revisar = false   -- el dueño lo revisó y lo guardó desde la ficha
      where id = v_id returning * into r;
  end if;
  return public.producto_json(r, true);
end;
$$;
