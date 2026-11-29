-- Factura electrónica: existe el módulo factura_electronica. No se lo pone a ningún negocio (lo prende CarMa-Soft).
alter table public.negocios drop constraint negocios_modulos_check;
alter table public.negocios add constraint negocios_modulos_check
  check (modulos <@ array['reparto', 'envases', 'balanza', 'catalogo_general', 'encargos', 'factura_electronica']::text[]);
