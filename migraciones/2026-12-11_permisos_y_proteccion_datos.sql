-- ═══════════════════════════════════════════════════════════════════════════
-- Bio-centralis · 11-dic-2026 · Permisos al día + protección de datos
-- ═══════════════════════════════════════════════════════════════════════════
-- Esta migración NO está aplicada. Se aplica en producción solo cuando Marco
-- dé el sí. Todo va dentro de una transacción: si algo falla, no cambia nada.
--
-- Qué hace (cada bloque explica el "por qué" para que se entienda):
--   1. Permisos: agrega a la tabla "permisos" los datos que faltaban
--      (número, autoridad, estado, de dónde salió el dato, etc.).
--   2. Completa los 7 permisos que ya están en la base (cargados el 18-dic)
--      con su número, autoridad y estatus, y agrega el único que faltaba.
--   3. Respaldo completo: el botón de Dirección ahora respalda TODAS las tablas
--      (antes faltaban órdenes, combustible, monitoreo, finanzas, SHE, rutas...).
--   4. Colaboradores: solo Dirección puede borrar uno. Los demás deben darlo de
--      baja (estatus 'baja'), porque borrar arrastra sus asistencias y contratos.
--   5. Evita duplicados de CURP, RFC y placas reales.
--   6. Pone límite de tamaño y tipo a los buckets "disposicion" y "equipos".
--   7. Función de solo lectura "revision_integridad_datos()" para la revisión
--      diaria de las 5:00 am: cuenta problemas sin cambiar nada.
-- ═══════════════════════════════════════════════════════════════════════════

begin;

-- ───────────────────────────────────────────────────────────────────────────
-- 1. PERMISOS: columnas nuevas
-- ───────────────────────────────────────────────────────────────────────────
-- Antes la tabla solo guardaba nombre (descripcion), tipo y vigencia.
-- "add column if not exists" no borra nada y se puede correr dos veces.
alter table public.permisos
  add column if not exists numero        text,     -- folio / número oficial del permiso
  add column if not exists autoridad     text,     -- quién lo emite (SEDEMA, SEMARNATH, SMA Edomex...)
  add column if not exists jurisdiccion  text,     -- estado o ámbito (CDMX, Hidalgo, Edomex, Federal)
  add column if not exists alcance       text,     -- qué ampara (recolección y traslado RSU/RME, etc.)
  add column if not exists titular       text default 'BIOAMBIENTALISTIK SA DE CV',
  add column if not exists es_de_tercero boolean not null default false, -- true = permiso de un proveedor/destino, no nuestro
  add column if not exists estatus       text not null default 'sin_confirmar',
  add column if not exists obligaciones  text,     -- reportes que pide (semestral, anual...) y cuándo
  add column if not exists fuente        text,     -- de dónde salió cada dato (documento, chat, correo)
  add column if not exists notas         text,
  add column if not exists updated_at    timestamptz not null default now(),
  add column if not exists updated_by    uuid;

-- El estatus solo puede tomar estos valores, para que la app y la revisión
-- diaria sepan leerlo siempre igual.
do $$ begin
  alter table public.permisos add constraint permisos_estatus_chk
    check (estatus in ('vigente','por_vencer','vencido','en_tramite','sin_confirmar'));
exception when duplicate_object then null; end $$;

-- Un mismo número de permiso no se puede cargar dos veces.
create unique index if not exists permisos_numero_unico
  on public.permisos (upper(trim(numero))) where numero is not null and trim(numero) <> '';

-- Cada vez que alguien edita un permiso, se guarda cuándo y quién.
create or replace function public.permisos_tocar_updated()
returns trigger language plpgsql set search_path = public as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end $$;
drop trigger if exists permisos_updated_trg on public.permisos;
create trigger permisos_updated_trg before update on public.permisos
  for each row execute function public.permisos_tocar_updated();

-- ───────────────────────────────────────────────────────────────────────────
-- 2. COMPLETAR los permisos que ya están en la base (actualizado 18-dic-2026)
-- ───────────────────────────────────────────────────────────────────────────
-- El 18-dic se cargaron 7 permisos directo en la base, con datos de SharePoint
-- (más nuevos que los que yo tenía el 11-dic: por ejemplo el SIREM Edomex ya es
-- el 2025-2027 y el RAMIR es la renovación 2025). Para no duplicarlos ni
-- contradecirlos, esta sección YA NO los vuelve a insertar: solo llena las
-- columnas nuevas (número, autoridad, estatus, etc.) de esas mismas filas.
-- "and numero is null" = si alguien ya llenó el número a mano, no se toca.
-- 19-dic: el estatus YA NO va escrito a mano. Se calcula con la vigencia que
-- tenga la fila el día que se aplique: así, si alguien renueva un permiso antes
-- (p. ej. si se registra la renovación de la Concentradora), sale "vigente".
--   sin vigencia → sin_confirmar · ya vencida → vencido (o en_tramite si hay
--   renovación ingresada) · vence en 60 días o menos → por_vencer · si no → vigente.
-- Esta sección no toca emisión, vigencia ni descripción: esas se quedan como estén.
update public.permisos p set
  numero = v.numero, autoridad = v.autoridad, jurisdiccion = v.jurisdiccion,
  es_de_tercero = v.tercero,
  estatus = case
    when p.vigencia is null then 'sin_confirmar'
    when p.vigencia < current_date then case when v.renovacion_ingresada then 'en_tramite' else 'vencido' end
    when p.vigencia <= current_date + 60 then 'por_vencer'
    else 'vigente' end,
  fuente = 'SharePoint (cargado el 18-dic-2026)'
from (values
  ('5858b533-2703-4c40-8ef7-bc849f171589'::uuid, 'PRES/20201130/1529/5097/2025',
   'Secretaría del Medio Ambiente del Edomex', 'Estado de México', false, false),
  ('b639c1d1-8377-4584-9669-b1cf8db0db07'::uuid, 'SEMARNATH/IA-TRME-009/2023',
   'SEMARNATH', 'Hidalgo', false, false),   -- refrendo sin resolución a la vista
  ('b042a31a-4f50-4668-bbc6-aeeca264be92'::uuid, 'RA-BIO-01-07-01/2025',
   'SEDEMA CDMX', 'Ciudad de México', false, true), -- renovación ingresada 16-oct-2026
  ('9311482c-2a71-44b0-b70a-8e9afe58d738'::uuid, 'AR173920/2025',
   'STPS', 'Federal', false, false),
  ('ccf4e2b1-8531-486e-9ac4-f2de3c054814'::uuid, 'RSU/2026-034',
   'SOBSE CDMX', 'Ciudad de México', false, false),
  ('58579e9e-85b8-4f17-9e00-6a28cb0f8076'::uuid, 'CDMX-SOBSE-SSU-DGSUS-DTDFRSU/2026-0614',
   'SOBSE CDMX', 'Ciudad de México', false, false),
  ('97812b70-01a2-41e5-a9b5-d34500e6a79a'::uuid, 'SMAGEM/DGMIR/002/002/2018',
   'Secretaría del Medio Ambiente del Edomex', 'Estado de México', true, false) -- permiso del proveedor
) as v(id, numero, autoridad, jurisdiccion, tercero, renovacion_ingresada)
where p.id = v.id and p.numero is null;

-- Único permiso de mi lista del 11-dic que NO está entre los 7: Plastic Trade.
-- "on conflict do nothing" = si ya existe ese número, no lo duplica.
insert into public.permisos
  (descripcion, tipo, numero, autoridad, jurisdiccion, alcance, emision, vigencia,
   es_de_tercero, estatus, obligaciones, fuente, notas)
values
  -- Mismo orden que las 7 filas del 18-dic: "tipo" es el nombre que se ve en la
  -- lista y "descripcion" el detalle.
  ('Registro de manejo de residuos del sitio destino (Hidalgo). Documento del proveedor.',
   'Sitio de disposición: Plastic Trade', 'SEMARNATH/DGCC/DMIR/016/2026',
   'SEMARNATH', 'Hidalgo', 'Sitio que recibe residuos en Hidalgo.',
   null, null, true, 'sin_confirmar',
   'Tener copia vigente de su autorización.',
   'Documentos del proyecto "PERMISO HIDALGO" (resolución SEMARNATH/IA-TRME-003/2026 del 27-ene-2026).',
   'Permiso del proveedor. Fecha de vencimiento no confirmada.')
on conflict do nothing;

-- ───────────────────────────────────────────────────────────────────────────
-- 3. RESPALDO COMPLETO: todas las tablas
-- ───────────────────────────────────────────────────────────────────────────
-- Antes la función tenía una lista fija de 23 tablas. Con cada módulo nuevo la
-- lista se quedaba atrás y el respaldo salía incompleto (sin órdenes, combustible,
-- monitoreo, finanzas, SHE, rutas...). Ahora recorre TODAS las tablas del
-- esquema public, así que cualquier tabla nueva entra sola.
-- Excepciones a propósito: tablas con códigos o intentos de acceso que no deben
-- salir en un archivo descargado (si alguien obtiene el respaldo, no obtiene
-- llaves para entrar).
create or replace function public.exportar_respaldo_completo()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t record;
  salida jsonb := jsonb_build_object('exportado_en', now(), 'version', 2);
  filas jsonb;
  excluir text[] := array['reset_password','chk_pins','chk_intentos','cuenta_reclamos',
                          'reclamo_intentos','vinculacion_intentos'];
  omitidas text[] := '{}';
begin
  if is_direccion() is not true then
    raise exception 'No autorizado: solo Dirección puede exportar respaldos';
  end if;
  for t in
    select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' and c.relname <> all(excluir)
    order by c.relname
  loop
    -- 16-dic: Conciliación MeLi es un módulo que SOLO se abre por permiso por
    -- persona, incluso para Dirección (decisión de Marco del 15-dic). El respaldo
    -- corre con permisos de servidor, así que sin este filtro sacaría esas tablas
    -- a quien no tiene el permiso. Solo entran si quien exporta tiene lectura.
    if t.relname like 'conciliacion\_meli\_%' and tiene_permiso_modulo('conciliacion_meli','lectura') is not true then
      omitidas := omitidas || t.relname;
      continue;
    end if;
    execute format('select coalesce(jsonb_agg(x), ''[]''::jsonb) from public.%I x', t.relname) into filas;
    salida := salida || jsonb_build_object(t.relname, filas);
  end loop;
  -- Nota 18-dic: los Reportes de Monitoreo (17-dic) sí entran completos, porque
  -- Dirección ya los ve todos por diseño; no hace falta filtrarlos.
  -- Deja dicho en el archivo qué tablas se omitieron por falta de permiso.
  salida := salida || jsonb_build_object('tablas_omitidas_sin_permiso', to_jsonb(omitidas));
  -- Lista de archivos guardados en Storage (no el archivo, solo dónde está),
  -- para saber qué faltaría si se perdiera el almacenamiento.
  salida := salida || jsonb_build_object('storage_inventario',
    (select coalesce(jsonb_agg(jsonb_build_object('bucket', bucket_id, 'ruta', name,
        'bytes', (metadata->>'size')::bigint, 'creado', created_at)), '[]'::jsonb)
     from storage.objects));
  return salida;
end $$;
revoke all on function public.exportar_respaldo_completo() from public, anon;
grant execute on function public.exportar_respaldo_completo() to authenticated;

-- ───────────────────────────────────────────────────────────────────────────
-- 4. COLABORADORES: borrar solo Dirección
-- ───────────────────────────────────────────────────────────────────────────
-- Borrar un colaborador borra en cascada sus asistencias, contratos, actas,
-- datos bancarios, vacaciones y exámenes. Hoy RH, supervisores y administración
-- pueden hacerlo. Con este candado, si no eres Dirección la base responde con
-- un mensaje claro y pide usar la baja (que guarda el historial).
-- auth.uid() vacío = procesos internos del servidor; a esos no se les bloquea.
-- Nota 16-dic: la migración no redefine current_role_app() ni
-- tiene_permiso_modulo() (optimizadas el 15-dic con (select auth.uid())), así
-- que esa corrección de velocidad se conserva tal cual.
-- Nota 15-dic: el 14-dic se agregó el permiso extra por persona ('personal').
-- Ese permiso deja ver, crear y editar colaboradores, pero NO borrar: este
-- candado aplica igual a quien lo tenga. La migración no cambia ninguna regla
-- (política RLS) de colaboradores ni de permisos; solo agrega este candado.
create or replace function public.colaborador_borrar_guard()
returns trigger language plpgsql set search_path = public as $$
begin
  if auth.uid() is not null and is_direccion() is not true then
    raise exception 'Para quitar a un colaborador usa "Dar de baja". Borrarlo elimina su historial (asistencias, contratos). Solo Dirección puede borrar.';
  end if;
  return old;
end $$;
drop trigger if exists colaborador_borrar_guard_trg on public.colaboradores;
create trigger colaborador_borrar_guard_trg before delete on public.colaboradores
  for each row execute function public.colaborador_borrar_guard();

-- ───────────────────────────────────────────────────────────────────────────
-- 5. SIN DUPLICADOS: CURP, RFC y placas reales
-- ───────────────────────────────────────────────────────────────────────────
-- Al 11-dic-2026 no hay CURP ni RFC repetidos, así que estos índices entran sin
-- problema. Vacíos se permiten (43 colaboradores aún no tienen CURP).
create unique index if not exists colaboradores_curp_unica
  on public.colaboradores (upper(trim(curp))) where coalesce(trim(curp),'') <> '';
create unique index if not exists colaboradores_rfc_unico
  on public.colaboradores (upper(trim(rfc))) where coalesce(trim(rfc),'') <> '';
-- Placas: solo las que parecen placa real (5 o más letras/números). Así "P/P"
-- (placa pendiente) y "----" se pueden repetir mientras llega la placa.
create unique index if not exists unidades_placa_real_unica
  on public.unidades (upper(regexp_replace(placas, '[^A-Za-z0-9]', '', 'g')))
  where regexp_replace(coalesce(placas,''), '[^A-Za-z0-9]', '', 'g') ~ '^[A-Za-z0-9]{5,}$';

-- ───────────────────────────────────────────────────────────────────────────
-- 6. BUCKETS sin límite
-- ───────────────────────────────────────────────────────────────────────────
-- "disposicion" y "equipos" aceptaban cualquier tamaño y cualquier tipo de
-- archivo. Se igualan a los demás: 20 MB, solo PDF e imágenes.
update storage.buckets
   set file_size_limit = 20971520,
       allowed_mime_types = array['application/pdf','image/jpeg','image/png','image/webp']
 where id in ('disposicion','equipos');

-- ───────────────────────────────────────────────────────────────────────────
-- 7. REVISIÓN DIARIA (solo lectura)
-- ───────────────────────────────────────────────────────────────────────────
-- La revisión de las 5:00 am (después de Samsara, 4:00 am) puede llamar esta
-- función. Solo cuenta; no cambia nada. Solo Dirección (o el servidor) la usa.
create or replace function public.revision_integridad_datos()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and is_direccion() is not true then
    raise exception 'No autorizado';
  end if;
  return jsonb_build_object(
    'revisado_en', now(),
    'permisos_vencidos', (select coalesce(jsonb_agg(jsonb_build_object('numero',numero,'nombre',descripcion,'vigencia',vigencia,'tercero',es_de_tercero)),'[]')
                          from permisos where vigencia < current_date),
    'permisos_por_vencer_60d', (select coalesce(jsonb_agg(jsonb_build_object('numero',numero,'nombre',descripcion,'vigencia',vigencia)),'[]')
                          from permisos where vigencia between current_date and current_date + 60),
    'permisos_sin_fecha', (select count(*) from permisos where vigencia is null),
    'samsara_ultima_corrida', (select jsonb_build_object('en',corrida_en,'ok',ok,'hallazgos',hallazgos_creados,'errores',errores)
                          from monitoreo_samsara_sync_runs order by corrida_en desc limit 1),
    'samsara_corrio_hoy', exists(select 1 from monitoreo_samsara_sync_runs
                          where ok and corrida_en >= (date_trunc('day', now() at time zone 'America/Mexico_City') at time zone 'America/Mexico_City')),
    'documentos_huerfanos', (select count(*) from documentos d where d.entidad_tipo = 'colaborador'
                          and not exists (select 1 from colaboradores c where c.id::text = d.entidad_id::text)),
    'documentos_vencidos', (select count(*) from documentos where vigencia < current_date),
    'colaboradores_activos_sin_curp', (select count(*) from colaboradores where estatus = 'activo' and coalesce(trim(curp),'') = ''),
    'ordenes_sin_cliente', (select count(*) from ordenes_servicio where cliente_id is null),
    'ultimo_respaldo', (select max(created_at) from auditoria where tipo ilike '%respaldo%' or descripcion ilike '%respaldo%')
  );
end $$;
revoke all on function public.revision_integridad_datos() from public, anon;
grant execute on function public.revision_integridad_datos() to authenticated;

commit;
