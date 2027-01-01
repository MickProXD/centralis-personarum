-- =====================================================================
-- Bio-centralis · Endurecimiento de seguridad · 10-dic-2026
-- Proyecto Supabase: Bioambientalistik
--
-- QUÉ ES: un lote de cambios a la base de datos que cierra los huecos
-- encontrados en la revisión del 10-dic (y los del 18-dic al 1-ene, secciones 7 a 11;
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
     or new.colaborador_id is null  -- registros de personal foráneo: los cuida la sección 11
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

-- ACTUALIZADO 1-ene-2027: desde el 31-dic este bucket también guarda la selfie del
-- personal foráneo, que sube el supervisor del cupo. Por eso también puede subir quien
-- tiene cupos foráneos a su cargo (o el sitio del cupo). La función auxiliar
-- public.asistencias_puede_subir_foto() junta las dos reglas.
create or replace function public.asistencias_puede_subir_foto()
 returns boolean
 language sql
 stable
 security definer
 set search_path to 'public'
as $function$
  select public.tiene_permiso_modulo('visita_asistencia', 'lectura')
      or exists (
        select 1 from public.personal_foraneo pf
        where pf.activo
          and (pf.supervisor_id = (select auth.uid()) or public.owns_site(pf.site_id))
      )
$function$;
revoke execute on function public.asistencias_puede_subir_foto() from public, anon;
grant execute on function public.asistencias_puede_subir_foto() to authenticated;

drop policy if exists storage_asistencias_ins on storage.objects;
create policy storage_asistencias_ins on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'asistencias'
    and (storage.foldername(name))[1] = ((select auth.uid())::text)
    and (select public.asistencias_puede_subir_foto())
  );

-- La app sube la selfie foránea con "upsert" (reemplazar si ya existe). Supabase pide
-- además permiso de UPDATE para eso, y este bucket no tenía ninguno; sin él, un segundo
-- intento del mismo día puede fallar. Solo se permite dentro de la carpeta propia.
drop policy if exists storage_asistencias_upd on storage.objects;
create policy storage_asistencias_upd on storage.objects
  for update to authenticated
  using (
    bucket_id = 'asistencias'
    and (storage.foldername(name))[1] = ((select auth.uid())::text)
  )
  with check (
    bucket_id = 'asistencias'
    and (storage.foldername(name))[1] = ((select auth.uid())::text)
    and (select public.asistencias_puede_subir_foto())
  );

-- ---------------------------------------------------------------------
-- 9) Publicar "como Apollo" en el Bio-Muro (agregado 25-dic-2026).
--
--    El 24-dic Marco dejó la regla de que solo su cuenta publica como
--    Apollo (autor_id vacío). La regla nueva quedó bien en la política de
--    RH/Dirección, pero había tres caminos por los que todavía se podía:
--      a) SHE tiene su propia política para publicar en "Seguridad" y esa
--         no revisaba el autor: podía publicar como Apollo.
--      b) Al EDITAR una publicación (RH/Dirección, o SHE en Seguridad) se
--         podía cambiar el autor a vacío o el nombre a "Apollo", y así
--         convertir un post propio en uno de Apollo.
--      c) Al publicar, RH/Dirección podían poner como autor el id de OTRA
--         persona (la regla solo pedía que no fuera vacío).
--    Qué se hace (la app ya publica siempre con el autor de quien publica,
--    así que nada cambia para el uso normal):
--      - Publicar: el autor tiene que ser quien publica; o vacío con
--        nombre "Apollo", solo desde la cuenta de Marco.
--      - SHE: igual, el autor tiene que ser quien publica.
--      - Un disparador impide cambiar autor o nombre de autor al editar.
--      - Una regla de la tabla (check) amarra que "Apollo" solo va con
--        autor vacío y al revés. Las 10 publicaciones de hoy la cumplen.
-- ---------------------------------------------------------------------
drop policy if exists publicaciones_insert on public.publicaciones;
create policy publicaciones_insert on public.publicaciones
  for insert to authenticated
  with check (
    public.is_rh_or_direccion()
    and (
      autor_id = (select auth.uid())
      or (autor_id is null and (select auth.uid()) = '05115eeb-9c8e-495f-bab3-38c995ab50e6'::uuid)
    )
  );

drop policy if exists publicaciones_ins_she on public.publicaciones;
create policy publicaciones_ins_she on public.publicaciones
  for insert to authenticated
  with check (
    public.is_she() and categoria = 'Seguridad'
    and autor_id = (select auth.uid())
  );

alter table public.publicaciones
  add constraint publicaciones_apollo_coherente check (
    (autor_id is null and autor_nombre = 'Apollo')
    or (autor_id is not null and autor_nombre is distinct from 'Apollo')
  ) not valid;
alter table public.publicaciones validate constraint publicaciones_apollo_coherente;

create or replace function public.publicaciones_autor_fijo()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
begin
  -- Sin usuario de sesión (procesos del servidor) no se revisa.
  if (select auth.uid()) is not null
     and (new.autor_id is distinct from old.autor_id
          or new.autor_nombre is distinct from old.autor_nombre) then
    raise exception 'No se puede cambiar el autor de una publicación';
  end if;
  return new;
end $function$;
revoke execute on function public.publicaciones_autor_fijo() from public, anon, authenticated;

drop trigger if exists publicaciones_autor_fijo on public.publicaciones;
create trigger publicaciones_autor_fijo
  before update on public.publicaciones
  for each row execute function public.publicaciones_autor_fijo();

-- ---------------------------------------------------------------------
-- 10) Funciones que se podían llamar SIN iniciar sesión (agregado 30-dic-2026).
--
--    Supabase da permiso de ejecutar a "anon" (cualquiera con la dirección
--    pública, sin sesión) en cada función nueva. La sección 1 ya se lo quita
--    a las funciones de Score. Estas otras, hechas del 22 al 28-dic, también
--    quedaron abiertas. La más delicada es personas_direccion_activa: a
--    cualquiera sin sesión le regresa los identificadores de las cuentas
--    activas de Dirección. Las demás revisan el rol por dentro y a alguien
--    sin sesión no le dan nada, pero no tiene caso dejarlas abiertas.
--
--    La app solo las usa con sesión iniciada (rol "authenticated"), que
--    sigue igual. Ninguna regla de tablas (RLS) las usa, así que quitarle el
--    permiso a "anon" no cambia ninguna otra consulta.
-- ---------------------------------------------------------------------
revoke execute on function public.personas_direccion_activa() from public, anon;
revoke execute on function public.personas_asignables_hallazgo() from public, anon;
revoke execute on function public.personas_asignables_reporte(uuid) from public, anon;
revoke execute on function public.directorio_basico() from public, anon;
revoke execute on function public.monitoreo_crear_reporte(text, text, uuid, text, uuid, uuid[], uuid[]) from public, anon;
revoke execute on function public.monitoreo_crear_reporte(text, text, uuid, text, uuid, uuid[], uuid[], text[]) from public, anon;
revoke execute on function public.monitoreo_marcar_reporte(uuid, text) from public, anon;
revoke execute on function public.monitoreo_kpi_reporte_destinatario(uuid) from public, anon;
revoke execute on function public.tickets_ti_crear(text, text, text[]) from public, anon;
revoke execute on function public.tickets_ti_decidir(uuid, text, text, date, uuid) from public, anon;
revoke execute on function public.tickets_ti_marcar_atendido(uuid) from public, anon;
-- Los usuarios con sesión las siguen pudiendo llamar (se confirma explícito):
grant execute on function public.personas_direccion_activa() to authenticated;
grant execute on function public.personas_asignables_hallazgo() to authenticated;
grant execute on function public.personas_asignables_reporte(uuid) to authenticated;
grant execute on function public.directorio_basico() to authenticated;
grant execute on function public.monitoreo_crear_reporte(text, text, uuid, text, uuid, uuid[], uuid[]) to authenticated;
grant execute on function public.monitoreo_crear_reporte(text, text, uuid, text, uuid, uuid[], uuid[], text[]) to authenticated;
grant execute on function public.monitoreo_marcar_reporte(uuid, text) to authenticated;
grant execute on function public.monitoreo_kpi_reporte_destinatario(uuid) to authenticated;
grant execute on function public.tickets_ti_crear(text, text, text[]) to authenticated;
grant execute on function public.tickets_ti_decidir(uuid, text, text, date, uuid) to authenticated;
grant execute on function public.tickets_ti_marcar_atendido(uuid) to authenticated;
--
-- Fuera de esta migración (es un ajuste del panel de Supabase, no SQL):
-- "Protección contra contraseñas filtradas" (Authentication > Attack
-- Protection / Leaked password protection) está APAGADA. Al prenderla,
-- Supabase rechaza contraseñas nuevas que ya aparecieron en filtraciones
-- públicas. No afecta a quien ya tiene contraseña hasta que la cambie.

-- ---------------------------------------------------------------------
-- 11) Asistencia del personal foráneo (agregado 1-ene-2027).
--
--    El 31-dic entró el registro de asistencia del personal foráneo sin
--    cuenta: el supervisor del cupo toma la selfie y la firma en la entrada
--    y en la salida. Las reglas de la tabla ya piden selfie y firma, pero
--    dejaban que el supervisor, fuera de la app, pusiera la fecha y las
--    horas que quisiera (por ejemplo, registrar días pasados, o cambiar la
--    hora de entrada de un día ya cerrado). Eso choca con la regla de Marco:
--    la asistencia solo la modifica Dirección.
--
--    Qué se hace (la app ya trabaja así, no cambia nada para ella):
--      - Al registrar la entrada: la fecha tiene que ser HOY (hora de México)
--        y la hora de entrada es la hora real del servidor.
--      - Al registrar la salida: la hora de salida es la hora real; lo de la
--        entrada (fecha, cupo, nombre, hora, selfie y firma) no se puede
--        cambiar; y una salida ya registrada no se vuelve a cambiar.
--      - Además, al editar, el cupo tiene que seguir siendo de quien edita
--        (antes solo se revisaba antes del cambio).
--    Dirección y quien tiene permiso de escritura de Asistencias no pasan
--    por esta revisión. Hoy hay 0 cupos y 0 registros foráneos.
-- ---------------------------------------------------------------------
create or replace function public.asistencias_foraneo_protege()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
declare
  v_hoy date := (now() at time zone 'America/Mexico_City')::date;
begin
  if new.personal_foraneo_id is null
     and (tg_op = 'INSERT' or old.personal_foraneo_id is null) then
    return new;  -- no es un registro foráneo
  end if;
  if (select auth.uid()) is null
     or public.is_direccion()
     or public.tiene_permiso_modulo('asistencias', 'lectura_escritura') then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.fecha is distinct from v_hoy then
      raise exception 'La entrada del personal foráneo solo se registra el mismo día';
    end if;
    new.hora_entrada := now();
    new.hora_salida := null;
    new.capturado_por := (select auth.uid());
    return new;
  end if;

  -- UPDATE: lo de la entrada queda como estaba.
  new.fecha := old.fecha;
  new.personal_foraneo_id := old.personal_foraneo_id;
  new.colaborador_id := old.colaborador_id;
  new.foraneo_nombre := old.foraneo_nombre;
  new.tipo := old.tipo;
  new.origen := old.origen;
  new.hora_entrada := old.hora_entrada;
  new.foraneo_selfie_entrada := old.foraneo_selfie_entrada;
  new.foraneo_firma_entrada := old.foraneo_firma_entrada;
  new.estado_puntualidad := old.estado_puntualidad;
  new.minutos_retraso := old.minutos_retraso;
  if old.hora_salida is not null then
    -- La salida ya se registró: no se vuelve a cambiar.
    new.hora_salida := old.hora_salida;
    new.foraneo_selfie_salida := old.foraneo_selfie_salida;
    new.foraneo_firma_salida := old.foraneo_firma_salida;
  elsif new.hora_salida is not null then
    new.hora_salida := now();
  end if;
  return new;
end $function$;
revoke execute on function public.asistencias_foraneo_protege() from public, anon, authenticated;

drop trigger if exists asistencias_foraneo_protege on public.asistencias;
create trigger asistencias_foraneo_protege
  before insert or update on public.asistencias
  for each row execute function public.asistencias_foraneo_protege();

-- Al editar, el cupo tiene que seguir siendo de quien edita.
alter policy asistencias_foraneo_update on public.asistencias
  using (
    personal_foraneo_id is not null
    and exists (
      select 1 from public.personal_foraneo pf
      where pf.id = personal_foraneo_id
        and (pf.supervisor_id = (select auth.uid()) or public.owns_site(pf.site_id))
    )
  )
  with check (
    personal_foraneo_id is not null
    and hora_entrada is not null
    and foraneo_selfie_salida is not null
    and foraneo_firma_salida is not null
    and exists (
      select 1 from public.personal_foraneo pf
      where pf.id = personal_foraneo_id
        and (pf.supervisor_id = (select auth.uid()) or public.owns_site(pf.site_id))
    )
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
-- drop trigger if exists publicaciones_autor_fijo on public.publicaciones;
-- drop function if exists public.publicaciones_autor_fijo();
-- alter table public.publicaciones drop constraint if exists publicaciones_apollo_coherente;
-- (publicaciones_insert y publicaciones_ins_she se restauran con su texto del 24-dic)
-- grant execute on function public.personas_direccion_activa() to anon;
-- (igual para las demás funciones de la sección 10, si hiciera falta)
-- drop trigger if exists asistencias_foraneo_protege on public.asistencias;
-- drop function if exists public.asistencias_foraneo_protege();
-- drop policy if exists storage_asistencias_upd on storage.objects;
-- (asistencias_foraneo_update y storage_asistencias_ins se restauran con su texto del 31-dic)
-- commit;
