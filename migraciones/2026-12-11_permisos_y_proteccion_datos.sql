-- ═══════════════════════════════════════════════════════════════════════════
-- Bio-centralis · 11-dic-2026 · Permisos al día + protección de datos
-- ═══════════════════════════════════════════════════════════════════════════
-- Esta migración NO está aplicada. Se aplica en producción solo cuando Marco
-- dé el sí. Todo va dentro de una transacción: si algo falla, no cambia nada.
--
-- Qué hace (cada bloque explica el "por qué" para que se entienda):
--   1. Permisos: agrega a la tabla "permisos" los datos que faltaban
--      (número, autoridad, estado, de dónde salió el dato, etc.).
--   2. Carga los permisos encontrados el 11-dic-2026, cada uno con su fuente.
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
-- 2. CARGA de permisos encontrados (11-dic-2026)
-- ───────────────────────────────────────────────────────────────────────────
-- Regla: si una fecha no se pudo confirmar en un documento, se deja vacía y el
-- estatus queda 'sin_confirmar' o 'en_tramite'. No se inventa ninguna fecha.
-- "on conflict do nothing" = si ya existe ese número, no lo duplica.
insert into public.permisos
  (descripcion, tipo, numero, autoridad, jurisdiccion, alcance, emision, vigencia,
   es_de_tercero, estatus, obligaciones, fuente, notas)
values
  ('Registro de prestador de servicios de recolección y traslado de RSU y RME (Edomex)',
   'Ambiental (estatal)', 'PRES/20201130/1529/3265/2023',
   'Secretaría del Medio Ambiente del Edomex · Dirección General de Manejo Integral de Residuos',
   'Estado de México', 'Recolección y traslado de RSU y RME. No ampara acopio ni almacenamiento temporal.',
   date '2023-03-03', date '2025-03-03', false, 'en_tramite',
   'Informe anual de kilos por residuo (portal SIREM). Revalidar 15 días naturales antes de vencer. Avisar altas/bajas de vehículos.',
   'Oficio 22100006L/3265/PS/2023 del 3-mar-2023 (Drive: "Registro SMAEM 2023-2025.pdf").',
   'La vigencia del oficio terminó el 3-mar-2025. No se encontró el oficio de revalidación; en nov-2026 se tramitaba una modificación en SIREM (bajas BAK-01, BAK-13, BAK-17). Confirmar folio y nueva vigencia.'),

  ('Autorización de transporte de RSU y RME (Hidalgo)',
   'Ambiental (estatal)', 'SEMARNATH/IA-TRME-009/2023',
   'SEMARNATH (Secretaría de Medio Ambiente y Recursos Naturales de Hidalgo)',
   'Hidalgo', 'Transporte de residuos sólidos urbanos y de manejo especial.',
   date '2023-02-09', null, false, 'en_tramite',
   'Bitácoras y reportes semestrales en enero y julio (condicionante XIV).',
   'Proyecto "PERMISO HIDALGO" (refrendo preparado abr-may 2026).',
   'Vigencia de 1 año desde el 9-feb-2023. Refrendo preparado en 2026 (entran BAK-25 y BAK-31, salen BAK-11 y BAK-12); SEMARNATH pidió 4 bitácoras pendientes 2024-2025. No se sabe si ya resolvieron el refrendo.'),

  ('Registro y autorización para el manejo integral de residuos de competencia local (RAMIR, CDMX)',
   'Ambiental (estatal)', 'RA-BIO-02-17.07-01/2021.001',
   'SEDEMA CDMX · Dirección General de Evaluación de Impacto y Regulación Ambiental',
   'Ciudad de México', 'Recolección y transporte de residuos de manejo especial (RAMIR).',
   null, null, false, 'sin_confirmar',
   'Informe semestral a SEDEMA (el de may-2025 a mar-2026 se entregó con carta del 9-abr-2026).',
   'Número tomado del Excel "CANTIDADES SEMESTRAL RAMIR NOV 2022-ABR 2023" (Drive) y del informe semestral 2026.',
   'Fechas de emisión y vencimiento sin confirmar: el PDF "RAMIR 2025-2026 completo" está escaneado y no se pudo leer.'),

  ('Concentradora de Residuos Mexicana · centro integral de residuos (destino)',
   'Ambiental (destino de residuos)', 'SMAGEM/DGMIR/002/002/2018',
   'Secretaría del Medio Ambiente del Edomex', 'Estado de México',
   'Sitio autorizado donde se descargan residuos (Ixtapaluca).',
   date '2025-12-09', date '2026-12-09', true, 'vencido',
   'Pedir su autorización renovada: el registro de Edomex exige llevar residuos solo a sitios autorizados.',
   'Copia de su autorización citada en la solicitud de refrendo de Hidalgo.',
   'Permiso del proveedor, no de BIOAMBIENTALISTIK. Venció el 9-dic-2026 según la copia que tenemos.'),

  ('Plastic Trade · registro de manejo de residuos (destino, Hidalgo)',
   'Ambiental (destino de residuos)', 'SEMARNATH/DGCC/DMIR/016/2026',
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
