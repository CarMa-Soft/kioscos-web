-- "Fiado" pasa a llamarse "Cuenta corriente" en lo que se ve. La forma de pago guardada sigue siendo 'Fiado' (en las ventas,
-- la cola sin conexión, los recargos, las formas que se facturan y las promociones): la app la muestra como "Cuenta corriente".
-- Acá cambia el único texto que la base guarda con la palabra: el movimiento de caja al cobrarle a un cliente.
-- (Los mensajes de error con "fiado" los traduce la app al mostrarlos: traducir() en base.js.)

-- Cobrar (el cliente paga): igual que antes; el movimiento de caja dice "Cobro cuenta corriente — <cliente>"
create or replace function public.cobrar_cliente(p_cliente_id bigint, p_monto numeric, p_forma text, p_concepto text default null,
  p_aplicaciones jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); c public.clientes; t public.turnos; v_cc bigint;
begin
  perform 1 from public.negocios where id = v_neg for update;
  c := public.requiere_cliente(p_cliente_id);
  if coalesce(p_monto, 0) <= 0 then raise exception 'El monto tiene que ser mayor a 0' using errcode = '22023'; end if;
  if not (coalesce(p_forma, '') = any (public.formas_pago(v_neg))) then raise exception 'Forma de pago inválida' using errcode = '22023'; end if;
  t := public.requiere_turno();
  insert into public.cc (negocio_id, cliente_id, tipo, monto, concepto, forma, usuario_id, turno_id)
    values (v_neg, c.id, 'pago', -round(p_monto, 2), coalesce(nullif(left(btrim(p_concepto), 120), ''), 'Pago'), p_forma, v_u, t.id)
    returning id into v_cc;
  if p_aplicaciones is null then perform public.aplicar_automatico_cli(c.id, v_u);
  else perform public.aplicar_lista_cli(v_neg, c.id, p_aplicaciones, v_cc, v_u); end if;
  insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, cc_id)
    values (v_neg, t.id, v_u, 'ingreso', 'Cobro cuenta corriente — ' || c.nombre, round(p_monto, 2), p_forma, v_cc);
  return jsonb_build_object('saldo', public.saldo_cliente(c.id));
end;
$$;

-- Los cobros ya registrados, con el nombre nuevo (es solo el texto del movimiento: nada lo busca por ese texto)
update public.caja set concepto = 'Cobro cuenta corriente — ' || substr(concepto, length('Cobro fiado — ') + 1)
  where concepto like 'Cobro fiado — %';

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 69, 'hora', now());
$$;
