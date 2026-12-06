-- Vender: un código leído que no está se le puede agregar a un producto que ya está (cambió el envase), también el empleado.
-- agregar_codigo (Productos, Compras, Entradas y salidas) sigue siendo solo del dueño; esta es la de la caja, con las
-- mismas reglas: un código por producto en todo el negocio, sin espacios, hasta 40 caracteres. Si el producto no tiene
-- código, queda como el principal.
create or replace function public.agregar_codigo_caja(p_producto_id bigint, p_codigo text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare r public.productos; v_cod text := btrim(coalesce(p_codigo, '')); v_otro text;
begin
  perform public.requiere_usuario();
  r := public.requiere_producto(p_producto_id);
  if v_cod !~ '^\S{1,40}$' then raise exception 'El código tiene que tener entre 1 y 40 caracteres, sin espacios' using errcode = '22023'; end if;
  if lower(coalesce(r.codigo, '')) = lower(v_cod) or exists (select 1 from public.producto_codigos where producto_id = r.id and lower(codigo) = lower(v_cod)) then
    raise exception 'Ese código ya es de "%"', r.nombre using errcode = '23505';
  end if;
  v_otro := public.codigo_usado_por(r.negocio_id, v_cod, r.id);
  if v_otro is not null then raise exception 'El código % ya lo tiene "%"', v_cod, v_otro using errcode = '23505'; end if;
  if coalesce(r.codigo, '') = '' then
    update public.productos set codigo = v_cod where id = r.id returning * into r;
  else
    insert into public.producto_codigos (negocio_id, producto_id, codigo) values (r.negocio_id, r.id, v_cod);
    update public.productos set actualizado = now() where id = r.id returning * into r;   -- para que el catálogo del navegador se entere
  end if;
  return public.producto_json(r, false);   -- sin costo: lo puede pedir el empleado
end;
$$;
revoke all on function public.agregar_codigo_caja(bigint, text) from public, anon, authenticated;
grant execute on function public.agregar_codigo_caja(bigint, text) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 68, 'hora', now());
$$;
