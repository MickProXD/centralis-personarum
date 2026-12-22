-- =====================================================================
-- Bio-centralis · Endurecimiento de seguridad · 10-dic-2026
-- Proyecto Supabase: Bioambientalistik
--
-- QUÉ ES: un lote de cambios a la base de datos que cierra los huecos
-- encontrados en la revisión del 10-dic (y los del 18-dic, secciones 7 y 8;
-- el hueco de la sección 7 ya lo cerró Marco el 21-dic, queda refuerzo).
-- NO cambia ninguna regla de
-- roles que ya funciona (asistencias, salud, Bio-Bono, bancarios, etc.
-- se probaron y están bien).
--
-- CÓMO SE APLICA: todo va dentro de una transacción (begin/commit).
-- Si una sola línea falla, no se aplica nada. Se puede correr en el
-- SQL Editor de Supabase. NO se ha aplicado a producción: espera el sí
-- de Marco.
--
-- CÓMO SE DESHACE: al final hay una sección "REVERSA" comentada.
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- 1) Funciones de los procesos automáticos (cron) que cualquiera podía
--    ejecutar con la llave pública.
--
--    ops_score_alertas_vencidas() y ops_score_equipo_mensual() las corre
--    solo el reloj interno (pg_cron, como usuario postgres). No revisan
--    quién las llama, y hoy "anon" (alguien SIN sesión) y cualquier
--    usuario con sesión pueden ejecutarlas, lo que movería el Score de
--    los choferes y equipos a destiempo. La app no las usa.
--    Al quitar el permiso, el cron sigue funcionando igual.
-- ---------------------------------------------------------------------
revoke execute on function public.ops_score_alertas_vencidas() from public, anon, authenticated;
revoke execute on function public.ops_score_equipo_mensual()   from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) Funciones que alguien SIN sesión (anon) no tiene por qué ejecutar.
--
--    - sitio_gerentes_de_unidad: regresa nombres de gerentes de un sitio.
--      Sin sesión, eso es fuga de datos. La app no la usa.
--    - score_alerta_atender / score_alertas_pendientes: ya revisan que
--      haya sesión por dentro, pero se cierra la puerta también por fuera.
--      La app las sigue usando con sesión, así que siguen permitidas a
--      "authenticated".
--    - Funciones de disparadores (triggers) de Monitoreo y Score: solo
--      las usa la base de datos al guardar; nadie las llama directo.
--
--    NO se tocan tiene_permiso_modulo, tiene_acceso_modulo_unidades ni
--    is_bandeja_role porque las usan las reglas de archivos (storage) y
--    quitarles el permiso podría romper esas reglas.
-- ---------------------------------------------------------------------
revoke execute on function public.sitio_gerentes_de_unidad(uuid)      from public, anon;
revoke execute on function public.score_alerta_atender(uuid, text)    from public, anon;
revoke execute on function public.score_alertas_pendientes()          from public, anon;
revoke execute on function public.monitoreo_hal_after_ins_aviso()          from public, anon;
revoke execute on function public.monitoreo_hal_after_ins_score()          from public, anon;
revoke execute on function public.monitoreo_hal_after_upd_urgente()        from public, anon;
revoke execute on function public.monitoreo_hal_before_ins_clasificar()    from public, anon;
revoke execute on function public.monitoreo_hal_before_ins_samsara_resp()  from public, anon;
revoke execute on function public.score_eventos_after_ins_supervisor()     from public, anon;
revoke execute on function public.score_eventos_after_ins_umbral()         from public, anon;

-- Por qué pasaba: la configuración por defecto del esquema "public" le da
-- permiso de ejecutar a anon en TODA función nueva. Cada función nueva
-- nace abierta. Si se quiere cortar eso de raíz, se puede activar la
-- línea siguiente; antes hay que revisar que ninguna pantalla SIN sesión
-- (login, solicitar cuenta) llame una función nueva directo. Por eso se
-- deja comentada y como decisión aparte.
-- alter default privileges for role postgres in schema public revoke execute on functions from public, anon;

-- ---------------------------------------------------------------------
-- 3) Archivos de "Procesos" (bucket de storage 'procesos').
--
--    Antes: cualquier usuario con sesión (incluso un chofer) podía ver,
--    reemplazar o BORRAR cualquier archivo de procesos de cualquier área,
--    aunque en la tabla "procesos" solo ve los de su área.
--    Ahora el archivo sigue las mismas reglas que la tabla:
--      - Ver: solo quien puede ver el proceso en la tabla "procesos"
--        (área, "dirigido a", RH y Dirección, tal como diga esa tabla),
--        además de Dirección y de quien subió el archivo.
--        (Ajuste 12-dic-2026: Marco pidió que cada proceso lo vea solo a
--        quien le corresponde. Antes este borrador también dejaba ver
--        cualquier archivo de la carpeta del área; se quitó para que el
--        archivo siga exactamente a la fila. Así, si mañana se limita un
--        proceso en la tabla, su archivo queda limitado solo.)
--      - Subir/reemplazar: RH/Dirección, en la carpeta de su propia área,
--        o quien tenga el permiso extra de Procesos con escritura
--        (igual que la regla para crear procesos).
--      - Borrar: RH/Dirección, quien lo subió, o quien tenga el permiso
--        extra de Procesos con escritura.
--    (Ajuste 15-dic-2026: el 14-dic entró a producción el permiso por
--    persona tiene_permiso_modulo('procesos', ...) en la tabla. Ver ya lo
--    respeta solo, porque consulta la tabla. Subir, cambiar y borrar se
--    alinearon aquí para que a quien se le dio ese permiso no le falle
--    la subida del archivo.)
--    La app sube a "<area>/<fecha>_<nombre>", así que sigue funcionando.
--    (Ajuste 16-dic-2026: se usa "(select auth.uid())" y no "auth.uid()" solo.
--    Con el select, Postgres calcula quién eres UNA vez por consulta y no una
--    vez por cada archivo. Es la misma forma que usa la migración del 15-dic
--    fix_rls_auth_uid_reevaluation_perf, que se hizo por la lentitud del login.)
-- ---------------------------------------------------------------------
drop policy if exists procesos_storage on storage.objects;

create policy procesos_storage_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'procesos' and (
      -- Dirección siempre ve todo (regla de Marco).
      public.is_direccion()
      -- Quien subió el archivo lo ve; hace falta porque la app sube el
      -- archivo ANTES de guardar la fila del proceso.
      or owner_id = (select auth.uid())::text
      -- La consulta a "procesos" respeta las reglas de esa tabla, así que
      -- solo encuentra procesos que el usuario ya tiene permitido ver.
      or exists (select 1 from public.procesos p where p.storage_path = storage.objects.name)
    )
  );

create policy procesos_storage_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'procesos' and (
      public.is_rh_or_direccion()
      or (storage.foldername(name))[1] = public.area_proceso_del_usuario()
      or public.tiene_permiso_modulo('procesos', 'lectura_escritura')
    )
  );

create policy procesos_storage_update on storage.objects
  for update to authenticated
  using (
    bucket_id = 'procesos' and (
      public.is_rh_or_direccion()
      or owner_id = (select auth.uid())::text
      or public.tiene_permiso_modulo('procesos', 'lectura_escritura')
    )
  )
  with check (
    bucket_id = 'procesos' and (
      public.is_rh_or_direccion()
      or (storage.foldername(name))[1] = public.area_proceso_del_usuario()
      or public.tiene_permiso_modulo('procesos', 'lectura_escritura')
    )
  );

create policy procesos_storage_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'procesos' and (
      public.is_rh_or_direccion()
      or owner_id = (select auth.uid())::text
      or public.tiene_permiso_modulo('procesos', 'lectura_escritura')
    )
  );

-- ---------------------------------------------------------------------
-- 4) Correo de contacto único.
--
--    "Recuperar contraseña" y "reclamar cuenta" buscan la cuenta por
--    correo. Como cada quien puede editar su correo en "Mi cuenta",
--    alguien podría poner el correo de otra persona y, al haber dos
--    cuentas con el mismo correo, a esa persona le dejaría de funcionar
--    la recuperación. Hoy no hay correos repetidos (revisado 10-dic).
--    Se compara en minúsculas para que Ana@x.com y ana@x.com cuenten
--    como el mismo. La app ya muestra un mensaje claro si choca.
-- ---------------------------------------------------------------------
create unique index if not exists profiles_correo_contacto_uniq
  on public.profiles (lower(correo_contacto))
  where correo_contacto is not null;

-- ---------------------------------------------------------------------
-- 5) Nombres sin los signos < y >.
--
--    Defensa extra contra el ataque que se corrigió en la pantalla de
--    Auditoría (alguien ponía código en su nombre y se ejecutaba en la
--    sesión de Dirección). Un nombre real nunca lleva < ni >.
--    Hoy ningún nombre los tiene (revisado 10-dic). "not valid" + "validate"
--    revisa lo existente sin bloquear la tabla mucho tiempo.
-- ---------------------------------------------------------------------
alter table public.profiles
  add constraint profiles_nombre_sin_html check (nombre !~ '[<>]') not valid;
alter table public.profiles validate constraint profiles_nombre_sin_html;

alter table public.colaboradores
  add constraint colaboradores_nombre_sin_html check (nombre !~ '[<>]') not valid;
alter table public.colaboradores validate constraint colaboradores_nombre_sin_html;

-- ---------------------------------------------------------------------
-- 6) Regla vieja de "primer arranque".
--
--    profiles_bootstrap_insert servía para crear la primera cuenta de
--    Dirección cuando la tabla estaba vacía. Ya no aplica (hay cuentas)
--    y es una puerta de más. La función bootstrap-create-ceo se borra
--    aparte, desde el panel, con el sí de Marco.
-- ---------------------------------------------------------------------
drop policy if exists profiles_bootstrap_insert on public.profiles;

-- ---------------------------------------------------------------------
-- 7) Contador de folios de evidencia de Monitoreo (agregado 18-dic-2026).
--
--    La migración del 18-dic monitoreo_folio_evidencia creó la tabla
--    monitoreo_folio_contador con la seguridad por filas (RLS) APAGADA y
--    con todos los permisos para "authenticated". Eso quiere decir que
--    cualquier usuario con sesión (incluso un chofer) podía leer, cambiar
--    o borrar los consecutivos de folio, que deben ser permanentes.
--
--    La app NO toca esta tabla directo: solo llama a la función
--    monitoreo_generar_folio_evidencia(), que revisa el rol y corre como
--    dueño de la tabla (SECURITY DEFINER). Por eso se puede cerrar la tabla
--    por completo sin que el folio automático deje de funcionar.
--
--    ACTUALIZADO 22-dic-2026: Marco ya prendió el RLS de esta tabla en
--    producción el 21-dic (migración monitoreo_folio_contador_rls), así
--    que el hueco ya está cerrado y esa línea se quitó de aquí. Lo que
--    queda es limpieza de refuerzo (no cambia nada para la app):
--      - se quitan los permisos de la tabla a anon y authenticated, para
--        que no dependa solo del RLS,
--      - se le quita a anon (sin sesión) el permiso de ejecutar la
--        función; los usuarios con sesión la siguen usando igual.
-- ---------------------------------------------------------------------
revoke all on table public.monitoreo_folio_contador from anon, authenticated;
revoke execute on function public.monitoreo_generar_folio_evidencia(uuid) from public, anon;

-- ---------------------------------------------------------------------
-- 8) "Visita" en asistencias (agregado 19-dic-2026).
--
--    La migración del 18-dic asistencias_tipo_visita dejó que cada
--    colaborador registre su propia Visita (día en una oficina externa,
--    con foto y nombre del sitio). La app ya lo limita bien: solo muestra
--    el botón a quien tiene el permiso extra 'visita_asistencia' y solo
--    para el día de hoy. Pero la base de datos NO lo limitaba, así que
--    alguien con sesión, desde fuera de la app, podía:
--      a) registrar una Visita aunque no tenga el permiso,
--      b) registrarla para cualquier fecha (pasada o futura),
--      c) convertir cualquier registro suyo, de cualquier día (por
--         ejemplo una falta del mes pasado), en Visita, y de paso
--         cambiarle horas o puntualidad.
--    Eso choca con la regla de Marco: la asistencia solo la aprueba o
--    modifica Dirección.
--
--    Qué se hace (sin cambiar lo que la app ya hace):
--      - Las dos políticas se rehacen "to authenticated" y ahora piden el
--        permiso 'visita_asistencia', la fecha de HOY (hora de México),
--        y que la foto esté en la carpeta propia de quien registra.
--      - Para actualizar, el registro de hoy debe estar como Presente o
--        Visita. Una falta, vacaciones o incapacidad que ya marcó alguien
--        más no se puede volver Visita por cuenta propia: eso lo cambia
--        Dirección o quien tenga el permiso de escritura de Asistencias.
--      - Un disparador (trigger) cuida que, en este autorregistro, no se
--        puedan tocar las horas de entrada/salida, la puntualidad, los
--        minutos de retraso ni la distancia: se conservan las que ya
--        había (o quedan vacías si es un registro nuevo). Dirección, el
--        permiso de escritura de Asistencias y la función del servidor
--        de entrada/salida (sin usuario de sesión) no pasan por esta
--        revisión.
--      - La foto: el bucket 'asistencias' acepta solo imágenes de hasta
--        5 MB, y solo sube fotos quien tiene el permiso de Visita.
--    Hoy hay 0 visitas registradas y nadie tiene todavía el permiso, así
--    que esto no le quita nada a nadie.
-- ---------------------------------------------------------------------
drop policy if exists asistencias_insert_propia_visita on public.asistencias;
drop policy if exists asistencias_update_propia_visita on public.asistencias;

create policy asistencias_insert_propia_visita on public.asistencias
  for insert to authenticated
  with check (
    tipo = 'VI'
    and colaborador_id = (select public.mi_colaborador_id())
    and (select public.tiene_permiso_modulo('visita_asistencia', 'lectura'))
    and fecha = (now() at time zone 'America/Mexico_City')::date
    and visita_sitio is not null
    and visita_foto like ((select auth.uid())::text || '/%')
  );

create policy asistencias_update_propia_visita on public.asistencias
  for update to authenticated
  using (
    colaborador_id = (select public.mi_colaborador_id())
    and (select public.tiene_permiso_modulo('visita_asistencia', 'lectura'))
    and fecha = (now() at time zone 'America/Mexico_City')::date
    and tipo in ('P', 'VI')
  )
  with check (
    tipo = 'VI'
    and colaborador_id = (select public.mi_colaborador_id())
    and fecha = (now() at time zone 'America/Mexico_City')::date
    and visita_sitio is not null
    and visita_foto like ((select auth.uid())::text || '/%')
  );

-- El disparador: corre antes de guardar. Solo actúa cuando quien guarda
-- es un usuario con sesión que NO es Dirección ni tiene permiso de
-- escritura de Asistencias, y el registro queda como Visita.
create or replace function public.asistencias_visita_protege()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
begin
  if new.tipo is distinct from 'VI'
     or (select auth.uid()) is null
     or public.is_direccion()
     or public.tiene_permiso_modulo('asistencias', 'lectura_escritura') then
    return new;
  end if;
  if tg_op = 'INSERT' then
    -- Registro nuevo de Visita: sin horas ni puntualidad inventadas.
    new.hora_entrada := null;
    new.hora_salida := null;
    new.estado_puntualidad := null;
    new.minutos_retraso := null;
    new.distancia_m := null;
  else
    -- Visita sobre el registro de hoy: se conserva lo que ya había.
    new.hora_entrada := old.hora_entrada;
    new.hora_salida := old.hora_salida;
    new.estado_puntualidad := old.estado_puntualidad;
    new.minutos_retraso := old.minutos_retraso;
    new.distancia_m := old.distancia_m;
  end if;
  new.origen := 'autoregistro';
  new.capturado_por := (select auth.uid());
  return new;
end $function$;
revoke execute on function public.asistencias_visita_protege() from public, anon, authenticated;

drop trigger if exists asistencias_visita_protege on public.asistencias;
create trigger asistencias_visita_protege
  before insert or update on public.asistencias
  for each row execute function public.asistencias_visita_protege();

-- Fotos de Visita: solo imágenes, máximo 5 MB, y solo con el permiso.
update storage.buckets
   set file_size_limit = 5242880,
       allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp']
 where id = 'asistencias';

drop policy if exists storage_asistencias_ins on storage.objects;
create policy storage_asistencias_ins on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'asistencias'
    and (storage.foldername(name))[1] = ((select auth.uid())::text)
    and (select public.tiene_permiso_modulo('visita_asistencia', 'lectura'))
  );

commit;

-- =====================================================================
-- REVERSA (solo si algo falla después de aplicar; correr a mano)
-- =====================================================================
-- begin;
-- grant execute on function public.ops_score_alertas_vencidas() to public;
-- grant execute on function public.ops_score_equipo_mensual()   to public;
-- grant execute on function public.sitio_gerentes_de_unidad(uuid) to anon;
-- grant execute on function public.score_alerta_atender(uuid, text) to anon;
-- grant execute on function public.score_alertas_pendientes() to anon;
-- drop policy if exists procesos_storage_select on storage.objects;
-- drop policy if exists procesos_storage_insert on storage.objects;
-- drop policy if exists procesos_storage_update on storage.objects;
-- drop policy if exists procesos_storage_delete on storage.objects;
-- create policy procesos_storage on storage.objects for all
--   using (bucket_id = 'procesos' and auth.uid() is not null)
--   with check (bucket_id = 'procesos' and auth.uid() is not null);
-- drop index if exists public.profiles_correo_contacto_uniq;
-- alter table public.profiles drop constraint if exists profiles_nombre_sin_html;
-- alter table public.colaboradores drop constraint if exists colaboradores_nombre_sin_html;
-- (profiles_bootstrap_insert no se restaura: ya no tiene uso)
-- (el RLS de monitoreo_folio_contador NO se apaga: lo prendió Marco el 21-dic)
-- grant select, insert, update, delete on table public.monitoreo_folio_contador to authenticated;
-- grant execute on function public.monitoreo_generar_folio_evidencia(uuid) to anon;
-- drop trigger if exists asistencias_visita_protege on public.asistencias;
-- drop function if exists public.asistencias_visita_protege();
-- update storage.buckets set file_size_limit = null, allowed_mime_types = null where id = 'asistencias';
-- (las políticas de Visita y de la foto se restauran con el texto original
--  de la migración asistencias_tipo_visita del 18-dic)
-- commit;
